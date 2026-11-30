BEGIN;

INSERT INTO auth.users(id) VALUES
  ('00000000-0000-4000-8000-000000000001'), ('00000000-0000-4000-8000-000000000002');
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('test.start_team', (SELECT id::TEXT FROM public.teams WHERE abbreviation='BOS'), true);

SET LOCAL ROLE authenticated;
DO $$
BEGIN
  ASSERT (public.get_nba_today_start()->>'cutoff')::TIMESTAMPTZ
    = date_trunc('month', now(), 'America/New_York');
  ASSERT public.get_nba_today_start()->>'available'='false', 'Pilot must not be enabled by migration';
END $$;
RESET ROLE;

-- Only this rolled-back fixture replaces the database clock.
CREATE OR REPLACE FUNCTION nba_today_internal.current_cutoff()
RETURNS TIMESTAMPTZ LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT date_trunc('month', current_setting('test.start_time')::TIMESTAMPTZ, 'America/New_York')
$$;
SELECT set_config('test.start_time', '2026-11-01T03:59:59.999999Z', true);
SET LOCAL timezone = 'Asia/Tokyo';
INSERT INTO nba_today_internal.admitted_starts(cutoff_at,payload)
VALUES ('2026-11-01T04:00:00Z',current_setting('test.today_snapshot'));

DO $$
BEGIN
  BEGIN
    INSERT INTO nba_today_internal.admitted_starts VALUES ('2026-11-01T04:00:00Z',current_setting('test.today_snapshot')||' ');
    RAISE EXCEPTION 'Expected refusal of modified snapshot bytes';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO nba_today_internal.admitted_starts VALUES ('2026-12-01T05:00:00Z',current_setting('test.today_snapshot'));
    RAISE EXCEPTION 'Expected refusal to admit November bytes for December';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  ASSERT (SELECT count(*)=1 FROM nba_today_internal.admitted_starts);
END $$;

DO $$
DECLARE
  cutoff TIMESTAMPTZ := '2026-11-01T04:00:00Z';
  team UUID := current_setting('test.start_team')::UUID;
  games_before BIGINT := (SELECT count(*) FROM public.games);
BEGIN
  ASSERT NOT has_function_privilege('anon', 'public.start_nba_today_game(text,uuid,timestamptz)', 'EXECUTE')
    AND NOT has_function_privilege('service_role', 'public.start_nba_today_game(text,uuid,timestamptz)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.is_nba_today_game(uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.create_nba_today_game(uuid,text,uuid,text)', 'EXECUTE')
    AND NOT has_table_privilege('authenticated', 'public.game_today_snapshots', 'UPDATE')
    AND NOT has_table_privilege('authenticated', 'nba_today_internal.admitted_starts', 'INSERT');
  SET LOCAL ROLE authenticated;
  ASSERT (public.get_nba_today_start()->>'cutoff')::TIMESTAMPTZ='2026-10-01T04:00:00Z';
  ASSERT public.get_nba_today_start()->>'available'='false';
  BEGIN
    PERFORM public.start_nba_today_game('Previous month',team,'2026-10-01T04:00:00Z');
    RAISE EXCEPTION 'Expected refusal for a month with no admission';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  PERFORM set_config('test.start_time','2026-12-01T04:59:59.999999Z',true);
  ASSERT (public.get_nba_today_start()->>'cutoff')::TIMESTAMPTZ=cutoff;
  ASSERT public.get_nba_today_start()->>'available'='true';
  PERFORM set_config('test.start_time','2026-12-01T05:00:00Z',true);
  ASSERT (public.get_nba_today_start()->>'cutoff')::TIMESTAMPTZ='2026-12-01T05:00:00Z';
  ASSERT public.get_nba_today_start()->>'available'='false';
  BEGIN
    PERFORM public.start_nba_today_game('Stale cutoff',team,cutoff);
    RAISE EXCEPTION 'Expected refusal for stale cutoff';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  RESET ROLE;
  ASSERT (SELECT count(*)=games_before FROM public.games);
END $$;

SELECT set_config('test.start_time', '2026-11-01T04:00:00Z', true);
CREATE FUNCTION pg_temp.fail_today_activation() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.name='Late failure' AND NEW.status='active' THEN
    ASSERT (SELECT NOT sealed FROM public.game_today_snapshots WHERE game_id=NEW.id);
    ASSERT (SELECT count(*)=1200 FROM public.scheduled_games WHERE game_id=NEW.id);
    RAISE EXCEPTION 'Injected Today activation failure';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER test_today_activation AFTER UPDATE ON public.games
FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_today_activation();

CREATE FUNCTION pg_temp.today_game_state() RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE name TEXT; rows JSONB; state JSONB := '{}';
BEGIN
  FOREACH name IN ARRAY ARRAY[
    'games','game_today_snapshots','game_today_contracts','game_player_states',
    'scheduled_games','league_standings','game_pick_inventory'
  ] LOOP
    EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::TEXT),''[]'') FROM public.%I t',name)
      INTO rows;
    state := state || jsonb_build_object(name,rows);
  END LOOP;
  RETURN state;
END $$;

DO $$
DECLARE
  cutoff TIMESTAMPTZ := '2026-11-01T04:00:00Z';
  team UUID := current_setting('test.start_team')::UUID;
  games_before BIGINT := (SELECT count(*) FROM public.games);
  career UUID;
  sealed_game UUID;
  player UUID;
  before_failure JSONB;
BEGIN
  sealed_game := public.create_nba_today_game(auth.uid(), 'Already sealed',team,current_setting('test.today_snapshot'));
  before_failure := pg_temp.today_game_state();
  SET LOCAL ROLE authenticated;
  ASSERT public.get_nba_today_start()->>'available'='true';
  ASSERT NOT public.is_nba_today_game(sealed_game);
  BEGIN
    PERFORM public.start_nba_today_game('Late failure',team,cutoff);
    RAISE EXCEPTION 'Expected failure during activation';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='Injected Today activation failure';
  END;
  RESET ROLE;
  ASSERT before_failure=pg_temp.today_game_state()
    AND (SELECT count(*)=games_before+1 FROM public.games),
    'Late failure rolls back every initialized row';
  SET LOCAL ROLE authenticated;
  career := public.start_nba_today_game('Playable Today',team,cutoff);
  ASSERT public.is_nba_today_game(career);
  ASSERT (SELECT status='active' AND season_year=2026 AND season_era_id='modern'
    AND user_id=auth.uid() AND simulation_date='2026-11-01' FROM public.games WHERE id=career);
  ASSERT NOT EXISTS (SELECT FROM public.games WHERE id=sealed_game), 'Previously sealed saves stay hidden';
  ASSERT (SELECT count(*)=523 FROM public.game_player_states WHERE game_id=career)
    AND (SELECT count(*)=1200 AND count(*) FILTER (WHERE status='completed')=88 FROM public.scheduled_games WHERE game_id=career)
    AND (SELECT count(*)=30 FROM public.league_standings WHERE game_id=career),
    'The owner can open the new active save with the admitted data';
  BEGIN
    PERFORM public.initialize_game_schedule(career);
    RAISE EXCEPTION 'Expected refusal of a synthetic calendar on a Today save';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  BEGIN
    UPDATE public.games SET status='initializing' WHERE id=career;
    RAISE EXCEPTION 'Expected refusal to reopen the legacy initialization flow';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='Game ownership, identity, and simulation clock are authoritative';
  END;
  SELECT player_id INTO STRICT player FROM public.game_player_states WHERE game_id=career AND team_id=team LIMIT 1;
  ASSERT public.get_free_agency_market(career)->>'supported'='false';
  BEGIN
    PERFORM public.release_roster_player(career,player,gen_random_uuid(),NULL);
    RAISE EXCEPTION 'Expected refusal to release without salary coverage';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='Materialized contract coverage required';
  END;
  PERFORM public.advance_simulation_day(career, DATE '2026-11-01');
  ASSERT (SELECT simulation_date='2026-11-02' FROM public.games WHERE id=career)
    AND (SELECT count(*)>88 FROM public.scheduled_games WHERE game_id=career AND status='completed'),
    'The owner can advance using the existing simulation';
  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
  ASSERT NOT EXISTS (SELECT FROM public.games WHERE id=career), 'Other users cannot open the save';
  ASSERT NOT public.is_nba_today_game(career), 'The ledger marker does not leak to other users';
  RESET ROLE;
  BEGIN
    INSERT INTO public.game_contract_materializations(game_id,source,season,source_version_ids)
    VALUES (career,'live-fixture','2026-27',array_fill(gen_random_uuid(), ARRAY[30]));
    RAISE EXCEPTION 'Expected refusal to mark a Today save as financially materialized';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  ASSERT (SELECT cutoff_at=cutoff AND NOT sealed FROM public.game_today_snapshots WHERE game_id=career)
    AND (SELECT sealed FROM public.game_today_snapshots WHERE game_id=sealed_game)
    AND NOT EXISTS (SELECT FROM public.contracts WHERE game_id=career)
    AND NOT EXISTS (SELECT FROM public.game_contract_materializations WHERE game_id=career);
END $$;

ROLLBACK;

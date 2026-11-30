BEGIN;

INSERT INTO auth.users(id) VALUES ('11ebd742-ebf4-4f02-a2e2-de0a90089829');
SELECT set_config('request.jwt.claim.sub', '11ebd742-ebf4-4f02-a2e2-de0a90089829', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('test.selected_team', (SELECT id::TEXT FROM public.teams WHERE abbreviation='BOS'), true);

-- The canonical catalog deliberately disagrees with the dated roster.
UPDATE public.players SET team_id=current_setting('test.selected_team')::UUID, is_active=false
WHERE nba_id=(SELECT min(nba_id) FROM public.players);

CREATE FUNCTION pg_temp.open_season(p_name TEXT) RETURNS UUID LANGUAGE plpgsql AS $$
DECLARE game UUID; team UUID := current_setting('test.selected_team')::UUID;
BEGIN
  INSERT INTO public.games(user_id,name,selected_team_id,season_year,season_era_id,simulation_date)
  VALUES (auth.uid(),p_name,team,2026,'modern','2026-10-20') RETURNING id INTO game;
  PERFORM public.seed_game_data(game,team);
  PERFORM public.initialize_game_schedule(game);
  UPDATE public.games SET status='active' WHERE id=game;
  RETURN game;
END $$;

CREATE FUNCTION pg_temp.opening_state(p_game UUID) RETURNS JSONB LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'game', (SELECT to_jsonb(g)-'id'-'name'-'created_at'-'updated_at' FROM public.games g WHERE id=p_game),
    'players', (SELECT jsonb_agg(to_jsonb(p)-'id'-'game_id'-'created_at'-'updated_at' ORDER BY player_id)
      FROM public.game_player_states p WHERE game_id=p_game),
    'fixtures', (SELECT jsonb_agg(to_jsonb(f)-'id'-'game_id'-'created_at' ORDER BY game_date,home_team_id,away_team_id)
      FROM public.scheduled_games f WHERE game_id=p_game),
    'standings', (SELECT jsonb_agg(to_jsonb(s)-'game_id' ORDER BY team_id)
      FROM public.league_standings s WHERE game_id=p_game));
$$;

CREATE TEMP TABLE today_opening_baseline AS SELECT pg_temp.open_season('Existing opener') AS id;
ALTER TABLE today_opening_baseline ADD COLUMN state JSONB;
UPDATE today_opening_baseline SET state=pg_temp.opening_state(id);

SELECT set_config('test.today_game', public.create_nba_today_game(auth.uid(), 'NBA Today pilot',
  current_setting('test.selected_team')::UUID, current_setting('test.today_snapshot'))::TEXT, true);

DO $$
DECLARE
  career UUID := current_setting('test.today_game')::UUID;
  snapshot JSONB := current_setting('test.today_snapshot')::JSONB;
  fresh_opener UUID;
BEGIN
  ASSERT (SELECT g.status='initializing' AND g.simulation_date='2026-11-01' AND g.season_year=2026
    AND g.season_era_id='modern' AND g.user_id=auth.uid()
    AND g.selected_team_id=current_setting('test.selected_team')::UUID
    AND s.snapshot_version='nba-today-2026-11-01' AND s.cutoff_at='2026-11-01T04:00:00Z'
    AND s.manifest_sha256=snapshot->>'manifestSha256' AND s.finance=snapshot->'finance' AND s.sealed
    FROM public.games g JOIN public.game_today_snapshots s ON s.game_id=g.id WHERE g.id=career),
    'The new game is bound to the exact pilot without activating';
  ASSERT (SELECT count(*)=88 AND count(*) FILTER (WHERE e ? 'completedAt')=87
    AND count(*) FILTER (WHERE NOT e ? 'completedAt' AND e->>'sourceGameId'='0022600111'
      AND e->>'finalObservedAt'='2026-10-25T05:37:13Z')=1
    FROM public.game_today_snapshots s CROSS JOIN LATERAL jsonb_array_elements(s.result_evidence) e
    WHERE s.game_id=career), 'Completion evidence does not invent a timestamp';

  ASSERT (SELECT count(*)=523 AND count(DISTINCT team_id)=30 AND bool_and(is_active)
    FROM public.game_player_states WHERE game_id=career), 'All 523 dated roster spots exist';
  ASSERT (SELECT count(*)=523
    FROM public.game_today_contracts c JOIN public.game_player_states s USING (game_id,player_id,team_id)
    JOIN public.players p ON p.id=c.player_id JOIN public.teams t ON t.id=c.team_id
    JOIN jsonb_array_elements(snapshot->'activeContracts') a ON a->>'nbaPersonId'=p.nba_id::TEXT
      AND (a->>'nbaTeamId')::INTEGER=t.nba_id AND a->>'team'=t.abbreviation
    WHERE c.game_id=career AND c.facts=a), 'Every roster and contract fact matches its resolved UUID';
  ASSERT (SELECT count(*)=89 FROM public.game_today_contracts WHERE game_id=career
    AND facts->>'rosterClass'='two-way' AND facts#>>'{baseSalary,status}'='unknown'
    AND facts#>'{baseSalary,amountUsd}'='null' AND facts#>>'{capCharge,amountUsd}'='0'),
    'Unknown pay does not become a zero-dollar contract';
  ASSERT NOT EXISTS (SELECT FROM public.contracts WHERE game_id=career)
    AND NOT EXISTS (SELECT FROM public.game_contract_materializations WHERE game_id=career),
    'Incomplete cutoff evidence must not masquerade as live or legacy contracts';

  ASSERT (SELECT count(*)=1200 AND count(nba_cup_group)=60 AND count(nba_cup_slot)=0
    AND count(*) FILTER (WHERE status='completed')=88
    AND count(*) FILTER (WHERE status='scheduled' AND home_score IS NULL AND away_score IS NULL
      AND winner_team_id IS NULL)=1112 FROM public.scheduled_games WHERE game_id=career),
    'No placeholders, synthetic Cup fixtures or scores after the cutoff';
  ASSERT (SELECT count(*)=1200
    FROM public.scheduled_games f
    JOIN public.teams h ON h.id=f.home_team_id JOIN public.teams a ON a.id=f.away_team_id
    JOIN jsonb_array_elements(snapshot->'inventory') i ON i->>'sourceGameId'=f.nba_source_game_id
    WHERE f.game_id=career AND h.nba_id=(i->>'homeNbaTeamId')::INTEGER
      AND a.nba_id=(i->>'awayNbaTeamId')::INTEGER AND f.status=i->>'status'
      AND f.game_date=((i->>'scheduledAt')::TIMESTAMPTZ AT TIME ZONE 'America/New_York')::DATE
      AND f.home_score IS NOT DISTINCT FROM (i->>'homeScore')::INTEGER
      AND f.away_score IS NOT DISTINCT FROM (i->>'awayScore')::INTEGER
      AND f.winner_team_id IS NOT DISTINCT FROM CASE
        WHEN i->>'status'<>'completed' THEN NULL
        WHEN f.home_score>f.away_score THEN f.home_team_id ELSE f.away_team_id END),
    'Every persisted fixture and score matches the admitted projection';
  ASSERT (SELECT count(*)=30 AND sum(s.wins)=88 AND sum(s.losses)=88
    FROM public.league_standings s JOIN public.teams t ON t.id=s.team_id
    JOIN jsonb_array_elements(snapshot->'standings') e ON (e->>'nbaTeamId')::INTEGER=t.nba_id
    WHERE s.game_id=career AND s.wins=(e->>'wins')::INTEGER AND s.losses=(e->>'losses')::INTEGER),
    'All 30 persisted standings match the cutoff projection';
  ASSERT (SELECT count(*)=1 FROM public.players WHERE team_id IS NOT NULL AND NOT is_active),
    'Global roster catalog is unchanged';
  ASSERT NOT has_function_privilege('authenticated', 'public.create_nba_today_game(uuid,text,uuid,text)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.create_nba_today_game(uuid,text,uuid,text)', 'EXECUTE')
    AND NOT has_function_privilege('service_role', 'public.create_nba_today_game(uuid,text,uuid,text)', 'EXECUTE')
    AND NOT has_table_privilege('authenticated', 'public.game_today_contracts', 'INSERT'),
    'The pilot does not expose client or service API access';

  ASSERT (SELECT state=pg_temp.opening_state(id) FROM today_opening_baseline),
    'Successful Today creation does not rewrite an existing save';
  fresh_opener := pg_temp.open_season('New opener');
  ASSERT (SELECT state=pg_temp.opening_state(fresh_opener) FROM today_opening_baseline)
    AND NOT EXISTS (SELECT FROM public.game_today_snapshots WHERE game_id=fresh_opener)
    AND NOT public.is_nba_today_game(fresh_opener)
    AND (SELECT count(*)=870 AND count(nba_source_game_id)=0 FROM public.scheduled_games WHERE game_id=fresh_opener),
    'A new season-start game still uses the existing unbound flow';
END $$;

DO $$
DECLARE pilot UUID := current_setting('test.today_game')::UUID;
BEGIN
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.rollback_seed_game_data(pilot);
    RAISE EXCEPTION 'Expected sealed pilot rollback refusal';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  BEGIN
    PERFORM public.initialize_game_schedule(pilot);
    RAISE EXCEPTION 'Expected sealed pilot schedule refusal';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  UPDATE public.games SET status='active' WHERE id=pilot;
  ASSERT NOT EXISTS (SELECT FROM public.games WHERE id=pilot),
    'The dormant pilot is not visible in the normal game list';
  RESET ROLE;

  ASSERT (SELECT status='initializing' FROM public.games WHERE id=pilot),
    'The game owner cannot activate the private pilot';
  ASSERT (SELECT count(*)=523 FROM public.game_player_states WHERE game_id=pilot)
    AND (SELECT count(*)=523 FROM public.game_today_contracts WHERE game_id=pilot)
    AND (SELECT count(*)=1200 FROM public.scheduled_games WHERE game_id=pilot),
    'Legacy owner cleanup and scheduling cannot change the private pilot';
END $$;

CREATE FUNCTION pg_temp.fail_today_standings() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Injected late Today failure';
END $$;
CREATE TRIGGER today_test_failure BEFORE INSERT ON public.league_standings
FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_today_standings();

DO $$
DECLARE
  snapshot TEXT := current_setting('test.today_snapshot');
  team UUID := current_setting('test.selected_team')::UUID;
  picks INTEGER := (SELECT count(*) FROM public.game_pick_inventory);
BEGIN
  BEGIN
    PERFORM public.create_nba_today_game(auth.uid(), 'Tampered', team, snapshot || ' ');
    RAISE EXCEPTION 'Expected pin rejection';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='NBA Today initialization payload does not match the pinned pilot';
  END;
  BEGIN
    PERFORM public.create_nba_today_game(auth.uid(), 'Failed', team, snapshot);
    RAISE EXCEPTION 'Expected a late failure';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='Injected late Today failure';
  END;
  ASSERT (SELECT count(*)=3 FROM public.games)
    AND (SELECT count(*)=1 FROM public.game_today_snapshots)
    AND (SELECT count(*)=523 FROM public.game_today_contracts)
    AND (SELECT count(*)=525 FROM public.game_player_states)
    AND (SELECT count(*)=2940 FROM public.scheduled_games)
    AND (SELECT count(*)=90 FROM public.league_standings)
    AND (SELECT count(*)=picks FROM public.game_pick_inventory)
    AND (SELECT state=pg_temp.opening_state(id) FROM today_opening_baseline),
    'Late failure leaves no game, children, extra picks, or existing-save mutations';
END $$;
ROLLBACK;

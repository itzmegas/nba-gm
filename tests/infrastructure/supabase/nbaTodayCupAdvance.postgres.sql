BEGIN;

INSERT INTO auth.users(id) VALUES ('a7f06f29-cefc-4e44-ac76-711a496bbecc');
SELECT set_config('request.jwt.claim.sub', 'a7f06f29-cefc-4e44-ac76-711a496bbecc', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);

CREATE FUNCTION pg_temp.fail_championship_insert() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.competition_phase='cup_final' AND current_setting('test.fail_cup_final', true)='yes' THEN
    RAISE EXCEPTION 'Injected Championship scheduling failure';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER test_championship_failure BEFORE INSERT ON public.scheduled_games
  FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_championship_insert();

DO $$
DECLARE
  career UUID;
  day DATE := '2026-11-01';
  old_finals JSONB;
  phase_state JSONB;
  final_id UUID;
  finals_before INTEGER;
BEGIN
  career := public.create_nba_today_game(auth.uid(), 'November pilot Cup progression',
    (SELECT id FROM public.teams WHERE abbreviation='BOS'), current_setting('test.today_snapshot'));
  ASSERT (SELECT sealed FROM public.game_today_snapshots WHERE game_id=career),
    'Creation still leaves the pilot dormant';
  ASSERT (SELECT count(*)=10 FROM public.scheduled_games WHERE game_id=career
    AND nba_cup_group IS NOT NULL AND status='completed'), 'Exactly ten real group finals are seeded';
  ASSERT (SELECT count(*)=10
    FROM jsonb_array_elements(current_setting('test.cup_tiebreakers')::JSONB->'groupResults') r
    JOIN public.scheduled_games f ON f.nba_source_game_id=r->>'sourceGameId'
    WHERE f.game_id=career AND f.nba_cup_group IS NOT NULL AND f.status='completed'
      AND f.home_score=(r->>'homeRegulation')::INTEGER AND f.away_score=(r->>'awayRegulation')::INTEGER),
    'Admitted group scores agree with the pinned regulation evidence';
  SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_source_game_id) INTO old_finals
  FROM public.scheduled_games f WHERE game_id=career AND status='completed';

  -- The disposable fixture acts as database owner; there is no runtime unseal path.
  UPDATE public.game_today_snapshots SET sealed=false WHERE game_id=career;
  UPDATE public.games SET status='active' WHERE id=career;

  FOR day IN SELECT d::DATE FROM generate_series(DATE '2026-11-01', DATE '2026-12-07', INTERVAL '1 day') d LOOP
    IF day='2026-12-07' THEN
      SELECT count(*) INTO finals_before FROM public.scheduled_games WHERE game_id=career AND status='completed';
      SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id) INTO phase_state
      FROM public.league_standings s WHERE game_id=career;
      PERFORM set_config('test.fail_cup_final','yes',true);
      BEGIN
        PERFORM public.advance_simulation_day(career, day);
        RAISE EXCEPTION 'Expected a Championship scheduling failure';
      EXCEPTION WHEN raise_exception THEN
        ASSERT SQLERRM='Injected Championship scheduling failure';
      END;
      PERFORM set_config('test.fail_cup_final','no',true);
      ASSERT (SELECT simulation_date=day FROM public.games WHERE id=career)
        AND (SELECT count(*)=finals_before FROM public.scheduled_games WHERE game_id=career AND status='completed')
        AND phase_state=(SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id)
          FROM public.league_standings s WHERE game_id=career)
        AND NOT EXISTS (SELECT FROM public.scheduled_games WHERE game_id=career AND competition_phase='cup_final'),
        'A failed Championship write rolls back results, standings and the clock';
    END IF;
    PERFORM public.advance_simulation_day(career, day);
    IF day IN ('2026-11-26','2026-12-04','2026-12-07') THEN
      SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot) INTO phase_state
      FROM public.scheduled_games f WHERE game_id=career AND nba_cup_slot IS NOT NULL;
      IF day='2026-11-26' THEN
        ASSERT jsonb_array_length(phase_state)=26, 'Group closure generates exactly 26 slots';
      ELSIF day='2026-12-04' THEN
        ASSERT jsonb_array_length(phase_state)=30, 'Quarterfinal closure fills the 30 regular-season slots';
        ASSERT NOT EXISTS (SELECT FROM public.scheduled_games WHERE game_id=career
          AND competition_phase='cup_final'), 'No final before both semifinals are played';
      ELSE
        ASSERT jsonb_array_length(phase_state)=31, 'Semifinal closure creates exactly one Championship';
      END IF;
      PERFORM public.advance_simulation_day(career, day);
      ASSERT phase_state=(SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot)
        FROM public.scheduled_games f WHERE game_id=career AND nba_cup_slot IS NOT NULL),
        'A stale retry does not change or duplicate fixtures';
    END IF;
  END LOOP;

  SELECT f.id INTO STRICT final_id FROM public.scheduled_games f
  JOIN public.scheduled_games e ON e.game_id=f.game_id AND e.nba_cup_slot=27
  JOIN public.scheduled_games w ON w.game_id=f.game_id AND w.nba_cup_slot=28
  WHERE f.game_id=career AND f.nba_cup_slot=31 AND f.competition_phase='cup_final'
    AND f.status='scheduled' AND f.home_score IS NULL AND f.away_score IS NULL
    AND f.game_date='2026-12-11' AND f.simulated_tip_at=current_setting('test.cup_final_tip')::TIMESTAMPTZ
    AND f.nba_source_game_id IS NULL AND f.home_team_id=e.winner_team_id AND f.away_team_id=w.winner_team_id;
  ASSERT (SELECT count(*)=1230 FROM public.scheduled_games WHERE game_id=career AND competition_phase='regular_season')
    AND (SELECT count(*)=30 FROM public.teams t WHERE (SELECT count(*) FROM public.scheduled_games f
      WHERE f.game_id=career AND f.competition_phase='regular_season' AND t.id IN (f.home_team_id,f.away_team_id))=82),
    'All thirty teams have 82 regular-season games';

  FOR day IN SELECT d::DATE FROM generate_series(DATE '2026-12-08', DATE '2026-12-10', INTERVAL '1 day') d LOOP
    IF day='2026-12-10' THEN
      SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id) INTO phase_state FROM public.league_standings s WHERE game_id=career;
    END IF;
    PERFORM public.advance_simulation_day(career, day);
  END LOOP;
  ASSERT (SELECT status='completed' AND home_score<>away_score AND winner_team_id IN (home_team_id,away_team_id)
    FROM public.scheduled_games WHERE id=final_id), 'The Championship gets a simulated result';
  DECLARE
    final public.scheduled_games%ROWTYPE;
    seed BIGINT;
    home INTEGER;
    away INTEGER;
    api_role TEXT;
  BEGIN
    SELECT * INTO STRICT final FROM public.scheduled_games WHERE id=final_id;
    ASSERT NOT EXISTS (SELECT FROM public.game_box_scores WHERE scheduled_game_id=final_id),
      'The fixture exercises the score-only path';
    seed := ('x'||left(md5(format('%s:%s:%s:%s',
      career,final.game_date,final.home_team_id,final.away_team_id)),8))::bit(32)::BIGINT;
    home := greatest(70,round(105+
      (public.get_simulation_team_rating(career,final.home_team_id)-75)*0.55+
      (seed%2400)/100.0-12));
    away := greatest(70,round(105+
      (public.get_simulation_team_rating(career,final.away_team_id)-75)*0.55+
      ((seed/2400)%2400)/100.0-12));
    ASSERT final.home_score=home-CASE WHEN home=away AND seed%2=1 THEN 1 ELSE 0 END
      AND final.away_score=away-CASE WHEN home=away AND seed%2=0 THEN 1 ELSE 0 END,
      'The neutral final has no home scoring bonus or home tie preference';
    FOREACH api_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      ASSERT NOT has_schema_privilege(api_role,'nba_today_internal','USAGE')
        AND NOT has_function_privilege(api_role,
          'nba_today_internal.schedule_cup_championship(uuid)','EXECUTE'),
        'API roles cannot bypass the simulation to schedule the final';
    END LOOP;
  END;
  ASSERT phase_state=(SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id) FROM public.league_standings s WHERE game_id=career),
    'The Championship cannot change regular-season standings';
  PERFORM public.advance_simulation_day(career, '2026-12-10');
  ASSERT (SELECT count(*)=1 FROM public.scheduled_games WHERE game_id=career AND competition_phase='cup_final'),
    'Replaying the final date does not duplicate the Championship';
  ASSERT old_finals=(SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_source_game_id) FROM public.scheduled_games f
    WHERE game_id=career AND to_jsonb(f)->>'id' IN
      (SELECT item->>'id' FROM jsonb_array_elements(old_finals) item)),
    'Advancement does not rewrite any of the 88 admitted finals';

  FOR day IN SELECT d::DATE FROM generate_series(DATE '2026-12-11', DATE '2027-04-10', INTERVAL '1 day') d LOOP
    PERFORM public.advance_simulation_day(career, day);
  END LOOP;
  ASSERT (SELECT count(*)=1230 AND bool_and(status='completed') FROM public.scheduled_games
    WHERE game_id=career AND competition_phase='regular_season');
  ASSERT (SELECT count(*)=30 AND bool_and(wins+losses=82) AND sum(wins)=1230 AND sum(losses)=1230
    FROM public.league_standings WHERE game_id=career),
    'The season closes with 82 counted games per team, even for the two finalists';
END $$;

ROLLBACK;

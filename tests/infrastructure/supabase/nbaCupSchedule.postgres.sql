BEGIN;
INSERT INTO auth.users(id) VALUES (gen_random_uuid());
SELECT set_config('request.jwt.claim.sub', (SELECT id::TEXT FROM auth.users), true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);

INSERT INTO public.teams(nba_id, name, city, abbreviation, conference, base_rating)
SELECT nba_id, 'Team ' || nba_id, 'Local test', right(nba_id::TEXT, 3),
  CASE WHEN nba_id - 1610612700 = ANY(ARRAY[37,38,39,41,48,49,51,52,53,54,55,61,64,65,66])
    THEN 'East' ELSE 'West' END, 75
FROM generate_series(1610612737,1610612766) nba_id;

INSERT INTO public.games(user_id, name, selected_team_id, season_year, season_era_id, simulation_date, status)
VALUES (auth.uid(), 'NBA Cup local test', (SELECT id FROM teams WHERE nba_id=1610612737),
  2026, 'modern', DATE '2026-11-01', 'initializing');
SELECT set_config('test.cup_game', (SELECT id::TEXT FROM public.games WHERE name='NBA Cup local test'), true);
DO $$ BEGIN
  BEGIN
    PERFORM public.load_nba_cup_2026_base(current_setting('test.cup_game')::UUID, '[]');
    RAISE EXCEPTION 'Expected incomplete inventory rejection';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='NBA Cup base is not the complete 1,200-game calendar with 60 group games';
  END;
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games), 'A rejected load leaves no fixtures';
END $$;
SELECT public.load_nba_cup_2026_base(current_setting('test.cup_game')::UUID,
  current_setting('test.nba_inventory')::JSONB);

DO $$ BEGIN
  ASSERT (SELECT count(*)=1200 AND count(nba_cup_group)=60 AND count(nba_cup_slot)=0
    AND count(*) FILTER (WHERE status='completed')=0 FROM public.scheduled_games), 'Only scoreless base fixtures';
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games WHERE nba_source_game_id::BIGINT > 22601200
    OR competition_phase <> 'regular_season'), 'No provider placeholders or championship';
  ASSERT NOT EXISTS (SELECT FROM public.teams t WHERE
    (SELECT count(*) FROM public.scheduled_games WHERE home_team_id=t.id)<>40 OR
    (SELECT count(*) FROM public.scheduled_games WHERE away_team_id=t.id)<>40), '80 base games per mapped franchise';
  ASSERT (SELECT game_date='2026-11-18' FROM public.scheduled_games WHERE nba_source_game_id='0022600267'),
    'Late UTC tip keeps its ET date';
  ASSERT (SELECT simulation_date='2026-11-01' FROM public.games), 'No cutoff clock change';
  ASSERT NOT has_function_privilege('authenticated', 'public.load_nba_cup_2026_base(uuid,jsonb)', 'EXECUTE'),
    'Loading is internal to scenario bootstrap';
  ASSERT NOT has_function_privilege('authenticated', 'public.schedule_nba_cup_2026(uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.advance_simulation_day_core(uuid,date)', 'EXECUTE'),
    'Clients cannot bypass phase processing';
END $$;

-- Synthetic pre-cutoff finals stand in for the separately admitted opening results.
UPDATE public.scheduled_games SET status='completed', home_score=101, away_score=99,
  winner_team_id=home_team_id WHERE game_date < '2026-11-01';
INSERT INTO public.league_standings(game_id,team_id,wins,losses)
SELECT current_setting('test.cup_game')::UUID, t.id, count(*) FILTER (WHERE f.winner_team_id=t.id),
  count(*) FILTER (WHERE f.winner_team_id<>t.id) FROM public.teams t LEFT JOIN public.scheduled_games f
    ON f.status='completed' AND t.id IN (f.home_team_id,f.away_team_id) GROUP BY t.id;
UPDATE public.games SET status='active' WHERE id=current_setting('test.cup_game')::UUID;

DO $$
DECLARE career UUID := current_setting('test.cup_game')::UUID;
  day DATE := '2026-11-01'; phase_one JSONB; phase_two JSONB;
  before_standings JSONB;
BEGIN
  PERFORM public.advance_simulation_day(career, day);
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games WHERE game_date=day AND status='scheduled'),
    'The first advance plays the opening snapshot day without importing its future results';
  day := day + 1;
  WHILE day < '2026-11-26' LOOP
    PERFORM public.advance_simulation_day(career, day);
    day := day + 1;
  END LOOP;
  ASSERT (SELECT count(*)=0 FROM public.scheduled_games WHERE nba_cup_slot IS NOT NULL), 'Groups still open';
  SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id) INTO before_standings FROM public.league_standings s;
  INSERT INTO public.scheduled_games(game_id,season_year,game_date,home_team_id,away_team_id,nba_cup_slot,simulated_tip_at)
  SELECT career,2026,'2026-12-05',home_team_id,away_team_id,2,'2026-12-06T00:30:00Z'
  FROM public.scheduled_games WHERE nba_cup_group IS NOT NULL LIMIT 1;
  BEGIN
    PERFORM public.advance_simulation_day(career, '2026-11-26');
    RAISE EXCEPTION 'Expected a Cup slot conflict';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
  ASSERT (SELECT simulation_date='2026-11-26' FROM public.games WHERE id=career)
    AND NOT EXISTS (SELECT FROM public.scheduled_games WHERE game_date='2026-11-27' AND status='completed')
    AND before_standings=(SELECT jsonb_agg(to_jsonb(s) ORDER BY team_id) FROM public.league_standings s)
    AND (SELECT count(nba_cup_slot)=1 FROM public.scheduled_games),
    'A phase-write failure rolls back fixture results, standings and clock';
  DELETE FROM public.scheduled_games WHERE nba_cup_slot=2;
  PERFORM public.advance_simulation_day(career, '2026-11-26');
  ASSERT (SELECT count(*)=4 FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 1 AND 4
    AND game_date BETWEEN '2026-12-04' AND '2026-12-05'), 'Four quarterfinals on phase close';
  ASSERT (SELECT count(*)=22 FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 5 AND 26
    AND game_date IN ('2026-12-06','2026-12-07','2026-12-09','2026-12-10')), '22 games on phase close';
  ASSERT (SELECT count(*)=4 FROM public.scheduled_games f
    JOIN public.rank_nba_cup_2026(career) h ON h.team_id=f.home_team_id
    JOIN public.rank_nba_cup_2026(career) a ON a.team_id=f.away_team_id
    WHERE f.nba_cup_slot BETWEEN 1 AND 4 AND h.conference=a.conference
      AND (h.cup_seed,a.cup_seed) IN ((1,4),(2,3))), 'Quarterfinal bracket and hosts follow seeds';
  SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot) INTO phase_one FROM public.scheduled_games f
    WHERE nba_cup_slot IS NOT NULL;
  PERFORM public.advance_simulation_day(career, '2026-11-26');
  ASSERT phase_one = (SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot) FROM public.scheduled_games f
    WHERE nba_cup_slot IS NOT NULL), 'Closing groups again is a no-op';
  day := '2026-11-27';
  WHILE day < '2026-12-04' LOOP
    PERFORM public.advance_simulation_day(career, day);
    day := day + 1;
  END LOOP;
  ASSERT (SELECT count(*)=2 FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 1 AND 4
    AND status='completed'), 'Only first night of quarterfinals complete';
  ASSERT (SELECT count(*)=0 FROM public.scheduled_games WHERE nba_cup_slot>=27), 'Quarterfinals still open';
  PERFORM public.advance_simulation_day(career, '2026-12-04');
  ASSERT (SELECT count(*)=2 FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 27 AND 28
    AND game_date BETWEEN '2026-12-08' AND '2026-12-09'), 'Two semifinals on phase close';
  ASSERT (SELECT count(*)=2 FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 29 AND 30
    AND game_date IN ('2026-12-07','2026-12-09','2026-12-10')), 'Two loser games on phase close';
  SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot) INTO phase_two FROM public.scheduled_games f
    WHERE nba_cup_slot>=27;
  PERFORM public.advance_simulation_day(career, '2026-12-04');
  ASSERT phase_two = (SELECT jsonb_agg(to_jsonb(f) ORDER BY nba_cup_slot) FROM public.scheduled_games f
    WHERE nba_cup_slot>=27), 'Closing quarters again is a no-op';
  PERFORM public.schedule_nba_cup_2026(career);
  ASSERT (SELECT count(*)=1230 FROM public.scheduled_games), 'Reentering the phase scheduler is a no-op';

  day := '2026-12-05';
  WHILE day < '2027-04-11' LOOP
    PERFORM public.advance_simulation_day(career, day);
    day := day + 1;
  END LOOP;
  ASSERT (SELECT count(*)=30 FROM public.league_standings WHERE game_id=career AND wins+losses=82),
    format('All Cup additions are played and counted in regular-season standings: %s',
      (SELECT jsonb_object_agg(n, teams) FROM (SELECT wins+losses AS n, count(*) AS teams
        FROM public.league_standings WHERE game_id=career GROUP BY n) counts));
END $$;

DO $$ BEGIN
  ASSERT (SELECT count(*)=1230 AND count(DISTINCT nba_cup_slot)=30
    AND bool_and(status='completed') FROM public.scheduled_games WHERE competition_phase='regular_season');
  ASSERT (SELECT count(*)=30 FROM public.teams t WHERE
    (SELECT count(*) FROM public.scheduled_games WHERE competition_phase='regular_season'
      AND t.id IN (home_team_id,away_team_id))=82), 'All thirty teams have 82 regular-season fixtures';
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games f WHERE nba_cup_slot IS NOT NULL AND
    (nba_source_game_id IS NOT NULL OR simulated_tip_at IS NULL
      OR (simulated_tip_at AT TIME ZONE 'America/New_York')::DATE<>game_date
      OR (simulated_tip_at AT TIME ZONE 'America/New_York')::TIME
        NOT IN ('19:00','19:30','21:30','22:00'))), 'Simulated ET tips and no official identity';
  ASSERT (SELECT count(*)=2 FROM public.scheduled_games f JOIN public.teams h ON h.id=f.home_team_id
    JOIN public.teams a ON a.id=f.away_team_id WHERE nba_cup_slot BETWEEN 5 AND 26 AND h.conference<>a.conference);
  ASSERT NOT EXISTS (
    SELECT FROM public.scheduled_games f WHERE nba_cup_slot BETWEEN 5 AND 26
    GROUP BY least(f.home_team_id,f.away_team_id), greatest(f.home_team_id,f.away_team_id)
    HAVING count(*)>1), 'Nonqualifiers do not repeat opponents';
  ASSERT (SELECT count(*)=22 FROM public.teams t WHERE
    (SELECT count(*) FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 5 AND 26 AND home_team_id=t.id)=1
    AND (SELECT count(*) FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 5 AND 26 AND away_team_id=t.id)=1),
    'Nonqualifiers host and travel once';
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games a JOIN public.scheduled_games b
    ON a.id<>b.id AND a.game_date=b.game_date
    AND (a.home_team_id IN (b.home_team_id,b.away_team_id) OR a.away_team_id IN (b.home_team_id,b.away_team_id))
    WHERE a.nba_cup_slot IS NOT NULL), 'No double-booking or conflict with base dates';
  ASSERT NOT EXISTS (SELECT FROM public.scheduled_games f WHERE f.nba_cup_slot BETWEEN 27 AND 30
    AND EXISTS (SELECT FROM public.scheduled_games q WHERE q.nba_cup_slot BETWEEN 1 AND 4
      AND ((q.winner_team_id IN (f.home_team_id,f.away_team_id)) <> (f.nba_cup_slot<=28))
      AND (q.home_team_id IN (f.home_team_id,f.away_team_id) OR q.away_team_id IN (f.home_team_id,f.away_team_id)))),
    'Quarterfinal winners advance; losers play each other';
  ASSERT (SELECT count(*)=2 FROM public.scheduled_games f
    JOIN public.rank_nba_cup_2026(current_setting('test.cup_game')::UUID) h ON h.team_id=f.home_team_id
    JOIN public.rank_nba_cup_2026(current_setting('test.cup_game')::UUID) a ON a.team_id=f.away_team_id
    WHERE f.nba_cup_slot BETWEEN 27 AND 28 AND h.cup_seed<a.cup_seed AND h.conference=a.conference),
    'Higher seed hosts each semifinal';
END $$;

-- Exercise all winner combinations deterministically, including two away wins.
DO $$
DECLARE
  career UUID := current_setting('test.cup_game')::UUID;
  first_host_wins BOOLEAN; second_host_wins BOOLEAN;
BEGIN
  UPDATE public.games SET simulation_date='2026-12-05' WHERE id=career;
  FOREACH first_host_wins IN ARRAY ARRAY[true,false] LOOP
    FOREACH second_host_wins IN ARRAY ARRAY[true,false] LOOP
      DELETE FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 27 AND 30;
      WITH outcomes AS (
        SELECT id, CASE WHEN nba_cup_slot IN (1,3) THEN first_host_wins
          ELSE second_host_wins END AS host_won FROM public.scheduled_games WHERE nba_cup_slot BETWEEN 1 AND 4
      )
      UPDATE public.scheduled_games q SET
        home_score=CASE WHEN o.host_won THEN 110 ELSE 100 END,
        away_score=CASE WHEN o.host_won THEN 100 ELSE 110 END,
        winner_team_id=CASE WHEN o.host_won THEN q.home_team_id ELSE q.away_team_id END
      FROM outcomes o WHERE q.id=o.id;
      PERFORM public.schedule_nba_cup_2026(career);
      ASSERT (
        SELECT count(*)=4 FROM public.scheduled_games f
        JOIN public.rank_nba_cup_2026(career) h ON h.team_id=f.home_team_id
        JOIN public.rank_nba_cup_2026(career) a ON a.team_id=f.away_team_id
        WHERE f.nba_cup_slot BETWEEN 27 AND 30 AND h.cup_seed<a.cup_seed AND h.conference=a.conference
      ), 'Every quarterfinal outcome preserves higher-seed hosting';
    END LOOP;
  END LOOP;
END $$;
ROLLBACK;

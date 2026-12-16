BEGIN;

ALTER TABLE public.scheduled_games
  DROP CONSTRAINT scheduled_games_competition_phase_check,
  DROP CONSTRAINT nba_cup_simulated_identity,
  ADD CONSTRAINT scheduled_games_competition_phase_check CHECK (
    competition_phase IN ('regular_season', 'play_in', 'playoffs')
    OR (competition_phase='cup_final' AND nba_cup_slot IS NOT DISTINCT FROM 31)),
  ADD CONSTRAINT nba_cup_simulated_identity CHECK (
    (nba_cup_slot IS NULL AND simulated_tip_at IS NULL) OR
    (nba_cup_slot IS NOT NULL AND simulated_tip_at IS NOT NULL
      AND nba_source_game_id IS NULL AND nba_cup_group IS NULL AND season_year=2026
      AND (simulated_tip_at AT TIME ZONE 'America/New_York')::DATE=game_date
      AND ((nba_cup_slot BETWEEN 1 AND 30 AND competition_phase='regular_season')
        OR (nba_cup_slot=31 AND competition_phase='cup_final' AND game_date='2026-12-11'
          AND simulated_tip_at='2026-12-12T01:00:00Z'::TIMESTAMPTZ))));

CREATE FUNCTION nba_today_internal.schedule_cup_championship(p_game_id UUID)
RETURNS VOID LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE career public.games%ROWTYPE; inserted INTEGER;
BEGIN
  SELECT g.* INTO career FROM public.games g JOIN public.game_today_snapshots s ON s.game_id=g.id
  WHERE g.id=p_game_id AND g.season_year=2026 AND g.status='active' AND NOT s.sealed FOR UPDATE OF g;
  IF NOT FOUND OR career.simulation_date<>'2026-12-08' OR EXISTS (
    SELECT FROM public.scheduled_games WHERE game_id=p_game_id AND nba_cup_slot=31
  ) THEN RETURN; END IF;

  -- East/West give stable sides at the neutral site, not a home advantage or real-world opponents.
  INSERT INTO public.scheduled_games(game_id,season_year,competition_phase,game_date,
    home_team_id,away_team_id,nba_cup_slot,simulated_tip_at)
  SELECT p_game_id,2026,'cup_final','2026-12-11',e.winner_team_id,w.winner_team_id,31,'2026-12-12T01:00:00Z'
  FROM public.scheduled_games e JOIN public.scheduled_games w ON w.game_id=e.game_id
  WHERE e.game_id=p_game_id AND e.nba_cup_slot=27 AND w.nba_cup_slot=28
    AND e.status='completed' AND w.status='completed'
    AND e.home_score<>e.away_score AND w.home_score<>w.away_score
    AND e.winner_team_id=CASE WHEN e.home_score>e.away_score THEN e.home_team_id ELSE e.away_team_id END
    AND w.winner_team_id=CASE WHEN w.home_score>w.away_score THEN w.home_team_id ELSE w.away_team_id END
    AND e.winner_team_id<>w.winner_team_id;
  GET DIAGNOSTICS inserted=ROW_COUNT;
  IF inserted<>1 THEN RAISE EXCEPTION 'NBA Cup semifinal results are incomplete or inconsistent'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION nba_today_internal.schedule_cup_championship(UUID)
  FROM PUBLIC, anon, authenticated, service_role;

-- Preserve the existing day engine and its API. Only the new phase changes the
-- score-only home bonus and standings update; its closure runs under the same game lock.
CREATE OR REPLACE FUNCTION public.advance_simulation_day_core(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (
  new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID,
  away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID,
  standing_team_id UUID, wins INTEGER, losses INTEGER
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_new_date DATE;
  v_match public.scheduled_games%ROWTYPE;
  v_home_rating SMALLINT;
  v_away_rating SMALLINT;
  v_home_score SMALLINT;
  v_away_score SMALLINT;
  v_winner UUID;
  v_seed BIGINT;
  v_count INTEGER := 0;
  v_box_score JSONB;
BEGIN
  SELECT * INTO v_game FROM public.games WHERE id = p_game_id AND user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF v_game.simulation_date IS DISTINCT FROM p_expected_date THEN
    new_date := v_game.simulation_date;
    season_complete := v_game.simulation_date >= make_date(v_game.season_year + 1, 4, 15);
    RETURN NEXT; RETURN;
  END IF;
  v_new_date := v_game.simulation_date + 1;
  IF v_new_date > make_date(v_game.season_year + 1, 4, 15) THEN
    new_date := v_game.simulation_date; season_complete := true; RETURN NEXT; RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.scheduled_games WHERE game_id = p_game_id) THEN
    WITH teams_ordered AS (SELECT id, row_number() OVER (ORDER BY nba_id) - 1 AS slot FROM public.teams),
    rounds AS (
      SELECT c, r, 0 AS home_slot, 1 + r % 29 AS away_slot
      FROM generate_series(0, 1) AS cycles(c) CROSS JOIN generate_series(0, 28) AS round_values(r)
      UNION ALL
      SELECT c, r, 1 + (r + k) % 29, 1 + (r - k + 29) % 29
      FROM generate_series(0, 1) AS cycles(c) CROSS JOIN generate_series(0, 28) AS round_values(r)
      CROSS JOIN generate_series(1, 14) AS pairs(k)
    )
    INSERT INTO public.scheduled_games (game_id, game_date, home_team_id, away_team_id)
    SELECT p_game_id, make_date(v_game.season_year, 10, 15) + (((c * 29 + r) * 182 / 57)::INTEGER),
      home.id, away.id FROM rounds
    JOIN teams_ordered home ON home.slot = CASE WHEN c = 0 THEN home_slot ELSE away_slot END
    JOIN teams_ordered away ON away.slot = CASE WHEN c = 0 THEN away_slot ELSE home_slot END;
    INSERT INTO public.league_standings (game_id, team_id)
    SELECT p_game_id, id FROM public.teams ON CONFLICT DO NOTHING;
  END IF;
  -- The midnight snapshot opens before its first day's tips, unlike a simulated day-end.
  FOR v_match IN SELECT * FROM public.scheduled_games
    WHERE game_id = p_game_id AND status = 'scheduled' AND (game_date = v_new_date OR (
      game_date = v_game.simulation_date AND nba_source_game_id IS NOT NULL)) ORDER BY game_date,id FOR UPDATE
  LOOP
    v_box_score := public.simulate_fixture_box_score(v_match.id);
    IF v_box_score IS NOT NULL THEN
      v_home_score := (v_box_score->>'homeScore')::SMALLINT;
      v_away_score := (v_box_score->>'awayScore')::SMALLINT;
    ELSE
      v_home_rating := public.get_simulation_team_rating(p_game_id, v_match.home_team_id);
      v_away_rating := public.get_simulation_team_rating(p_game_id, v_match.away_team_id);
      v_seed := ('x' || substr(md5(p_game_id::TEXT || ':' || v_match.game_date::TEXT || ':' ||
        v_match.home_team_id::TEXT || ':' || v_match.away_team_id::TEXT), 1, 8))::bit(32)::bigint;
      v_home_score := greatest(70, round(105 +
        (v_home_rating + CASE WHEN v_match.competition_phase='cup_final' THEN 0 ELSE 3 END - 75) * 0.55 +
        (mod(abs(v_seed), 2400) / 100.0 - 12)));
      v_away_score := greatest(70, round(105 + (v_away_rating - 75) * 0.55 +
        (mod(abs(v_seed / 2400), 2400) / 100.0 - 12)));
      IF v_home_score = v_away_score THEN
        IF v_match.competition_phase='cup_final' AND mod(v_seed, 2)=1 THEN
          v_home_score := v_home_score - 1;
        ELSE
          v_away_score := v_away_score - 1;
        END IF;
      END IF;
    END IF;
    v_winner := CASE WHEN v_home_score > v_away_score THEN v_match.home_team_id ELSE v_match.away_team_id END;
    UPDATE public.scheduled_games SET status = 'completed', home_score = v_home_score,
      away_score = v_away_score, winner_team_id = v_winner WHERE id = v_match.id;
    IF v_match.competition_phase<>'cup_final' THEN
      UPDATE public.league_standings SET wins = league_standings.wins + CASE WHEN team_id = v_winner THEN 1 ELSE 0 END,
        losses = league_standings.losses + CASE WHEN team_id <> v_winner AND team_id IN (v_match.home_team_id, v_match.away_team_id)
          THEN 1 ELSE 0 END
      WHERE game_id = p_game_id AND team_id IN (v_match.home_team_id, v_match.away_team_id);
    END IF;
    new_date := v_new_date; season_complete := false; result_id := v_match.id;
    home_team_id := v_match.home_team_id; away_team_id := v_match.away_team_id;
    home_score := v_home_score; away_score := v_away_score; winner_team_id := v_winner;
    standing_team_id := NULL; wins := NULL; losses := NULL; v_count := v_count + 1; RETURN NEXT;
  END LOOP;
  UPDATE public.games SET simulation_date = v_new_date, updated_at = now() WHERE id = p_game_id;
  IF v_new_date IN ('2026-11-27','2026-12-05') THEN
    PERFORM public.schedule_nba_cup_2026(p_game_id);
  ELSIF v_new_date='2026-12-08' THEN
    PERFORM nba_today_internal.schedule_cup_championship(p_game_id);
  END IF;
  IF v_count = 0 THEN new_date := v_new_date; season_complete := false; RETURN NEXT; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day_core(UUID,DATE) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;

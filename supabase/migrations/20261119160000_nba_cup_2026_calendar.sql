BEGIN;

ALTER TABLE public.scheduled_games
  ADD COLUMN nba_source_game_id TEXT,
  ADD COLUMN nba_cup_group TEXT,
  ADD COLUMN nba_cup_slot SMALLINT,
  ADD COLUMN simulated_tip_at TIMESTAMPTZ,
  ADD CONSTRAINT nba_base_identity CHECK (nba_source_game_id IS NULL OR (
    season_year = 2026 AND competition_phase = 'regular_season'
    AND nba_source_game_id ~ '^00226[0-9]{5}$'
    AND nba_source_game_id BETWEEN '0022600001' AND '0022601200')),
  ADD CONSTRAINT nba_cup_group_identity CHECK (nba_cup_group IS NULL OR (
    nba_source_game_id IS NOT NULL AND nba_cup_group ~ '^(East|West) [ABC]$')),
  ADD CONSTRAINT nba_cup_simulated_identity CHECK (
    (nba_cup_slot IS NULL AND simulated_tip_at IS NULL) OR
    (nba_cup_slot IS NOT NULL AND nba_cup_slot BETWEEN 1 AND 30 AND simulated_tip_at IS NOT NULL
      AND nba_source_game_id IS NULL AND nba_cup_group IS NULL AND season_year = 2026
      AND competition_phase = 'regular_season'
      AND (simulated_tip_at AT TIME ZONE 'America/New_York')::DATE = game_date)),
  ADD UNIQUE (game_id, nba_source_game_id),
  ADD UNIQUE (game_id, nba_cup_slot);

-- October NBA Cup 101 group draw, final 2025–26 wins, and rounded arena coordinates.
-- Official NBA identifiers, not instance-specific teams.id values.
CREATE VIEW public.nba_cup_2026_teams AS
SELECT 1610612700 + seed.suffix AS nba_id, seed.cup_group,
  split_part(seed.cup_group, ' ', 1) AS conference, seed.prior_wins, seed.lat, seed.lon
FROM (VALUES
  (37,'East C',46,34,-84), (38,'East C',56,42,-71), (39,'East B',52,41,-82),
  (40,'West B',26,30,-90), (41,'East C',31,42,-88), (42,'West A',26,33,-97),
  (43,'West A',54,40,-105), (44,'West C',37,38,-122), (45,'West A',52,30,-95),
  (46,'West B',42,34,-118), (47,'West C',53,34,-118), (48,'East B',43,26,-80),
  (49,'East A',32,43,-88), (50,'West B',49,45,-93), (51,'East A',20,41,-74),
  (52,'East B',53,41,-74), (53,'East A',45,29,-81), (54,'East B',19,40,-86),
  (55,'East B',45,40,-75), (56,'West A',45,33,-112), (57,'West C',42,46,-123),
  (58,'West C',22,39,-121), (59,'West C',62,29,-98), (60,'West B',64,35,-98),
  (61,'East A',46,44,-79), (62,'West A',22,41,-112), (63,'West B',25,35,-90),
  (64,'East C',17,39,-77), (65,'East A',60,42,-83), (66,'East C',44,35,-81)
) seed(suffix, cup_group, prior_wins, lat, lon);
REVOKE ALL ON public.nba_cup_2026_teams FROM PUBLIC, anon, authenticated, service_role;

-- For a future admitted scenario initializer only. This loads fixture identity, never
-- scores, completion evidence, standings or the simulation date.
CREATE FUNCTION public.load_nba_cup_2026_base(p_game_id UUID, p_inventory JSONB)
RETURNS VOID LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE career public.games%ROWTYPE;
BEGIN
  SELECT * INTO STRICT career FROM public.games WHERE id=p_game_id FOR UPDATE;
  IF career.season_year <> 2026 OR career.status <> 'initializing'
    OR EXISTS (SELECT FROM public.scheduled_games f WHERE f.game_id=p_game_id) THEN
    RAISE EXCEPTION 'NBA Cup base requires a new initializing 2026–27 career';
  END IF;

  INSERT INTO public.scheduled_games(game_id, season_year, game_date, home_team_id, away_team_id,
    nba_source_game_id, nba_cup_group)
  SELECT p_game_id, 2026, (i."scheduledAt" AT TIME ZONE 'America/New_York')::DATE,
    h.id, a.id, i."sourceGameId", CASE WHEN i."cupStage"='group' THEN ht.cup_group END
  FROM jsonb_to_recordset(p_inventory) i("sourceGameId" TEXT, "competitionPhase" TEXT, "cupStage" TEXT,
    "scheduledAt" TIMESTAMPTZ, "homeNbaTeamId" INTEGER, "awayNbaTeamId" INTEGER)
  JOIN public.teams h ON h.nba_id=i."homeNbaTeamId"
  JOIN public.teams a ON a.nba_id=i."awayNbaTeamId"
  JOIN public.nba_cup_2026_teams ht ON ht.nba_id=h.nba_id AND ht.conference=h.conference
  JOIN public.nba_cup_2026_teams at ON at.nba_id=a.nba_id AND at.conference=a.conference
  WHERE i."competitionPhase"='regular_season' AND i."sourceGameId" BETWEEN '0022600001' AND '0022601200'
    AND i."scheduledAt" IS NOT NULL AND h.id<>a.id
    AND (i."cupStage" IS NULL OR (i."cupStage"='group' AND ht.cup_group=at.cup_group));

  IF (SELECT count(*)<>1200 OR count(nba_cup_group)<>60 FROM public.scheduled_games WHERE game_id=p_game_id)
    OR EXISTS (
      SELECT FROM public.teams t JOIN public.nba_cup_2026_teams ct USING (nba_id)
      LEFT JOIN public.scheduled_games f ON f.game_id=p_game_id AND t.id IN (f.home_team_id,f.away_team_id)
      GROUP BY t.id HAVING count(*) FILTER (WHERE f.home_team_id=t.id)<>40
        OR count(*) FILTER (WHERE f.away_team_id=t.id)<>40
        OR count(*) FILTER (WHERE f.nba_cup_group IS NOT NULL AND f.home_team_id=t.id)<>2
        OR count(*) FILTER (WHERE f.nba_cup_group IS NOT NULL AND f.away_team_id=t.id)<>2)
    OR EXISTS (
      SELECT FROM public.scheduled_games f WHERE f.game_id=p_game_id AND f.nba_cup_group IS NOT NULL
      GROUP BY least(f.home_team_id,f.away_team_id), greatest(f.home_team_id,f.away_team_id)
      HAVING count(*)<>1) THEN
    RAISE EXCEPTION 'NBA Cup base is not the complete 1,200-game calendar with 60 group games';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.load_nba_cup_2026_base(UUID,JSONB) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.rank_nba_cup_2026(p_game_id UUID)
RETURNS TABLE (team_id UUID, conference TEXT, cup_seed BIGINT)
LANGUAGE sql STABLE SET search_path = pg_catalog, public, pg_temp AS $$
  WITH games AS (
    SELECT f.*, CASE WHEN (b.payload->>'overtimes')::INTEGER > 0
      THEN (b.payload->>'regulationTieScore')::INTEGER END AS regulation_tie
    FROM public.scheduled_games f LEFT JOIN public.game_box_scores b ON b.scheduled_game_id=f.id
    WHERE f.game_id=p_game_id AND f.nba_cup_group IS NOT NULL
  ), appearances AS (
    SELECT game.nba_cup_group, side.*, side.team_id=game.winner_team_id AS won
    FROM games game CROSS JOIN LATERAL (VALUES
      (home_team_id,away_team_id,coalesce(regulation_tie,home_score),coalesce(regulation_tie,away_score)),
      (away_team_id,home_team_id,coalesce(regulation_tie,away_score),coalesce(regulation_tie,home_score))
    ) side(team_id,opponent_id,points,opponent_points)
  ), totals AS (
    SELECT a.team_id, a.nba_cup_group, ct.conference, ct.prior_wins,
      md5(p_game_id::TEXT || ':nba-cup-2026-draw:' || ct.nba_id::TEXT) AS draw,
      ct.nba_id, count(*) FILTER (WHERE a.won) AS wins, sum(a.points) AS points,
      sum(a.points-a.opponent_points) AS differential
    FROM appearances a JOIN public.teams t ON t.id=a.team_id
    JOIN public.nba_cup_2026_teams ct USING (nba_id)
    GROUP BY a.team_id, a.nba_cup_group, ct.conference, ct.prior_wins, ct.nba_id
  ), head_to_head AS (
    SELECT a.team_id, count(*) FILTER (WHERE a.won) AS tied_wins
    FROM appearances a JOIN totals t ON t.team_id=a.team_id
    JOIN totals o ON o.team_id=a.opponent_id AND o.wins=t.wins GROUP BY a.team_id
  ), groups AS (
    SELECT t.*, row_number() OVER (PARTITION BY nba_cup_group ORDER BY wins DESC,
      coalesce(h.tied_wins,0) DESC, differential DESC, points DESC, prior_wins DESC, draw, nba_id) AS group_rank
    FROM totals t LEFT JOIN head_to_head h USING (team_id)
  ), wild_card AS (
    SELECT DISTINCT ON (conference) g.team_id FROM groups g WHERE group_rank=2
    ORDER BY conference, wins DESC, differential DESC, points DESC, prior_wins DESC, draw, nba_id
  )
  SELECT g.team_id, g.conference, row_number() OVER (PARTITION BY g.conference ORDER BY
    CASE WHEN group_rank=1 THEN 1 WHEN w.team_id IS NOT NULL THEN 2 ELSE 3 END,
    wins DESC, differential DESC, points DESC, prior_wins DESC, draw, nba_id)
  FROM groups g LEFT JOIN wild_card w USING (team_id);
$$;
REVOKE ALL ON FUNCTION public.rank_nba_cup_2026(UUID) FROM PUBLIC, anon, authenticated, service_role;

-- Exact disjoint matching for the two off-night rounds, preferring opponents with three
-- base meetings. Cross-conference games are restricted to the bottom four of each
-- conference and minimize approximate arena distance, with no repeat interconference team.
CREATE FUNCTION public.pair_nba_cup_2026_nonqualifiers(p_game_id UUID, p_east UUID[], p_west UUID[])
RETURNS TABLE (round_no INTEGER, home_id UUID, away_id UUID)
LANGUAGE sql STABLE SET search_path = pg_catalog, public, pg_temp AS $$
  WITH RECURSIVE conf(c, ids) AS (VALUES (1,p_east),(2,p_west)),
  locations AS (
    SELECT c, i.id, i.position, t.lat, t.lon FROM conf
    CROSS JOIN LATERAL unnest(ids) WITH ORDINALITY i(id,position)
    JOIN public.teams lt ON lt.id=i.id JOIN public.nba_cup_2026_teams t USING(nba_id)
    WHERE i.position>=8
  ), cross_options AS (
    SELECT e.id AS east, w.id AS west, e.position AS e_pos, w.position AS w_pos,
      power(e.lat-w.lat,2) + 0.55*power(e.lon-w.lon,2) AS distance
    FROM locations e CROSS JOIN locations w WHERE e.c=1 AND w.c=2
  ), cross_games AS (
    SELECT a.east AS east1, a.west AS west1, b.east AS east2, b.west AS west2
    FROM cross_options a JOIN cross_options b ON a.east<>b.east AND a.west<>b.west
    ORDER BY a.distance+b.distance, a.e_pos+b.e_pos+a.w_pos+b.w_pos DESC,
      a.e_pos DESC, a.w_pos DESC, b.e_pos DESC, b.w_pos DESC LIMIT 1
  ), round_teams AS (
    SELECT c, r, array_remove(ids, CASE (c,r) WHEN (1,1) THEN east1 WHEN (1,2) THEN east2
      WHEN (2,1) THEN west1 ELSE west2 END) AS remaining
    FROM conf CROSS JOIN generate_series(1,2) r CROSS JOIN cross_games
  ), base AS (
    SELECT least(home_team_id,away_team_id) AS a, greatest(home_team_id,away_team_id) AS b,
      count(*) AS meetings FROM public.scheduled_games f WHERE f.game_id=p_game_id
      AND f.nba_source_game_id IS NOT NULL GROUP BY 1,2
  ), matchings(c,r,remaining,edges,cost) AS (
    SELECT c,r,remaining,ARRAY[]::TEXT[],0 FROM round_teams
    UNION ALL
    SELECT m.c,m.r,array_remove(m.remaining[2:],o.id),m.edges || (e.a::TEXT || ':' || e.b::TEXT),
      m.cost + CASE WHEN b.meetings=3 THEN 0 WHEN b.meetings=4 THEN 2 ELSE 1 END
    FROM matchings m CROSS JOIN LATERAL unnest(m.remaining[2:]) o(id)
    CROSS JOIN LATERAL (SELECT least(m.remaining[1],o.id) AS a, greatest(m.remaining[1],o.id) AS b) e
    LEFT JOIN base b ON (b.a,b.b)=(e.a,e.b)
  ), completed AS MATERIALIZED (
    SELECT * FROM matchings WHERE cardinality(remaining)=0
  ), best AS (
    SELECT DISTINCT ON (a.c) a.c, a.edges AS first_round, b.edges AS second_round
    FROM completed a CROSS JOIN LATERAL (
      SELECT b.edges,b.cost FROM completed b WHERE a.c=b.c AND b.r=2 AND NOT a.edges && b.edges
      ORDER BY b.cost,b.edges LIMIT 1
    ) b WHERE a.r=1
    ORDER BY a.c, a.cost+b.cost, a.edges, b.edges
  ), games AS (
    SELECT r, split_part(pair,':',1)::UUID AS a, split_part(pair,':',2)::UUID AS b
    FROM best CROSS JOIN generate_series(1,2) r
    CROSS JOIN LATERAL unnest(CASE r WHEN 1 THEN first_round ELSE second_round END) pair
    UNION ALL SELECT 1,east1,west1 FROM cross_games
    UNION ALL SELECT 2,east2,west2 FROM cross_games
  ), edges AS (
    SELECT r,a,b FROM games UNION ALL SELECT r,b,a FROM games
  ), walk(start_id,a,b,r) AS (
    SELECT e.a,e.a,e.b,e.r FROM edges e WHERE e.r=1
    UNION ALL SELECT w.start_id,e.a,e.b,e.r FROM walk w
      JOIN edges e ON e.a=w.b AND e.r<>w.r WHERE w.b<>w.start_id
  )
  -- Orient each alternating cycle so every nonqualifier hosts once and travels once.
  SELECT DISTINCT ON (w.a) w.r,w.a,w.b FROM walk w ORDER BY w.a,w.start_id;
$$;
REVOKE ALL ON FUNCTION public.pair_nba_cup_2026_nonqualifiers(UUID,UUID[],UUID[]) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.schedule_nba_cup_2026(p_game_id UUID)
RETURNS VOID LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE career public.games%ROWTYPE; east UUID[]; west UUID[]; fixtures INTEGER;
BEGIN
  SELECT * INTO STRICT career FROM public.games WHERE id=p_game_id FOR UPDATE;
  IF career.season_year<>2026 OR career.simulation_date<'2026-11-27' OR NOT EXISTS (
    SELECT FROM public.scheduled_games WHERE game_id=p_game_id AND nba_cup_group IS NOT NULL
  ) THEN RETURN; END IF;

  IF NOT EXISTS (SELECT FROM public.scheduled_games WHERE game_id=p_game_id AND nba_cup_slot=1) THEN
    IF EXISTS (SELECT FROM public.scheduled_games f LEFT JOIN public.game_box_scores b ON b.scheduled_game_id=f.id
      WHERE f.game_id=p_game_id AND f.nba_cup_group IS NOT NULL AND
      (f.status<>'completed' OR f.home_score IS NULL OR f.away_score IS NULL OR f.home_score=f.away_score
        OR f.game_date>career.simulation_date OR f.winner_team_id IS DISTINCT FROM
          CASE WHEN f.home_score>f.away_score THEN f.home_team_id ELSE f.away_team_id END
        OR ((b.payload->>'overtimes')::INTEGER>0 AND b.payload->>'regulationTieScore' IS NULL))) THEN
      RAISE EXCEPTION 'NBA Cup group results are incomplete or inconsistent';
    END IF;
    SELECT array_agg(team_id ORDER BY cup_seed) FILTER (WHERE conference='East'),
      array_agg(team_id ORDER BY cup_seed) FILTER (WHERE conference='West') INTO east,west
      FROM public.rank_nba_cup_2026(p_game_id);
    IF cardinality(east) IS DISTINCT FROM 15 OR cardinality(west) IS DISTINCT FROM 15 THEN
      RAISE EXCEPTION 'NBA Cup requires fifteen ranked teams per conference';
    END IF;

    WITH pairs(slot,day,home_id,away_id) AS (
      VALUES (1,4,east[1],east[4]), (2,5,east[2],east[3]), (3,4,west[1],west[4]), (4,5,west[2],west[3])
      UNION ALL
      SELECT 4+row_number() OVER (ORDER BY round_no,p.home_id), CASE round_no WHEN 1 THEN 6 ELSE 10 END,
        p.home_id,p.away_id FROM public.pair_nba_cup_2026_nonqualifiers(p_game_id,east[5:15],west[5:15]) p
    )
    INSERT INTO public.scheduled_games(game_id,season_year,game_date,home_team_id,away_team_id,nba_cup_slot,simulated_tip_at)
    SELECT p_game_id,2026,make_date(2026,12,day),home_id,away_id,slot,
      (make_date(2026,12,day) + CASE WHEN ct.lon<=-102 THEN TIME '22:00' ELSE TIME '19:30' END)
        AT TIME ZONE 'America/New_York'
    FROM pairs JOIN public.teams t ON t.id=home_id JOIN public.nba_cup_2026_teams ct USING (nba_id)
    WHERE make_date(2026,12,day)>career.simulation_date;
    GET DIAGNOSTICS fixtures=ROW_COUNT;
    IF fixtures<>26 THEN RAISE EXCEPTION 'NBA Cup group closure did not schedule all 26 fixtures'; END IF;
  END IF;

  IF career.simulation_date>='2026-12-05' AND NOT EXISTS (
    SELECT FROM public.scheduled_games WHERE game_id=p_game_id AND nba_cup_slot=27) THEN
    IF (SELECT count(*) FROM public.scheduled_games f WHERE f.game_id=p_game_id AND f.nba_cup_slot BETWEEN 1 AND 4
      AND f.status='completed' AND f.winner_team_id IN (f.away_team_id,f.home_team_id))<>4 THEN
      RAISE EXCEPTION 'NBA Cup quarterfinal results are incomplete';
    END IF;
    WITH outcomes AS (
      SELECT f.nba_cup_slot AS slot,f.winner_team_id AS winner,
        CASE WHEN f.winner_team_id=f.home_team_id THEN f.away_team_id ELSE f.home_team_id END AS loser,
        f.winner_team_id=f.home_team_id AS host_won
      FROM public.scheduled_games f WHERE f.game_id=p_game_id AND f.nba_cup_slot BETWEEN 1 AND 4
    ), pairs AS (
      SELECT 27+(a.slot-1)/2 AS slot,8 AS day,
        CASE WHEN a.host_won THEN a.winner ELSE b.winner END AS home_id,
        CASE WHEN a.host_won THEN b.winner ELSE a.winner END AS away_id
      FROM outcomes a JOIN outcomes b ON b.slot=a.slot+1 WHERE a.slot IN (1,3)
      UNION ALL
      SELECT 29+(a.slot-1)/2, 7,
        CASE WHEN NOT a.host_won THEN a.loser ELSE b.loser END,
        CASE WHEN NOT a.host_won THEN b.loser ELSE a.loser END
      FROM outcomes a JOIN outcomes b ON b.slot=a.slot+1 WHERE a.slot IN (1,3)
    )
    INSERT INTO public.scheduled_games(game_id,season_year,game_date,home_team_id,away_team_id,nba_cup_slot,simulated_tip_at)
    SELECT p_game_id,2026,make_date(2026,12,day),home_id,away_id,slot,
      (make_date(2026,12,day) + CASE WHEN ct.lon<=-102 THEN TIME '22:00' ELSE TIME '19:30' END)
        AT TIME ZONE 'America/New_York'
    FROM pairs JOIN public.teams t ON t.id=home_id JOIN public.nba_cup_2026_teams ct USING(nba_id)
    WHERE make_date(2026,12,day)>career.simulation_date;
    GET DIAGNOSTICS fixtures=ROW_COUNT;
    IF fixtures<>4 THEN RAISE EXCEPTION 'NBA Cup quarterfinal closure did not schedule all four fixtures'; END IF;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.schedule_nba_cup_2026(UUID) FROM PUBLIC, anon, authenticated, service_role;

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
      v_home_score := greatest(70, round(105 + (v_home_rating + 3 - 75) * 0.55 +
        (mod(abs(v_seed), 2400) / 100.0 - 12)));
      v_away_score := greatest(70, round(105 + (v_away_rating - 75) * 0.55 +
        (mod(abs(v_seed / 2400), 2400) / 100.0 - 12)));
      IF v_home_score = v_away_score THEN v_away_score := v_away_score - 1; END IF;
    END IF;
    v_winner := CASE WHEN v_home_score > v_away_score THEN v_match.home_team_id ELSE v_match.away_team_id END;
    UPDATE public.scheduled_games SET status = 'completed', home_score = v_home_score,
      away_score = v_away_score, winner_team_id = v_winner WHERE id = v_match.id;
    UPDATE public.league_standings SET wins = league_standings.wins + CASE WHEN team_id = v_winner THEN 1 ELSE 0 END,
      losses = league_standings.losses + CASE WHEN team_id <> v_winner AND team_id IN (v_match.home_team_id, v_match.away_team_id)
        THEN 1 ELSE 0 END
    WHERE game_id = p_game_id AND team_id IN (v_match.home_team_id, v_match.away_team_id);
    new_date := v_new_date; season_complete := false; result_id := v_match.id;
    home_team_id := v_match.home_team_id; away_team_id := v_match.away_team_id;
    home_score := v_home_score; away_score := v_away_score; winner_team_id := v_winner;
    standing_team_id := NULL; wins := NULL; losses := NULL; v_count := v_count + 1; RETURN NEXT;
  END LOOP;
  UPDATE public.games SET simulation_date = v_new_date, updated_at = now() WHERE id = p_game_id;
  IF v_new_date IN ('2026-11-27','2026-12-05') THEN
    PERFORM public.schedule_nba_cup_2026(p_game_id);
  END IF;
  IF v_count = 0 THEN new_date := v_new_date; season_complete := false; RETURN NEXT; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day_core(UUID,DATE) FROM PUBLIC, anon, authenticated, service_role;

-- Keep possessions-v2 scoring and add the regulation tie score only for new overtime results.
CREATE OR REPLACE FUNCTION public.simulate_possession_game(p_home JSONB, p_away JSONB, p_seed TEXT)
RETURNS JSONB LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  roster JSONB := p_home || p_away;
  home_count INTEGER := jsonb_array_length(p_home);
  player_count INTEGER := jsonb_array_length(roster);
  attrs JSONB[];
  -- seconds, FGM, FGA, 3PM, 3PA, FTM, FTA, OREB, DREB, AST, STL, BLK, TOV, PF, PTS.
  stats INTEGER[][] := array_fill(0, ARRAY[player_count, 15]);
  quality NUMERIC[] := array_fill(0::NUMERIC, ARRAY[player_count]);
  depth_rank INTEGER[];
  rotation_weight DOUBLE PRECISION[] := array_fill(0::DOUBLE PRECISION, ARRAY[player_count]);
  home_lineup INTEGER[];
  away_lineup INTEGER[];
  offense INTEGER[];
  defense INTEGER[];
  period INTEGER := 1;
  pairs INTEGER;
  duration INTEGER;
  tick INTEGER;
  side INTEGER;
  i INTEGER;
  shooter INTEGER;
  defender INTEGER;
  passer INTEGER;
  rebounder INTEGER;
  attempt INTEGER;
  shot_value INTEGER;
  free_throws INTEGER;
  ft INTEGER;
  home_score INTEGER := 0;
  away_score INTEGER := 0;
  regulation_tie_score INTEGER;
  weight DOUBLE PRECISION;
  target DOUBLE PRECISION;
  probability DOUBLE PRECISION;
  total_weight DOUBLE PRECISION;
  shot_attribute TEXT;
  draw_seed TEXT;
  made BOOLEAN;
  foul BOOLEAN;
  blocked BOOLEAN;
  missed BOOLEAN;
  rows JSONB := '[]';
BEGIN
  IF home_count NOT BETWEEN 5 AND 15 OR jsonb_array_length(p_away) NOT BETWEEN 5 AND 15
     OR (SELECT count(DISTINCT r->>'playerId') FROM jsonb_array_elements(roster) r) <> player_count
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(roster) r
       WHERE NOT coalesce(public.is_valid_player_attributes(r->'attributes'), false)
         OR nullif(r->>'playerName', '') IS NULL) THEN
    RAISE EXCEPTION 'Invalid possession simulation roster';
  END IF;
  SELECT array_agg(r->'attributes' ORDER BY n) INTO attrs
    FROM jsonb_array_elements(roster) WITH ORDINALITY AS r(r, n);
  FOR i IN 1..player_count LOOP
    quality[i] := (SELECT avg(value::NUMERIC) FROM jsonb_each_text(attrs[i]));
  END LOOP;
  SELECT array_agg(depth::INTEGER ORDER BY idx) INTO depth_rank FROM (
    SELECT idx, row_number() OVER (PARTITION BY (idx <= home_count) ORDER BY quality[idx] DESC, idx) AS depth
    FROM generate_series(1, player_count) idx
  ) ranked;
  FOR i IN 1..player_count LOOP
    rotation_weight[i] := CASE WHEN depth_rank[i] <= 5 THEN 2 ELSE 1 END
      * (0.75 + (attrs[i]->>'stamina')::NUMERIC / 198) * (0.5 + quality[i] / 198);
  END LOOP;

  LOOP
    pairs := CASE WHEN period <= 4 THEN 25 ELSE 11 END;
    duration := CASE WHEN period <= 4 THEN 720 ELSE 300 END;
    FOR tick IN 1..pairs LOOP
      -- Weighted playing time gives the first unit roughly twice the bench minutes.
      -- shortcut: foul-outs apply at shift boundaries; use event-clock substitutions for play-by-play.
      IF tick = 1 OR (tick - 1) % 3 = 0 THEN
        SELECT array_agg(idx) INTO home_lineup FROM (
          SELECT idx FROM generate_series(1, home_count) idx
          ORDER BY (stats[idx][14] >= 6), (depth_rank[idx] > 10),
            stats[idx][1] / rotation_weight[idx], depth_rank[idx] LIMIT 5
        ) selected;
        SELECT array_agg(idx) INTO away_lineup FROM (
          SELECT idx FROM generate_series(home_count + 1, player_count) idx
          ORDER BY (stats[idx][14] >= 6), (depth_rank[idx] > 10),
            stats[idx][1] / rotation_weight[idx], depth_rank[idx] LIMIT 5
        ) selected;
      END IF;
      FOREACH i IN ARRAY home_lineup || away_lineup LOOP
        stats[i][1] := stats[i][1] + (tick * duration / pairs - (tick - 1) * duration / pairs);
      END LOOP;

      FOR side IN 0..1 LOOP
        offense := CASE WHEN side = 0 THEN home_lineup ELSE away_lineup END;
        defense := CASE WHEN side = 0 THEN away_lineup ELSE home_lineup END;
        attempt := 0;
        LOOP
          attempt := attempt + 1;
          IF attempt > 100 THEN RAISE EXCEPTION 'Possession did not terminate'; END IF;
          draw_seed := p_seed || ':' || period || ':' || tick || ':' || side || ':' || attempt;
          total_weight := 0;
          FOREACH i IN ARRAY offense LOOP
            total_weight := total_weight + 30 + (attrs[i]->>'closeShot')::INTEGER
              + (attrs[i]->>'threePointShot')::INTEGER + (attrs[i]->>'drawFoul')::INTEGER;
          END LOOP;
          target := public.possession_random(draw_seed, 1) * total_weight;
          shooter := offense[1];
          FOREACH i IN ARRAY offense LOOP
            target := target - (30 + (attrs[i]->>'closeShot')::INTEGER
              + (attrs[i]->>'threePointShot')::INTEGER + (attrs[i]->>'drawFoul')::INTEGER);
            IF target < 0 THEN shooter := i; EXIT; END IF;
          END LOOP;
          defender := defense[1 + floor(public.possession_random(draw_seed, 2) * 5)::INTEGER];
          probability := 0.14 + ((attrs[defender]->>'steal')::INTEGER
            - ((attrs[shooter]->>'ballHandle')::INTEGER + (attrs[shooter]->>'passAccuracy')::INTEGER) / 2.0) * 0.001;
          IF public.possession_random(draw_seed, 3) < probability THEN
            stats[shooter][13] := stats[shooter][13] + 1;
            IF public.possession_random(draw_seed, 4) < 0.45 + (attrs[defender]->>'steal')::INTEGER * 0.003 THEN
              stats[defender][11] := stats[defender][11] + 1;
            END IF;
            EXIT;
          END IF;
          -- Low-rated outside shooters should not take a forced baseline share of threes.
          shot_value := CASE WHEN public.possession_random(draw_seed, 5)
            < least(0.65, greatest(0, ((attrs[shooter]->>'threePointShot')::INTEGER - 35) * 0.01)) THEN 3 ELSE 2 END;
          shot_attribute := CASE WHEN shot_value = 3 THEN 'threePointShot'
            WHEN public.possession_random(draw_seed, 6) < 0.7 THEN 'closeShot' ELSE 'midRangeShot' END;
          foul := public.possession_random(draw_seed, 7) < 0.04 + (attrs[shooter]->>'drawFoul')::INTEGER * 0.001;
          blocked := NOT foul AND public.possession_random(draw_seed, 8)
            < 0.005 + (attrs[defender]->>'block')::INTEGER * CASE WHEN shot_value = 3 THEN 0.0003 ELSE 0.0007 END;
          probability := CASE WHEN shot_value = 3 THEN
              0.12 + (attrs[shooter]->>'threePointShot')::INTEGER * 0.0042
                - (attrs[defender]->>'perimeterDefense')::INTEGER * 0.001
            ELSE CASE shot_attribute WHEN 'closeShot' THEN 0.35 ELSE 0.24 END
              + (attrs[shooter]->>shot_attribute)::INTEGER * 0.004
              - (attrs[defender]->>'interiorDefense')::INTEGER * 0.0015 END
            + CASE WHEN side = 0 THEN 0.012 ELSE 0 END;
          made := NOT blocked AND public.possession_random(draw_seed, 9) < probability;
          IF NOT foul OR made THEN
            stats[shooter][3] := stats[shooter][3] + 1;
            IF shot_value = 3 THEN stats[shooter][5] := stats[shooter][5] + 1; END IF;
          END IF;
          IF blocked THEN stats[defender][12] := stats[defender][12] + 1; END IF;
          IF made THEN
            stats[shooter][2] := stats[shooter][2] + 1;
            IF shot_value = 3 THEN stats[shooter][4] := stats[shooter][4] + 1; END IF;
            stats[shooter][15] := stats[shooter][15] + shot_value;
            SELECT idx INTO passer FROM unnest(offense) idx WHERE idx <> shooter
              ORDER BY public.possession_random(draw_seed || ':' || idx, 10)
                / (20 + (attrs[idx]->>'passAccuracy')::INTEGER) LIMIT 1;
            IF public.possession_random(draw_seed, 11) < 0.3 + (attrs[passer]->>'passAccuracy')::INTEGER * 0.005 THEN
              stats[passer][10] := stats[passer][10] + 1;
            END IF;
          END IF;
          missed := NOT made;
          IF foul THEN
            stats[defender][14] := stats[defender][14] + 1;
            free_throws := CASE WHEN made THEN 1 ELSE shot_value END;
            FOR ft IN 1..free_throws LOOP
              stats[shooter][7] := stats[shooter][7] + 1;
              missed := public.possession_random(draw_seed, 11 + ft)
                >= 0.4 + (attrs[shooter]->>'freeThrow')::INTEGER * 0.0055;
              IF NOT missed THEN
                stats[shooter][6] := stats[shooter][6] + 1;
                stats[shooter][15] := stats[shooter][15] + 1;
              END IF;
            END LOOP;
          END IF;
          IF NOT missed THEN EXIT; END IF;
          total_weight := 0;
          FOREACH i IN ARRAY offense || defense LOOP
            total_weight := total_weight + CASE WHEN i = ANY(offense)
              THEN 10 + (attrs[i]->>'offensiveRebound')::INTEGER
              ELSE 60 + (attrs[i]->>'defensiveRebound')::INTEGER * 2.5 END;
          END LOOP;
          target := public.possession_random(draw_seed, 15) * total_weight;
          rebounder := defense[1];
          FOREACH i IN ARRAY offense || defense LOOP
            weight := CASE WHEN i = ANY(offense)
              THEN 10 + (attrs[i]->>'offensiveRebound')::INTEGER
              ELSE 60 + (attrs[i]->>'defensiveRebound')::INTEGER * 2.5 END;
            target := target - weight;
            IF target < 0 THEN rebounder := i; EXIT; END IF;
          END LOOP;
          IF rebounder = ANY(defense) THEN
            stats[rebounder][9] := stats[rebounder][9] + 1;
            EXIT;
          END IF;
          stats[rebounder][8] := stats[rebounder][8] + 1;
        END LOOP;
      END LOOP;
    END LOOP;
    IF period >= 4 THEN
      home_score := 0; away_score := 0;
      FOR i IN 1..player_count LOOP
        IF i <= home_count THEN home_score := home_score + stats[i][15];
        ELSE away_score := away_score + stats[i][15]; END IF;
      END LOOP;
      IF home_score <> away_score THEN EXIT; END IF;
      IF period = 4 THEN regulation_tie_score := home_score; END IF;
      IF period >= 24 THEN RAISE EXCEPTION 'Overtime limit exceeded'; END IF;
    END IF;
    period := period + 1;
  END LOOP;
  FOR i IN 1..player_count LOOP
    rows := rows || jsonb_build_array(jsonb_build_object(
      'playerId', roster->(i-1)->>'playerId', 'playerName', roster->(i-1)->>'playerName',
      'side', CASE WHEN i <= home_count THEN 'home' ELSE 'away' END,
      'seconds', stats[i][1], 'fieldGoalsMade', stats[i][2], 'fieldGoalsAttempted', stats[i][3],
      'threePointersMade', stats[i][4], 'threePointersAttempted', stats[i][5],
      'freeThrowsMade', stats[i][6], 'freeThrowsAttempted', stats[i][7],
      'offensiveRebounds', stats[i][8], 'defensiveRebounds', stats[i][9],
      'assists', stats[i][10], 'steals', stats[i][11], 'blocks', stats[i][12],
      'turnovers', stats[i][13], 'personalFouls', stats[i][14], 'points', stats[i][15]));
  END LOOP;
  RETURN jsonb_build_object('engineVersion', 'possessions-v2', 'overtimes', period - 4,
    'homeScore', home_score, 'awayScore', away_score, 'players', rows)
    || CASE WHEN regulation_tie_score IS NULL THEN '{}'::JSONB
            ELSE jsonb_build_object('regulationTieScore', regulation_tie_score) END;
END;
$$;

COMMIT;

CREATE TEMP TABLE cup_engine_samples AS
WITH attributes AS (
  SELECT jsonb_object_agg(key,70) AS attrs FROM unnest(ARRAY[
    'closeShot','midRangeShot','threePointShot','freeThrow','drawFoul','ballHandle','passAccuracy',
    'interiorDefense','perimeterDefense','steal','block','offensiveRebound','defensiveRebound','stamina']) key
), roster AS (
  SELECT n,jsonb_build_object('playerId',gen_random_uuid(),'playerName','Player ' || n,
    'attributes',attrs) AS player
    FROM generate_series(1,24) n CROSS JOIN attributes
), sides AS (
  SELECT jsonb_agg(player ORDER BY n) FILTER (WHERE n<=12) AS home,
    jsonb_agg(player ORDER BY n) FILTER (WHERE n>12) AS away FROM roster
)
SELECT seed::TEXT, home, away, public.simulate_possession_game(home,away,seed::TEXT) AS baseline
FROM sides CROSS JOIN generate_series(1,100) seed;

-- AFTER_NBA_CUP_MIGRATION
DO $$ BEGIN
  ASSERT EXISTS (SELECT FROM cup_engine_samples WHERE (baseline->>'overtimes')::INTEGER>0),
    'The baseline sample must exercise overtime';
  ASSERT NOT EXISTS (
    SELECT FROM cup_engine_samples s
    CROSS JOIN LATERAL public.simulate_possession_game(s.home,s.away,s.seed) updated
    WHERE updated-'regulationTieScore' <> s.baseline
      OR ((updated->>'overtimes')::INTEGER>0) <> (updated ? 'regulationTieScore')
      OR (updated ? 'regulationTieScore' AND (updated->>'regulationTieScore')::INTEGER
          NOT BETWEEN 0 AND least((updated->>'homeScore')::INTEGER,(updated->>'awayScore')::INTEGER))
      OR NOT public.is_valid_game_box_score(updated)), 'Overtime metadata is additive; scores and player totals match baseline';
END $$;

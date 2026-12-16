BEGIN;

-- Opt-in request validation. Existing clients retain the transactional RPC and its errors.
-- Hard-cap enforcement requires a reliable source and is not part of this migration.
CREATE FUNCTION public.execute_trade_authoritative(
  p_game_id UUID, p_team_a_id UUID, p_team_b_id UUID, p_assets JSONB
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  g public.games%ROWTYPE;
  a JSONB;
  asset_id UUID;
  sender UUID;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION USING ERRCODE = 'P2002', MESSAGE = 'UNAUTHORIZED';
  END IF;
  -- Same first lock as release/signing/day-advance: no check-then-act window.
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND OR g.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'P2003', MESSAGE = 'GAME_NOT_FOUND';
  END IF;
  IF g.status IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION USING ERRCODE = 'P2004', MESSAGE = 'GAME_NOT_ACTIVE';
  END IF;
  IF p_team_a_id IS NULL OR p_team_b_id IS NULL OR p_team_a_id = p_team_b_id
    OR g.selected_team_id IS NULL OR g.selected_team_id NOT IN (p_team_a_id, p_team_b_id)
    OR EXISTS (
      SELECT 1 FROM unnest(ARRAY[p_team_a_id, p_team_b_id]) t(id)
      WHERE NOT EXISTS (SELECT 1 FROM public.teams WHERE id = t.id)
        OR NOT (t.id = g.selected_team_id
          OR EXISTS (SELECT 1 FROM public.game_player_states WHERE game_id = g.id AND team_id = t.id)
          OR EXISTS (SELECT 1 FROM public.league_standings WHERE game_id = g.id AND team_id = t.id)
          OR EXISTS (SELECT 1 FROM public.game_pick_inventory WHERE game_id = g.id AND owner_team_id = t.id))
    ) THEN
    RAISE EXCEPTION USING ERRCODE = 'P2005', MESSAGE = 'INVALID_TEAMS';
  END IF;
  IF p_assets IS NULL OR jsonb_typeof(p_assets) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
  END IF;
  IF jsonb_array_length(p_assets) NOT BETWEEN 2 AND 100 THEN
    RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
  END IF;
  FOR a IN SELECT value FROM jsonb_array_elements(p_assets) LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
    END IF;
    IF NOT (a ?& ARRAY['asset_type','asset_id','from_team_id'])
      OR (a - ARRAY['asset_type','asset_id','from_team_id']) <> '{}'::JSONB
      OR jsonb_typeof(a->'asset_type') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'asset_id') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'from_team_id') IS DISTINCT FROM 'string'
      OR (a->>'asset_type') NOT IN ('player','pick') THEN
      RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
    END IF;
    BEGIN
      asset_id := (a->>'asset_id')::UUID;
      sender := (a->>'from_team_id')::UUID;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
    END;
    IF sender NOT IN (p_team_a_id, p_team_b_id) THEN
      RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_assets) entry
      GROUP BY entry->>'asset_type', (entry->>'asset_id')::UUID HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Duplicate trade asset';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_assets) entry WHERE (entry->>'from_team_id')::UUID = p_team_a_id)
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_assets) entry WHERE (entry->>'from_team_id')::UUID = p_team_b_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P2001', MESSAGE = 'INVALID_REQUEST';
  END IF;

  RETURN public.execute_trade_transactional(g.id, p_team_a_id, p_team_b_id, p_assets);
END;
$$;
REVOKE ALL ON FUNCTION public.execute_trade_authoritative(UUID, UUID, UUID, JSONB) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.execute_trade_authoritative(UUID, UUID, UUID, JSONB) TO authenticated;

COMMIT;

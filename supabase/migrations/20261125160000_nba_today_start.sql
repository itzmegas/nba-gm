BEGIN;

-- An empty catalog disables the pilot. Only the database operator can admit the pinned payload.
CREATE TABLE nba_today_internal.admitted_starts (
  cutoff_at TIMESTAMPTZ PRIMARY KEY CHECK (cutoff_at = '2026-11-01T04:00:00Z'),
  payload TEXT NOT NULL CHECK (
    encode(sha256(convert_to(payload, 'UTF8')), 'hex') =
    '35eddf8cd96d1c8ef9de0e6540c7af88521caa66950d5ebadd5bf7bd6fe3b23f'
  )
);
ALTER TABLE nba_today_internal.admitted_starts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON nba_today_internal.admitted_starts FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION nba_today_internal.current_cutoff()
RETURNS TIMESTAMPTZ LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT date_trunc('month', now(), 'America/New_York')
$$;
REVOKE ALL ON FUNCTION nba_today_internal.current_cutoff()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.get_nba_today_start()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp SET timezone = 'UTC' AS $$
DECLARE cutoff TIMESTAMPTZ := nba_today_internal.current_cutoff();
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('cutoff',cutoff,'available',EXISTS (
    SELECT FROM nba_today_internal.admitted_starts WHERE cutoff_at=cutoff
  ));
END;
$$;

CREATE FUNCTION public.start_nba_today_game(p_name TEXT, p_selected_team_id UUID, p_cutoff TIMESTAMPTZ)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE owner_id UUID := auth.uid();
  cutoff TIMESTAMPTZ := nba_today_internal.current_cutoff();
  snapshot TEXT;
  career UUID;
BEGIN
  IF owner_id IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80 OR p_selected_team_id IS NULL THEN
    RAISE EXCEPTION 'Invalid Today game settings' USING ERRCODE='22023';
  END IF;

  SELECT payload INTO snapshot FROM nba_today_internal.admitted_starts
    WHERE cutoff_at=cutoff AND cutoff_at=p_cutoff FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No admitted NBA Today snapshot for the requested cutoff' USING ERRCODE='PT409';
  END IF;

  career := public.create_nba_today_game(owner_id,btrim(p_name),p_selected_team_id,snapshot);
  UPDATE public.game_today_snapshots SET sealed=false
    WHERE game_id=career AND sealed AND cutoff_at=cutoff;
  IF NOT FOUND THEN RAISE EXCEPTION 'New NBA Today game was not sealed for this cutoff'; END IF;

  UPDATE public.games SET status='active' WHERE id=career AND user_id=owner_id AND status='initializing';
  IF NOT FOUND THEN RAISE EXCEPTION 'New NBA Today game could not be activated'; END IF;
  RETURN career;
END;
$$;

REVOKE ALL ON FUNCTION public.get_nba_today_start(), public.start_nba_today_game(TEXT,UUID,TIMESTAMPTZ)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_nba_today_start(), public.start_nba_today_game(TEXT,UUID,TIMESTAMPTZ)
  TO authenticated;

-- Report only the owned, openable game's marker; the dated financial evidence stays private.
CREATE FUNCTION public.is_nba_today_game(p_game_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT EXISTS (
    SELECT FROM public.game_today_snapshots s JOIN public.games g ON g.id=s.game_id
    WHERE g.id=p_game_id AND g.user_id=auth.uid() AND auth.role()='authenticated'
      AND g.deleted_at IS NULL AND NOT s.sealed
  )
$$;
REVOKE ALL ON FUNCTION public.is_nba_today_game(UUID) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_nba_today_game(UUID) TO authenticated;

-- Legacy scheduling and contract APIs must not reinterpret a dated pilot as a live start.
CREATE FUNCTION nba_today_internal.reject_legacy_data()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF EXISTS (SELECT FROM public.game_today_snapshots WHERE game_id=NEW.game_id) THEN
    RAISE EXCEPTION 'Legacy schedule or financial data is not allowed for NBA Today' USING ERRCODE='55000';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION nba_today_internal.reject_legacy_data()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER reject_today_synthetic_schedule BEFORE INSERT ON public.scheduled_games
  FOR EACH ROW WHEN (NEW.competition_phase='regular_season' AND
    NEW.nba_source_game_id IS NULL AND NEW.nba_cup_slot IS NULL)
  EXECUTE FUNCTION nba_today_internal.reject_legacy_data();

-- Without a canonical materialization, the existing release and free-agency authorities fail closed.
CREATE TRIGGER block_today_live_finances BEFORE INSERT OR UPDATE ON public.game_contract_materializations
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.reject_legacy_data();
CREATE TRIGGER block_today_legacy_contracts BEFORE INSERT OR UPDATE ON public.contracts
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.reject_legacy_data();

COMMIT;

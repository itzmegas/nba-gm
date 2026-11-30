BEGIN;

-- Dated finance evidence is not a complete live ledger. Keep its classifications,
-- provisional figures and unknowns without populating the live contract materializer.
CREATE TABLE public.game_today_snapshots (
  game_id UUID PRIMARY KEY REFERENCES public.games(id) ON DELETE CASCADE,
  snapshot_version TEXT NOT NULL,
  cutoff_at TIMESTAMPTZ NOT NULL,
  manifest_sha256 TEXT NOT NULL CHECK (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  finance JSONB NOT NULL,
  result_evidence JSONB NOT NULL,
  sealed BOOLEAN NOT NULL DEFAULT false
);
CREATE TABLE public.game_today_contracts (
  game_id UUID NOT NULL REFERENCES public.game_today_snapshots(game_id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE RESTRICT,
  facts JSONB NOT NULL,
  PRIMARY KEY (game_id, player_id)
);
ALTER TABLE public.game_today_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.game_today_contracts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.game_today_snapshots, public.game_today_contracts
  FROM PUBLIC, anon, authenticated, service_role;

CREATE SCHEMA nba_today_internal;
REVOKE ALL ON SCHEMA nba_today_internal FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION nba_today_internal.is_sealed(p_game_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
  SELECT EXISTS (SELECT FROM public.game_today_snapshots WHERE game_id=p_game_id AND sealed)
$$;
REVOKE ALL ON FUNCTION nba_today_internal.is_sealed(UUID)
  FROM PUBLIC, anon, authenticated, service_role;
-- The stored policy can call the helper by OID; API roles cannot access the schema directly.
GRANT EXECUTE ON FUNCTION nba_today_internal.is_sealed(UUID) TO authenticated;
CREATE POLICY hide_sealed_nba_today_pilot ON public.games AS RESTRICTIVE FOR ALL TO authenticated
  USING (NOT nba_today_internal.is_sealed(id))
  WITH CHECK (NOT nba_today_internal.is_sealed(id));

-- RLS hides dormant pilots, but legacy SECURITY DEFINER functions bypass RLS.
-- Guard the authority-bearing rows rather than editing existing gameplay RPCs.
CREATE FUNCTION nba_today_internal.guard_sealed_game()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE previous_game UUID; next_game UUID;
BEGIN
  IF TG_RELID='public.games'::REGCLASS THEN
    previous_game := OLD.id;
    IF TG_OP='UPDATE' THEN next_game := NEW.id; END IF;
  ELSE
    IF TG_OP<>'INSERT' THEN previous_game := OLD.game_id; END IF;
    IF TG_OP<>'DELETE' THEN next_game := NEW.game_id; END IF;
  END IF;
  IF nba_today_internal.is_sealed(previous_game) OR
    (next_game IS DISTINCT FROM previous_game AND nba_today_internal.is_sealed(next_game)) THEN
    RAISE EXCEPTION 'NBA Today pilot is sealed pending activation' USING ERRCODE='55000';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION nba_today_internal.guard_sealed_game()
  FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER guard_sealed_today_game BEFORE UPDATE OR DELETE ON public.games
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.guard_sealed_game();
CREATE TRIGGER guard_sealed_today_roster BEFORE INSERT OR UPDATE OR DELETE ON public.game_player_states
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.guard_sealed_game();
CREATE TRIGGER guard_sealed_today_schedule BEFORE INSERT OR UPDATE OR DELETE ON public.scheduled_games
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.guard_sealed_game();
CREATE TRIGGER guard_sealed_today_standings BEFORE INSERT OR UPDATE OR DELETE ON public.league_standings
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.guard_sealed_game();
CREATE TRIGGER guard_sealed_today_picks BEFORE INSERT OR UPDATE OR DELETE ON public.game_pick_inventory
  FOR EACH ROW EXECUTE FUNCTION nba_today_internal.guard_sealed_game();

-- Owner-only until activation is designed. The game and all children are created
-- by one statement; any error (including a late standings write) rolls it all back.
CREATE FUNCTION public.create_nba_today_game(
  p_user_id UUID, p_name TEXT, p_selected_team_id UUID, p_snapshot TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  snapshot JSONB;
  cutoff TIMESTAMPTZ;
  career UUID;
  written INTEGER;
BEGIN
  -- SHA-256 of JSON.stringify(prepareTodayGameInitialization(...)), independent of local UUIDs.
  IF encode(sha256(convert_to(p_snapshot, 'UTF8')), 'hex') IS DISTINCT FROM
    '35eddf8cd96d1c8ef9de0e6540c7af88521caa66950d5ebadd5bf7bd6fe3b23f' THEN
    RAISE EXCEPTION 'NBA Today initialization payload does not match the pinned pilot';
  END IF;
  snapshot := p_snapshot::JSONB;
  cutoff := (snapshot->>'cutoffAt')::TIMESTAMPTZ;

  IF NOT EXISTS (
    SELECT FROM public.teams t JOIN jsonb_array_elements(snapshot->'finance'->'teams') e
      ON t.nba_id=(e->>'nbaTeamId')::INTEGER AND t.abbreviation=e->>'team'
    WHERE t.id=p_selected_team_id
  ) THEN
    RAISE EXCEPTION 'NBA Today selected team is not in the admitted snapshot';
  END IF;

  INSERT INTO public.games(user_id,name,selected_team_id,season_year,season_era_id,simulation_date,status)
  VALUES (p_user_id,p_name,p_selected_team_id,2026,'modern',(cutoff AT TIME ZONE 'America/New_York')::DATE,'initializing')
  RETURNING id INTO career;

  INSERT INTO public.game_today_snapshots(game_id,snapshot_version,cutoff_at,manifest_sha256,finance,result_evidence)
  SELECT career,snapshot->>'version',cutoff,snapshot->>'manifestSha256',snapshot->'finance',
    jsonb_agg(e ORDER BY e->>'sourceGameId')
  FROM jsonb_array_elements(snapshot->'inventory') e WHERE e->>'status'='completed';

  INSERT INTO public.game_today_contracts(game_id,player_id,team_id,facts)
  SELECT career,p.id,t.id,e
  FROM jsonb_array_elements(snapshot->'activeContracts') e
  JOIN public.players p ON p.nba_id=(e->>'nbaPersonId')::INTEGER
  JOIN public.teams t ON t.nba_id=(e->>'nbaTeamId')::INTEGER AND t.abbreviation=e->>'team';
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>523 THEN RAISE EXCEPTION 'NBA Today roster identity binding is incomplete'; END IF;

  INSERT INTO public.game_player_states(game_id,player_id,team_id)
  SELECT game_id,player_id,team_id FROM public.game_today_contracts WHERE game_id=career;

  PERFORM public.load_nba_cup_2026_base(career,snapshot->'inventory');
  UPDATE public.scheduled_games f
  SET status='completed', home_score=e."homeScore", away_score=e."awayScore",
    winner_team_id=CASE WHEN e."homeScore">e."awayScore" THEN f.home_team_id ELSE f.away_team_id END
  FROM jsonb_to_recordset(snapshot->'inventory') e(
    "sourceGameId" TEXT, status TEXT, "homeScore" SMALLINT, "awayScore" SMALLINT,
    "completedAt" TIMESTAMPTZ, "finalObservedAt" TIMESTAMPTZ)
  WHERE f.game_id=career AND f.nba_source_game_id=e."sourceGameId" AND e.status='completed'
    AND coalesce(e."completedAt",e."finalObservedAt")<cutoff;
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>88 THEN RAISE EXCEPTION 'NBA Today cutoff results are incomplete'; END IF;

  INSERT INTO public.league_standings(game_id,team_id,wins,losses)
  SELECT career,t.id,e.wins,e.losses
  FROM jsonb_to_recordset(snapshot->'standings') e("nbaTeamId" INTEGER,wins INTEGER,losses INTEGER)
  JOIN public.teams t ON t.nba_id=e."nbaTeamId";
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>30 THEN RAISE EXCEPTION 'NBA Today standings are incomplete'; END IF;
  UPDATE public.game_today_snapshots SET sealed=true WHERE game_id=career;
  RETURN career;
END;
$$;
REVOKE ALL ON FUNCTION public.create_nba_today_game(UUID,TEXT,UUID,TEXT)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;

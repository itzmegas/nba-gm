BEGIN;

CREATE FUNCTION nba_today_internal.pinned_start_sha256(cutoff TIMESTAMPTZ)
RETURNS TEXT LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT CASE cutoff
    WHEN '2026-11-01T04:00:00Z'::TIMESTAMPTZ THEN
      '35eddf8cd96d1c8ef9de0e6540c7af88521caa66950d5ebadd5bf7bd6fe3b23f'
    WHEN '2026-12-01T05:00:00Z'::TIMESTAMPTZ THEN
      '5c5038517f3f4acb0354bbc8138fad26b166f874b7508107b1126b842afde6d5'
  END
$$;
REVOKE ALL ON FUNCTION nba_today_internal.pinned_start_sha256(TIMESTAMPTZ)
  FROM PUBLIC, anon, authenticated, service_role;

-- Revalidate the existing November row, if present. Do not admit December on migration.
ALTER TABLE nba_today_internal.admitted_starts
  DROP CONSTRAINT admitted_starts_cutoff_at_check,
  DROP CONSTRAINT admitted_starts_payload_check,
  ADD CONSTRAINT admitted_starts_pinned_payload CHECK (
    encode(sha256(convert_to(payload, 'UTF8')), 'hex')
      IS NOT DISTINCT FROM nba_today_internal.pinned_start_sha256(cutoff_at));

-- Published quarterfinals carry both source identity and bracket slot. Later
-- Cup games keep the existing simulated identity; slots 1–4 prevent regeneration.
ALTER TABLE public.scheduled_games
  DROP CONSTRAINT nba_base_identity,
  DROP CONSTRAINT nba_cup_simulated_identity,
  ADD CONSTRAINT nba_base_identity CHECK (nba_source_game_id IS NULL OR (
    season_year=2026 AND competition_phase='regular_season'
    AND nba_source_game_id ~ '^00226[0-9]{5}$'
    AND nba_source_game_id BETWEEN '0022600001' AND '0022601226'
    AND (nba_source_game_id<='0022601200' OR nba_cup_group IS NULL)
    AND nba_cup_slot IS NOT DISTINCT FROM CASE nba_source_game_id
      WHEN '0022601201' THEN 1 WHEN '0022601202' THEN 2
      WHEN '0022601203' THEN 3 WHEN '0022601204' THEN 4 END)),
  ADD CONSTRAINT nba_cup_simulated_identity CHECK (
    (nba_cup_slot IS NULL AND simulated_tip_at IS NULL) OR
    (nba_cup_slot IS NOT NULL AND nba_source_game_id IS NOT NULL AND simulated_tip_at IS NULL
      AND nba_source_game_id BETWEEN '0022601201' AND '0022601204') OR
    (nba_cup_slot IS NOT NULL AND simulated_tip_at IS NOT NULL
      AND nba_source_game_id IS NULL AND nba_cup_group IS NULL AND season_year=2026
      AND (simulated_tip_at AT TIME ZONE 'America/New_York')::DATE=game_date
      AND ((nba_cup_slot BETWEEN 1 AND 30 AND competition_phase='regular_season')
        OR (nba_cup_slot=31 AND competition_phase='cup_final' AND game_date='2026-12-11'
          AND simulated_tip_at='2026-12-12T01:00:00Z'::TIMESTAMPTZ))));

CREATE FUNCTION nba_today_internal.create_december_game(
  p_user_id UUID, p_name TEXT, p_selected_team_id UUID, p_snapshot TEXT
) RETURNS UUID LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  cutoff CONSTANT TIMESTAMPTZ := '2026-12-01T05:00:00Z';
  snapshot JSONB;
  career UUID;
  written INTEGER;
BEGIN
  IF encode(sha256(convert_to(p_snapshot, 'UTF8')), 'hex') IS DISTINCT FROM
    nba_today_internal.pinned_start_sha256(cutoff) THEN
    RAISE EXCEPTION 'NBA Today initialization payload does not match the pinned December snapshot';
  END IF;
  snapshot := p_snapshot::JSONB;
  IF (snapshot->>'cutoffAt')::TIMESTAMPTZ IS DISTINCT FROM cutoff THEN
    RAISE EXCEPTION 'NBA Today December snapshot cutoff does not match';
  END IF;
  IF (SELECT count(*) FROM jsonb_to_recordset(snapshot->'teams') e(
    "nbaTeamId" INTEGER, abbreviation TEXT, conference TEXT)
    JOIN public.teams t ON (t.nba_id,t.abbreviation,t.conference)=(e."nbaTeamId",e.abbreviation,e.conference)
  )<>30 THEN
    RAISE EXCEPTION 'NBA Today December team identity binding is incomplete';
  END IF;
  IF NOT EXISTS (
    SELECT FROM jsonb_to_recordset(snapshot->'teams') e("nbaTeamId" INTEGER)
    JOIN public.teams t ON t.nba_id=e."nbaTeamId" WHERE t.id=p_selected_team_id
  ) THEN
    RAISE EXCEPTION 'NBA Today selected team is not in the admitted snapshot';
  END IF;

  INSERT INTO public.games(user_id,name,selected_team_id,season_year,season_era_id,simulation_date,status)
  VALUES (p_user_id,p_name,p_selected_team_id,2026,'modern',(cutoff AT TIME ZONE 'America/New_York')::DATE,'initializing')
  RETURNING id INTO career;

  INSERT INTO public.game_today_snapshots(game_id,snapshot_version,cutoff_at,manifest_sha256,finance,result_evidence)
  SELECT career,snapshot->>'version',cutoff,snapshot->>'evidenceSha256',snapshot->'finance',
    jsonb_agg(e ORDER BY e->>'sourceGameId')
  FROM jsonb_array_elements(snapshot->'inventory') e WHERE e->>'status'='completed';

  INSERT INTO public.game_today_contracts(game_id,player_id,team_id,facts)
  SELECT career,p.id,t.id,r || (f - 'nbaPersonId')
  FROM jsonb_array_elements(snapshot->'roster') r
  JOIN jsonb_array_elements(snapshot->'finance'->'active') f ON f->>'nbaPersonId'=r->>'nbaPersonId'
  JOIN public.players p ON p.nba_id=(r->>'nbaPersonId')::INTEGER
  JOIN public.teams t ON t.nba_id=(r->>'nbaTeamId')::INTEGER;
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>527 THEN RAISE EXCEPTION 'NBA Today roster identity binding is incomplete'; END IF;

  INSERT INTO public.game_player_states(game_id,player_id,team_id)
  SELECT game_id,player_id,team_id FROM public.game_today_contracts WHERE game_id=career;

  PERFORM public.load_nba_cup_2026_base(career, (
    SELECT jsonb_agg(e || '{"competitionPhase":"regular_season"}'::JSONB)
    FROM jsonb_array_elements(snapshot->'inventory') e
    WHERE e->>'sourceGameId' BETWEEN '0022600001' AND '0022601200'
  ));
  INSERT INTO public.scheduled_games(game_id,season_year,game_date,home_team_id,away_team_id,
    nba_source_game_id,nba_cup_slot)
  SELECT career,2026,(e."scheduledAt" AT TIME ZONE 'America/New_York')::DATE,
    h.id,a.id,e."sourceGameId",
    CASE WHEN e."cupStage"='quarterfinal' THEN right(e."sourceGameId",4)::INTEGER-1200 END
  FROM jsonb_to_recordset(snapshot->'inventory') e(
    "sourceGameId" TEXT, "scheduledAt" TIMESTAMPTZ, "cupStage" TEXT,
    "homeNbaTeamId" INTEGER, "awayNbaTeamId" INTEGER)
  JOIN public.teams h ON h.nba_id=e."homeNbaTeamId"
  JOIN public.teams a ON a.nba_id=e."awayNbaTeamId"
  WHERE e."sourceGameId" BETWEEN '0022601201' AND '0022601226';
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>26 THEN RAISE EXCEPTION 'NBA Today December Cup assignments are incomplete'; END IF;

  UPDATE public.scheduled_games f
  SET status='completed',home_score=e."homeScore",away_score=e."awayScore",
    winner_team_id=CASE WHEN e."homeScore">e."awayScore" THEN f.home_team_id ELSE f.away_team_id END
  FROM jsonb_to_recordset(snapshot->'inventory') e(
    "sourceGameId" TEXT, status TEXT, "homeScore" SMALLINT, "awayScore" SMALLINT, "completedAt" TIMESTAMPTZ)
  WHERE f.game_id=career AND f.nba_source_game_id=e."sourceGameId" AND e.status='completed'
    AND e."completedAt"<=(snapshot->>'resultsThroughAt')::TIMESTAMPTZ;
  GET DIAGNOSTICS written = ROW_COUNT;
  IF written<>303 THEN RAISE EXCEPTION 'NBA Today December cutoff results are incomplete'; END IF;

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
REVOKE ALL ON FUNCTION nba_today_internal.create_december_game(UUID,TEXT,UUID,TEXT)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.start_nba_today_game(p_name TEXT, p_selected_team_id UUID, p_cutoff TIMESTAMPTZ)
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

  CASE cutoff
    WHEN '2026-11-01T04:00:00Z'::TIMESTAMPTZ THEN
      career := public.create_nba_today_game(owner_id,btrim(p_name),p_selected_team_id,snapshot);
    WHEN '2026-12-01T05:00:00Z'::TIMESTAMPTZ THEN
      career := nba_today_internal.create_december_game(owner_id,btrim(p_name),p_selected_team_id,snapshot);
    ELSE RAISE EXCEPTION 'No admitted NBA Today snapshot for the requested cutoff' USING ERRCODE='PT409';
  END CASE;
  UPDATE public.game_today_snapshots SET sealed=false
    WHERE game_id=career AND sealed AND cutoff_at=cutoff;
  IF NOT FOUND THEN RAISE EXCEPTION 'New NBA Today game was not sealed for this cutoff'; END IF;

  UPDATE public.games SET status='active' WHERE id=career AND user_id=owner_id AND status='initializing';
  IF NOT FOUND THEN RAISE EXCEPTION 'New NBA Today game could not be activated'; END IF;
  RETURN career;
END;
$$;

COMMIT;

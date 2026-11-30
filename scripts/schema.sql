-- NBA GM Simulator: "GM"
-- Initial SQL Schema

-- Extensions
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Canonical migration mirrors below are part of this schema.
-- Migration 037 adds service-only player rating versions and a coordinated 24h source cache.

-- 1. Teams Table
CREATE TABLE IF NOT EXISTS teams (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nba_id INTEGER UNIQUE NOT NULL, -- Official NBA ID from API
    name TEXT NOT NULL,
    city TEXT NOT NULL,
    abbreviation TEXT NOT NULL,
    conference TEXT,
    division TEXT,
    logo_url TEXT,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

-- 2. Players Table
CREATE TABLE IF NOT EXISTS players (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nba_id INTEGER UNIQUE, -- Official NBA ID when known
    espn_id INTEGER UNIQUE,
    team_id UUID REFERENCES teams(id) ON DELETE SET NULL,
    first_name TEXT NOT NULL,
    last_name TEXT NOT NULL,
    full_name TEXT NOT NULL,
    position TEXT,
    height TEXT,
    weight TEXT,
    jersey_number TEXT,
    age SMALLINT CHECK (age BETWEEN 0 AND 120),
    birth_date DATE,
    years_of_experience SMALLINT CHECK (years_of_experience IS NULL OR years_of_experience BETWEEN 0 AND 99),
    is_active BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

-- 3. Contracts Table (Simplification of NBA CBA)
CREATE TABLE IF NOT EXISTS contracts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    player_id UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
    team_id UUID REFERENCES teams(id) ON DELETE CASCADE NOT NULL,
    game_id UUID NOT NULL,
    start_year INTEGER NOT NULL, -- e.g., 2024
    end_year INTEGER NOT NULL,   -- e.g., 2028
    salary_y1 BIGINT DEFAULT 0,
    salary_y2 BIGINT DEFAULT 0,
    salary_y3 BIGINT DEFAULT 0,
    salary_y4 BIGINT DEFAULT 0,
    salary_y5 BIGINT DEFAULT 0,
    is_player_option BOOLEAN DEFAULT false,
    is_team_option BOOLEAN DEFAULT false,
    is_guaranteed BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

-- 4. Game status enum
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'game_status') THEN
    CREATE TYPE game_status AS ENUM ('initializing', 'active', 'archived', 'deleted');
  END IF;
END
$$;

-- 5. Games Table
CREATE TABLE IF NOT EXISTS games (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
    name TEXT NOT NULL CHECK (char_length(trim(name)) BETWEEN 1 AND 80),
    selected_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    season_year INTEGER NOT NULL,
    season_era_id TEXT NOT NULL DEFAULT 'modern'
      CHECK (season_era_id IN ('modern', 'lebron', 'jordan')),
    simulation_date DATE NOT NULL,
    status game_status NOT NULL DEFAULT 'initializing',
    deleted_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now(),
    CONSTRAINT games_deleted_status_check CHECK (
      (status = 'deleted' AND deleted_at IS NOT NULL)
      OR
      (status <> 'deleted' AND deleted_at IS NULL)
    )
);

-- Add game FK for existing environments
ALTER TABLE contracts
  ADD COLUMN IF NOT EXISTS game_id UUID;

ALTER TABLE contracts
  DROP CONSTRAINT IF EXISTS contracts_game_id_fkey;

ALTER TABLE contracts
  ADD CONSTRAINT contracts_game_id_fkey
  FOREIGN KEY (game_id) REFERENCES games(id) ON DELETE CASCADE;

-- 6. Game Player States Table
CREATE TABLE IF NOT EXISTS game_player_states (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id UUID REFERENCES games(id) ON DELETE CASCADE NOT NULL,
    player_id UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
    team_id UUID REFERENCES teams(id) ON DELETE SET NULL,
    morale SMALLINT NOT NULL DEFAULT 50 CHECK (morale BETWEEN 0 AND 100),
    fatigue SMALLINT NOT NULL DEFAULT 0 CHECK (fatigue BETWEEN 0 AND 100),
    is_active BOOLEAN NOT NULL DEFAULT true,
    is_injured BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now(),
    CONSTRAINT game_player_states_game_player_unique UNIQUE (game_id, player_id)
);

-- 7. Historical era snapshot templates (multi-era: 2010, 1995, etc.)
CREATE TABLE IF NOT EXISTS historical_roster_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    season_year INTEGER NOT NULL,
    player_id UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
    team_id UUID REFERENCES teams(id) ON DELETE CASCADE NOT NULL,
    position TEXT,
    jersey_number TEXT,
    roster_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now(),
    CONSTRAINT historical_roster_templates_season_player_unique UNIQUE (season_year, player_id)
);

CREATE TABLE IF NOT EXISTS historical_contract_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    season_year INTEGER NOT NULL,
    player_id UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
    team_id UUID REFERENCES teams(id) ON DELETE CASCADE NOT NULL,
    start_year INTEGER NOT NULL,
    end_year INTEGER NOT NULL,
    salary_y1 BIGINT DEFAULT 0,
    salary_y2 BIGINT DEFAULT 0,
    salary_y3 BIGINT DEFAULT 0,
    salary_y4 BIGINT DEFAULT 0,
    salary_y5 BIGINT DEFAULT 0,
    is_player_option BOOLEAN DEFAULT false,
    is_team_option BOOLEAN DEFAULT false,
    is_guaranteed BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now(),
    CONSTRAINT historical_contract_templates_year_check CHECK (end_year >= start_year),
    CONSTRAINT historical_contract_templates_season_player_unique UNIQUE (season_year, player_id)
);

-- Current roster refresh staging and atomic promotion.
CREATE TABLE IF NOT EXISTS roster_refresh_runs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    status TEXT NOT NULL DEFAULT 'pending'
      CHECK (status IN ('pending', 'success', 'failed')),
    expected_team_count INTEGER NOT NULL,
    completed_team_count INTEGER NOT NULL DEFAULT 0,
    error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS roster_refresh_staging (
    run_id UUID REFERENCES roster_refresh_runs(id) ON DELETE CASCADE NOT NULL,
    team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    provider TEXT NOT NULL CHECK (provider IN ('espn')),
    player_source_id INTEGER NOT NULL,
    payload JSONB NOT NULL,
    CONSTRAINT roster_refresh_staging_run_player_unique
      UNIQUE (run_id, provider, player_source_id)
);

-- Canonical schema mirror for migration 013. Keep byte-identical below.
BEGIN;

CREATE TABLE IF NOT EXISTS contract_source_snapshot_versions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source TEXT NOT NULL CHECK (char_length(trim(source)) > 0),
  team TEXT NOT NULL CHECK (team ~ '^[A-Z]{2,3}$'),
  season TEXT NOT NULL CHECK (season ~ '^\d{4}-\d{2}$'),
  source_url TEXT NOT NULL CHECK (source_url ~ '^https://'),
  observed_at TIMESTAMPTZ NOT NULL,
  fetched_at TIMESTAMPTZ NOT NULL,
  stored_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  content_hash TEXT NOT NULL CHECK (content_hash ~ '^[a-f0-9]{64}$'),
  payload JSONB NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  CONSTRAINT contract_source_snapshot_versions_content_unique
    UNIQUE (source, team, season, content_hash),
  CONSTRAINT contract_source_snapshot_versions_identity_id_unique
    UNIQUE (id, source, team, season)
);

CREATE TABLE IF NOT EXISTS current_contract_source_snapshots (
  source TEXT NOT NULL,
  team TEXT NOT NULL,
  season TEXT NOT NULL,
  version_id UUID NOT NULL,
  revalidated_at TIMESTAMPTZ NOT NULL,
  revalidation_revision BIGINT NOT NULL CHECK (revalidation_revision > 0),
  PRIMARY KEY (source, team, season),
  CONSTRAINT current_contract_source_snapshots_version_identity_fkey
    FOREIGN KEY (version_id, source, team, season)
    REFERENCES contract_source_snapshot_versions(id, source, team, season)
    ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_contract_source_snapshot_versions_identity_observed
  ON contract_source_snapshot_versions(source, team, season, observed_at DESC);

ALTER TABLE contract_source_snapshot_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE current_contract_source_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE contract_source_snapshot_versions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE current_contract_source_snapshots FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON TABLE contract_source_snapshot_versions TO service_role;
GRANT SELECT, INSERT, UPDATE ON TABLE current_contract_source_snapshots TO service_role;

CREATE SEQUENCE IF NOT EXISTS contract_snapshot_revalidation_revision_seq;
REVOKE ALL ON SEQUENCE contract_snapshot_revalidation_revision_seq FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION reserve_contract_snapshot_revalidation(
  p_source TEXT,
  p_team TEXT,
  p_season TEXT
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF char_length(trim(p_source)) = 0 OR p_team !~ '^[A-Z]{2,3}$' OR p_season !~ '^\d{4}-\d{2}$' THEN
    RAISE EXCEPTION 'Invalid contract snapshot identity';
  END IF;
  RETURN nextval('contract_snapshot_revalidation_revision_seq');
END;
$$;

REVOKE ALL ON FUNCTION reserve_contract_snapshot_revalidation(TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION reserve_contract_snapshot_revalidation(TEXT, TEXT, TEXT)
  TO service_role;

CREATE OR REPLACE FUNCTION store_contract_source_snapshot(
  p_source TEXT,
  p_team TEXT,
  p_season TEXT,
  p_source_url TEXT,
  p_observed_at TIMESTAMPTZ,
  p_fetched_at TIMESTAMPTZ,
  p_revalidation_revision BIGINT,
  p_content_hash TEXT,
  p_payload JSONB
)
RETURNS TABLE (
  version_id UUID,
  source TEXT,
  team TEXT,
  season TEXT,
  content_hash TEXT,
  observed_at TIMESTAMPTZ,
  stored_at TIMESTAMPTZ,
  revalidated_at TIMESTAMPTZ,
  payload JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_version_id UUID;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_source || ':' || p_team || ':' || p_season, 0));

  INSERT INTO contract_source_snapshot_versions (
    source, team, season, source_url, observed_at, fetched_at, content_hash, payload
  ) VALUES (
    p_source, p_team, p_season, p_source_url, p_observed_at, p_fetched_at, p_content_hash, p_payload
  )
  ON CONFLICT (source, team, season, content_hash) DO NOTHING
  RETURNING id INTO v_version_id;

  IF v_version_id IS NULL THEN
    SELECT v.id INTO v_version_id
    FROM contract_source_snapshot_versions v
    WHERE v.source = p_source AND v.team = p_team AND v.season = p_season
      AND v.content_hash = p_content_hash;
  END IF;

  INSERT INTO current_contract_source_snapshots (
    source, team, season, version_id, revalidated_at, revalidation_revision
  )
  VALUES (p_source, p_team, p_season, v_version_id, p_fetched_at, p_revalidation_revision)
  ON CONFLICT (source, team, season) DO UPDATE SET
    version_id = EXCLUDED.version_id,
    revalidated_at = EXCLUDED.revalidated_at,
    revalidation_revision = EXCLUDED.revalidation_revision
  WHERE EXCLUDED.revalidation_revision > current_contract_source_snapshots.revalidation_revision;

  RETURN QUERY
  SELECT v.id, v.source, v.team, v.season, v.content_hash, v.observed_at, v.stored_at,
    c.revalidated_at, v.payload
  FROM current_contract_source_snapshots c
  JOIN contract_source_snapshot_versions v ON v.id = c.version_id
  WHERE c.source = p_source AND c.team = p_team AND c.season = p_season;
END;
$$;

REVOKE ALL ON FUNCTION store_contract_source_snapshot(TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, BIGINT, TEXT, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION store_contract_source_snapshot(TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, BIGINT, TEXT, JSONB)
  TO service_role;

COMMIT;

-- End canonical schema mirror for migration 013.

CREATE TABLE IF NOT EXISTS career_saves (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
    first_name TEXT NOT NULL,
    last_name TEXT NOT NULL,
    position TEXT NOT NULL,
    college TEXT NOT NULL,
    current_age SMALLINT NOT NULL DEFAULT 18 CHECK (current_age >= 18),
    current_overall SMALLINT NOT NULL CHECK (current_overall BETWEEN 40 AND 99),
    events_resolved SMALLINT NOT NULL DEFAULT 0 CHECK (events_resolved >= 0),
    stage TEXT NOT NULL DEFAULT 'college'
      CHECK (stage IN ('college', 'draft', 'nba', 'retired')),
    current_team_id UUID REFERENCES teams(id) ON DELETE SET NULL,
    pending_event JSONB,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_players_team_id ON players(team_id);
CREATE INDEX IF NOT EXISTS idx_contracts_player_id ON contracts(player_id);
CREATE INDEX IF NOT EXISTS idx_contracts_team_id ON contracts(team_id);
CREATE INDEX IF NOT EXISTS idx_contracts_game_id ON contracts(game_id);
CREATE INDEX IF NOT EXISTS idx_contracts_game_team_id ON contracts(game_id, team_id);
CREATE INDEX IF NOT EXISTS idx_contracts_game_player_id ON contracts(game_id, player_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_contracts_game_player_unique
  ON contracts(game_id, player_id);
CREATE INDEX IF NOT EXISTS idx_games_user_id ON games(user_id);
CREATE INDEX IF NOT EXISTS idx_games_status ON games(status);
CREATE INDEX IF NOT EXISTS idx_games_user_status ON games(user_id, status);
CREATE INDEX IF NOT EXISTS idx_game_player_states_game_id ON game_player_states(game_id);
CREATE INDEX IF NOT EXISTS idx_game_player_states_game_team_id ON game_player_states(game_id, team_id);
CREATE INDEX IF NOT EXISTS idx_game_player_states_game_player_id ON game_player_states(game_id, player_id);
CREATE INDEX IF NOT EXISTS idx_historical_roster_templates_season_year ON historical_roster_templates(season_year);
CREATE INDEX IF NOT EXISTS idx_historical_roster_templates_team_id ON historical_roster_templates(team_id);
CREATE INDEX IF NOT EXISTS idx_historical_contract_templates_season_year ON historical_contract_templates(season_year);
CREATE INDEX IF NOT EXISTS idx_historical_contract_templates_team_id ON historical_contract_templates(team_id);
CREATE INDEX IF NOT EXISTS idx_career_saves_user_id ON career_saves(user_id);

ALTER TABLE games ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_player_states ENABLE ROW LEVEL SECURITY;
ALTER TABLE contracts ENABLE ROW LEVEL SECURITY;
ALTER TABLE historical_roster_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE historical_contract_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE players ENABLE ROW LEVEL SECURITY;
ALTER TABLE career_saves ENABLE ROW LEVEL SECURITY;
ALTER TABLE roster_refresh_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE roster_refresh_staging ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE roster_refresh_runs FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE roster_refresh_staging FROM PUBLIC, anon, authenticated;

DROP POLICY IF EXISTS career_saves_all_owner ON career_saves; CREATE POLICY career_saves_all_owner
  ON career_saves
  FOR ALL
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Games owner policies
DROP POLICY IF EXISTS games_select_owner ON games;
CREATE POLICY games_select_owner
  ON games
  FOR SELECT
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS games_insert_owner ON games;
CREATE POLICY games_insert_owner
  ON games
  FOR INSERT
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS games_update_owner ON games;
CREATE POLICY games_update_owner
  ON games
  FOR UPDATE
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS games_delete_owner ON games;
CREATE POLICY games_delete_owner
  ON games
  FOR DELETE
  USING (user_id = auth.uid());

-- Game player states ownership-through-game policies
DROP POLICY IF EXISTS game_player_states_select_owner ON game_player_states;
CREATE POLICY game_player_states_select_owner
  ON game_player_states
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = game_player_states.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS game_player_states_insert_owner ON game_player_states;
CREATE POLICY game_player_states_insert_owner
  ON game_player_states
  FOR INSERT
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = game_player_states.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS game_player_states_update_owner ON game_player_states;
CREATE POLICY game_player_states_update_owner
  ON game_player_states
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = game_player_states.game_id
        AND g.user_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = game_player_states.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS game_player_states_delete_owner ON game_player_states;
CREATE POLICY game_player_states_delete_owner
  ON game_player_states
  FOR DELETE
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = game_player_states.game_id
        AND g.user_id = auth.uid()
    )
  );

-- Contracts ownership-through-game policies
DROP POLICY IF EXISTS contracts_select_owner ON contracts;
CREATE POLICY contracts_select_owner
  ON contracts
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = contracts.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS contracts_insert_owner ON contracts;
CREATE POLICY contracts_insert_owner
  ON contracts
  FOR INSERT
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = contracts.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS contracts_update_owner ON contracts;
CREATE POLICY contracts_update_owner
  ON contracts
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = contracts.game_id
        AND g.user_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = contracts.game_id
        AND g.user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS contracts_delete_owner ON contracts;
CREATE POLICY contracts_delete_owner
  ON contracts
  FOR DELETE
  USING (
    EXISTS (
      SELECT 1
      FROM games g
      WHERE g.id = contracts.game_id
        AND g.user_id = auth.uid()
    )
  );

-- Static catalog tables: authenticated read-only
DROP POLICY IF EXISTS teams_read_authenticated ON teams;
CREATE POLICY teams_read_authenticated
  ON teams
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS players_read_authenticated ON players;
CREATE POLICY players_read_authenticated
  ON players
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS historical_roster_templates_read_authenticated ON historical_roster_templates;
CREATE POLICY historical_roster_templates_read_authenticated
  ON historical_roster_templates
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS historical_contract_templates_read_authenticated ON historical_contract_templates;
CREATE POLICY historical_contract_templates_read_authenticated
  ON historical_contract_templates
  FOR SELECT
  TO authenticated
  USING (true);

-- Snapshot source rosters and contracts once; retries never overwrite game-owned state.
CREATE OR REPLACE FUNCTION seed_game_data(p_game_id UUID, p_team_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_season_year INTEGER;
  v_has_historical_templates BOOLEAN;
  v_roster_count INTEGER;
  v_contract_count INTEGER;
BEGIN
  SELECT g.season_year INTO v_season_year
  FROM games g
  WHERE g.id = p_game_id
    AND g.selected_team_id = p_team_id
    AND g.user_id = auth.uid()
    AND g.status = 'initializing'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'seed_game_data aborted: game is not initializing, not owned by the caller, or selected team does not match';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM historical_roster_templates WHERE season_year = v_season_year
  ) INTO v_has_historical_templates;
  IF v_season_year IN (2010, 1995) AND NOT v_has_historical_templates THEN
    RAISE EXCEPTION 'seed_game_data aborted: historical templates for season % are not loaded', v_season_year;
  END IF;

  IF v_has_historical_templates THEN
    INSERT INTO game_player_states (game_id, player_id, team_id, is_active)
    SELECT p_game_id, player_id, team_id, is_active
    FROM historical_roster_templates
    WHERE season_year = v_season_year
    ON CONFLICT (game_id, player_id) DO NOTHING;

    INSERT INTO contracts (
      game_id, player_id, team_id, start_year, end_year,
      salary_y1, salary_y2, salary_y3, salary_y4, salary_y5,
      is_player_option, is_team_option, is_guaranteed
    )
    SELECT
      p_game_id, player_id, team_id, start_year, end_year,
      salary_y1, salary_y2, salary_y3, salary_y4, salary_y5,
      is_player_option, is_team_option, is_guaranteed
    FROM historical_contract_templates
    WHERE season_year = v_season_year
    ON CONFLICT (game_id, player_id) DO NOTHING;
  ELSE
    INSERT INTO game_player_states (game_id, player_id, team_id)
    SELECT p_game_id, id, team_id FROM players WHERE team_id IS NOT NULL
    ON CONFLICT (game_id, player_id) DO NOTHING;

    INSERT INTO contracts (
      game_id, player_id, team_id, start_year, end_year,
      salary_y1, salary_y2, salary_y3, salary_y4, salary_y5,
      is_player_option, is_team_option, is_guaranteed
    )
    SELECT
      p_game_id, ranked.player_id, ranked.team_id, v_season_year, v_season_year + 4,
      ranked.salary, round(ranked.salary * 1.05), round(ranked.salary * 1.1025),
      round(ranked.salary * 1.157625), round(ranked.salary * 1.21550625),
      false, false, true
    FROM (
      SELECT
        p.id AS player_id,
        p.team_id,
        CASE
          WHEN row_number() OVER (PARTITION BY p.team_id ORDER BY p.nba_id NULLS LAST, p.id) = 1 THEN 45000000
          WHEN row_number() OVER (PARTITION BY p.team_id ORDER BY p.nba_id NULLS LAST, p.id) <= 3 THEN 30000000
          WHEN row_number() OVER (PARTITION BY p.team_id ORDER BY p.nba_id NULLS LAST, p.id) <= 6 THEN 15000000
          WHEN row_number() OVER (PARTITION BY p.team_id ORDER BY p.nba_id NULLS LAST, p.id) <= 10 THEN 7000000
          ELSE 2000000
        END AS salary
      FROM players p
      WHERE p.team_id IS NOT NULL
    ) ranked
    ON CONFLICT (game_id, player_id) DO NOTHING;
  END IF;

  SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id;
  SELECT count(*) INTO v_contract_count FROM contracts WHERE game_id = p_game_id;
  IF v_roster_count = 0 OR v_contract_count <> v_roster_count THEN
    RAISE EXCEPTION 'seed_game_data aborted: incomplete snapshot (% roster rows, % contracts)', v_roster_count, v_contract_count;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION seed_game_data(UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION seed_game_data(UUID, UUID) TO authenticated;

CREATE OR REPLACE FUNCTION promote_current_roster(p_run_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_expected_team_count INTEGER;
  v_staged_team_count INTEGER;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('current-roster', 0));
  SELECT expected_team_count INTO v_expected_team_count
  FROM roster_refresh_runs WHERE id = p_run_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Roster refresh run is missing or not pending'; END IF;
  SELECT count(DISTINCT team_id) INTO v_staged_team_count
  FROM roster_refresh_staging WHERE run_id = p_run_id;
  IF v_staged_team_count <> v_expected_team_count
     OR EXISTS (SELECT 1 FROM teams t WHERE NOT EXISTS (
       SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.team_id = t.id
     ))
     OR EXISTS (SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id
       AND NOT EXISTS (SELECT 1 FROM teams t WHERE t.id = s.team_id)) THEN
    RAISE EXCEPTION 'Roster refresh run does not contain the complete team set';
  END IF;
  UPDATE players p
  SET espn_id = s.player_source_id, updated_at = now()
  FROM roster_refresh_staging s
  WHERE s.run_id = p_run_id AND s.provider = 'espn' AND p.espn_id IS NULL
    AND lower(p.full_name) = lower(s.payload->>'full_name');
  INSERT INTO players (
    espn_id, team_id, first_name, last_name, full_name, position,
    height, weight, jersey_number, years_of_experience, is_active
  )
  SELECT
    s.player_source_id, s.team_id, s.payload->>'first_name', s.payload->>'last_name',
    s.payload->>'full_name', s.payload->>'position', s.payload->>'height',
    s.payload->>'weight', s.payload->>'jersey_number',
    NULLIF(s.payload->>'years_of_experience', '')::SMALLINT, true
  FROM roster_refresh_staging s
  WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND NOT EXISTS (SELECT 1 FROM players p WHERE p.espn_id = s.player_source_id);
  UPDATE players SET team_id = NULL, is_active = false, updated_at = now()
  WHERE team_id IS NOT NULL;
  UPDATE players p SET team_id = s.team_id, is_active = true, updated_at = now(),
    first_name = s.payload->>'first_name', last_name = s.payload->>'last_name',
    full_name = s.payload->>'full_name', position = s.payload->>'position',
    height = s.payload->>'height', weight = s.payload->>'weight',
    jersey_number = s.payload->>'jersey_number',
    years_of_experience = NULLIF(s.payload->>'years_of_experience', '')::SMALLINT
  FROM roster_refresh_staging s
  WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND p.espn_id = s.player_source_id;
  UPDATE roster_refresh_runs SET status = 'success', completed_team_count = v_staged_team_count,
    updated_at = now() WHERE id = p_run_id;
END;
$$;
REVOKE ALL ON FUNCTION promote_current_roster(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION promote_current_roster(UUID) TO service_role;

-- 8. Transaction assets and immutable trade history.
CREATE TABLE IF NOT EXISTS draft_picks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    draft_year INTEGER NOT NULL,
    draft_round SMALLINT NOT NULL CHECK (draft_round IN (1, 2)),
    original_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    protection TEXT CHECK (protection IS NULL OR char_length(trim(protection)) > 0),
    UNIQUE (draft_year, draft_round, original_team_id)
);

ALTER TABLE draft_picks DROP CONSTRAINT IF EXISTS draft_picks_draft_year_check;
ALTER TABLE draft_picks ADD CONSTRAINT draft_picks_draft_year_check CHECK (draft_year >= 1947);

CREATE TABLE IF NOT EXISTS game_pick_inventory (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id UUID REFERENCES games(id) ON DELETE CASCADE NOT NULL,
    draft_pick_id UUID REFERENCES draft_picks(id) ON DELETE RESTRICT NOT NULL,
    owner_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    is_transferable BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (game_id, draft_pick_id)
);

CREATE TABLE IF NOT EXISTS executed_trades (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id UUID REFERENCES games(id) ON DELETE RESTRICT NOT NULL,
    team_a_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    team_b_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    executed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT executed_trades_distinct_teams CHECK (team_a_id <> team_b_id)
);

CREATE TABLE IF NOT EXISTS trade_asset_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    executed_trade_id UUID REFERENCES executed_trades(id) ON DELETE RESTRICT NOT NULL,
    asset_type TEXT NOT NULL CHECK (asset_type IN ('player', 'pick')),
    asset_id UUID NOT NULL,
    from_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    to_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT NOT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    CONSTRAINT trade_asset_snapshots_distinct_teams CHECK (from_team_id <> to_team_id)
);

CREATE INDEX IF NOT EXISTS idx_game_pick_inventory_game_owner
  ON game_pick_inventory(game_id, owner_team_id);
CREATE INDEX IF NOT EXISTS idx_executed_trades_game_executed_at
  ON executed_trades(game_id, executed_at DESC);
CREATE INDEX IF NOT EXISTS idx_trade_asset_snapshots_trade
  ON trade_asset_snapshots(executed_trade_id);

ALTER TABLE draft_picks ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_pick_inventory ENABLE ROW LEVEL SECURITY;
ALTER TABLE executed_trades ENABLE ROW LEVEL SECURITY;
ALTER TABLE trade_asset_snapshots ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS draft_picks_read_authenticated ON draft_picks;
CREATE POLICY draft_picks_read_authenticated ON draft_picks
  FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS game_pick_inventory_owner ON game_pick_inventory;
CREATE POLICY game_pick_inventory_owner ON game_pick_inventory
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM games g WHERE g.id = game_pick_inventory.game_id AND g.user_id = auth.uid()
  ));
DROP POLICY IF EXISTS executed_trades_owner ON executed_trades;
CREATE POLICY executed_trades_owner ON executed_trades
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM games g WHERE g.id = executed_trades.game_id AND g.user_id = auth.uid()
  ));
DROP POLICY IF EXISTS trade_asset_snapshots_owner ON trade_asset_snapshots;
CREATE POLICY trade_asset_snapshots_owner ON trade_asset_snapshots
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1
    FROM executed_trades t JOIN games g ON g.id = t.game_id
    WHERE t.id = trade_asset_snapshots.executed_trade_id AND g.user_id = auth.uid()
  ));

-- Seed every game from the canonical pick catalog. Re-running is intentionally harmless.
CREATE OR REPLACE FUNCTION seed_game_pick_inventory(p_game_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_season_year INTEGER;
BEGIN
  SELECT season_year INTO v_season_year FROM games
  WHERE id = p_game_id AND user_id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Game not found or access denied';
  END IF;
  INSERT INTO draft_picks (draft_year, draft_round, original_team_id)
  SELECT y.draft_year, r.draft_round, t.id
  FROM generate_series(v_season_year, v_season_year + 6) AS y(draft_year)
  CROSS JOIN (VALUES (1), (2)) AS r(draft_round)
  CROSS JOIN teams t
  ON CONFLICT (draft_year, draft_round, original_team_id) DO NOTHING;
  INSERT INTO game_pick_inventory (game_id, draft_pick_id, owner_team_id)
  SELECT p_game_id, p.id, p.original_team_id FROM draft_picks p
  WHERE p.draft_year BETWEEN v_season_year AND v_season_year + 6
  ON CONFLICT (game_id, draft_pick_id) DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION seed_game_pick_inventory(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION seed_game_pick_inventory(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION seed_game_pick_inventory_after_game()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_season_year INTEGER;
BEGIN
  SELECT season_year INTO v_season_year FROM games WHERE id = NEW.id;
  INSERT INTO draft_picks (draft_year, draft_round, original_team_id)
  SELECT y.draft_year, r.draft_round, t.id
  FROM generate_series(v_season_year, v_season_year + 6) AS y(draft_year)
  CROSS JOIN (VALUES (1), (2)) AS r(draft_round)
  CROSS JOIN teams t
  ON CONFLICT (draft_year, draft_round, original_team_id) DO NOTHING;
  INSERT INTO game_pick_inventory (game_id, draft_pick_id, owner_team_id)
  SELECT NEW.id, p.id, p.original_team_id FROM draft_picks p
  WHERE p.draft_year BETWEEN v_season_year AND v_season_year + 6
  ON CONFLICT (game_id, draft_pick_id) DO NOTHING;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS games_seed_pick_inventory ON games;
CREATE TRIGGER games_seed_pick_inventory
  AFTER INSERT ON games FOR EACH ROW EXECUTE FUNCTION seed_game_pick_inventory_after_game();
REVOKE ALL ON FUNCTION seed_game_pick_inventory_after_game() FROM PUBLIC;

-- Canonical first- and second-round picks for every existing game's seven-season window.
-- This is deliberately small and idempotent; future draft modeling can extend it.
INSERT INTO draft_picks (draft_year, draft_round, original_team_id)
SELECT y.draft_year, r.draft_round, t.id
FROM (SELECT DISTINCT season_year FROM games) g
CROSS JOIN LATERAL generate_series(g.season_year, g.season_year + 6) AS y(draft_year)
CROSS JOIN (VALUES (1), (2)) AS r(draft_round)
CROSS JOIN teams t
ON CONFLICT (draft_year, draft_round, original_team_id) DO NOTHING;

INSERT INTO game_pick_inventory (game_id, draft_pick_id, owner_team_id)
SELECT g.id, p.id, p.original_team_id
FROM games g
JOIN draft_picks p ON p.draft_year BETWEEN g.season_year AND g.season_year + 6
ON CONFLICT (game_id, draft_pick_id) DO NOTHING;

-- Trusted boundary: all ownership checks and writes happen under one row-locked transaction.
CREATE OR REPLACE FUNCTION execute_trade_transactional(
  p_game_id UUID,
  p_team_a_id UUID,
  p_team_b_id UUID,
  p_assets JSONB
)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_trade_id UUID;
  v_asset JSONB;
  v_type TEXT;
  v_id UUID;
  v_from UUID;
  v_to UUID;
  v_pick game_pick_inventory%ROWTYPE;
  v_state game_player_states%ROWTYPE;
  v_metadata JSONB;
  v_contract contracts%ROWTYPE;
  v_contract_count INTEGER;
  v_updated_count INTEGER;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM games WHERE id = p_game_id AND user_id = auth.uid())
    OR p_team_a_id = p_team_b_id THEN
    RAISE EXCEPTION 'Game or participating teams are invalid';
  END IF;
  IF jsonb_typeof(p_assets) <> 'array' OR jsonb_array_length(p_assets) < 2 THEN
    RAISE EXCEPTION 'A trade requires assets from both teams';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_assets) a WHERE NOT (a ? 'asset_type' AND a ? 'asset_id' AND a ? 'from_team_id'))
    OR (SELECT count(*) FROM jsonb_array_elements(p_assets) a WHERE a->>'from_team_id' = p_team_a_id::TEXT) = 0
    OR (SELECT count(*) FROM jsonb_array_elements(p_assets) a WHERE a->>'from_team_id' = p_team_b_id::TEXT) = 0 THEN
    RAISE EXCEPTION 'Each team must send at least one asset';
  END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(p_assets) a) <> (
    SELECT count(DISTINCT (a->>'asset_type') || ':' || (a->>'asset_id')) FROM jsonb_array_elements(p_assets) a
  ) THEN
    RAISE EXCEPTION 'Duplicate trade asset';
  END IF;

  INSERT INTO executed_trades (game_id, team_a_id, team_b_id)
  VALUES (p_game_id, p_team_a_id, p_team_b_id) RETURNING id INTO v_trade_id;

  FOR v_asset IN SELECT * FROM jsonb_array_elements(p_assets) LOOP
    v_type := v_asset->>'asset_type';
    v_id := (v_asset->>'asset_id')::UUID;
    v_from := (v_asset->>'from_team_id')::UUID;
    v_to := CASE WHEN v_from = p_team_a_id THEN p_team_b_id ELSE p_team_a_id END;
    IF v_from NOT IN (p_team_a_id, p_team_b_id) OR v_type NOT IN ('player', 'pick') THEN
      RAISE EXCEPTION 'Asset does not belong to this trade';
    END IF;
    IF v_type = 'player' THEN
      SELECT * INTO v_state FROM game_player_states
      WHERE game_id = p_game_id AND player_id = v_id FOR UPDATE;
      IF NOT FOUND OR v_state.team_id IS DISTINCT FROM v_from THEN
        RAISE EXCEPTION 'Player ownership is stale or invalid';
      END IF;
      SELECT count(*) INTO v_contract_count FROM contracts
      WHERE game_id = p_game_id AND player_id = v_id;
      IF v_contract_count = 0 THEN
        RAISE EXCEPTION 'Player contract is missing';
      END IF;
      FOR v_contract IN SELECT * FROM contracts
        WHERE game_id = p_game_id AND player_id = v_id FOR UPDATE LOOP
        IF v_contract.team_id IS DISTINCT FROM v_from THEN
          RAISE EXCEPTION 'Player contract ownership is stale or invalid';
        END IF;
      END LOOP;
      UPDATE game_player_states SET team_id = v_to, updated_at = now() WHERE id = v_state.id;
      UPDATE contracts SET team_id = v_to, updated_at = now()
      WHERE game_id = p_game_id AND player_id = v_id AND team_id = v_from;
      GET DIAGNOSTICS v_updated_count = ROW_COUNT;
      IF v_updated_count <> v_contract_count THEN
        RAISE EXCEPTION 'Player contract transfer was incomplete';
      END IF;
      v_metadata := jsonb_build_object('player_id', v_id);
    ELSE
      SELECT * INTO v_pick FROM game_pick_inventory
      WHERE game_id = p_game_id AND id = v_id FOR UPDATE;
      IF NOT FOUND OR v_pick.owner_team_id IS DISTINCT FROM v_from OR NOT v_pick.is_transferable THEN
        RAISE EXCEPTION 'Draft pick ownership is stale or invalid';
      END IF;
      SELECT jsonb_build_object('pick_id', p.id, 'draft_year', p.draft_year,
        'draft_round', p.draft_round, 'protection', p.protection,
        'original_team_id', p.original_team_id)
      INTO v_metadata FROM draft_picks p WHERE p.id = v_pick.draft_pick_id;
      UPDATE game_pick_inventory SET owner_team_id = v_to, updated_at = now() WHERE id = v_pick.id;
    END IF;
    INSERT INTO trade_asset_snapshots (executed_trade_id, asset_type, asset_id, from_team_id, to_team_id, metadata)
    VALUES (v_trade_id, v_type, v_id, v_from, v_to, coalesce(v_metadata, '{}'::jsonb));
  END LOOP;
  RETURN v_trade_id;
END;
$$;
REVOKE ALL ON FUNCTION execute_trade_transactional(UUID, UUID, UUID, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION execute_trade_transactional(UUID, UUID, UUID, JSONB) TO authenticated;

-- 9. Season simulation schedule, standings, and atomic day advancement.
-- Keep this block synchronized with migrations/009_season_simulation.sql.
ALTER TABLE teams ADD COLUMN IF NOT EXISTS base_rating SMALLINT NOT NULL DEFAULT 75;
CREATE TABLE IF NOT EXISTS scheduled_games (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(), game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  game_date DATE NOT NULL, home_team_id UUID NOT NULL REFERENCES teams(id) ON DELETE RESTRICT,
  away_team_id UUID NOT NULL REFERENCES teams(id) ON DELETE RESTRICT,
  status TEXT NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'completed')),
  home_score SMALLINT, away_score SMALLINT, winner_team_id UUID REFERENCES teams(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(), UNIQUE (game_id, game_date, home_team_id, away_team_id)
);
CREATE TABLE IF NOT EXISTS league_standings (
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE, team_id UUID NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
  wins INTEGER NOT NULL DEFAULT 0 CHECK (wins >= 0), losses INTEGER NOT NULL DEFAULT 0 CHECK (losses >= 0), PRIMARY KEY (game_id, team_id)
);
CREATE INDEX IF NOT EXISTS idx_scheduled_games_next ON scheduled_games(game_id, game_date, status);
CREATE INDEX IF NOT EXISTS idx_league_standings_game ON league_standings(game_id, wins DESC, losses ASC);
ALTER TABLE scheduled_games ENABLE ROW LEVEL SECURITY;
ALTER TABLE league_standings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS scheduled_games_owner ON scheduled_games;
CREATE POLICY scheduled_games_owner ON scheduled_games FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM games g WHERE g.id = scheduled_games.game_id AND g.user_id = auth.uid()));
DROP POLICY IF EXISTS league_standings_owner ON league_standings;
CREATE POLICY league_standings_owner ON league_standings FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM games g WHERE g.id = league_standings.game_id AND g.user_id = auth.uid()));

DROP FUNCTION IF EXISTS advance_simulation_day(UUID);
CREATE OR REPLACE FUNCTION initialize_game_schedule(p_game_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_game games%ROWTYPE;
BEGIN
  SELECT * INTO v_game FROM games WHERE id = p_game_id AND user_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  WITH teams_ordered AS (SELECT id, row_number() OVER (ORDER BY nba_id) - 1 AS slot FROM teams),
  rounds AS (SELECT c, r, 0 AS home_slot, 1 + r % 29 AS away_slot FROM generate_series(0, 1) AS cycles(c) CROSS JOIN generate_series(0, 28) AS round_values(r)
    UNION ALL SELECT c, r, 1 + (r + k) % 29, 1 + (r - k + 29) % 29 FROM generate_series(0, 1) AS cycles(c) CROSS JOIN generate_series(0, 28) AS round_values(r) CROSS JOIN generate_series(1, 14) AS pairs(k))
  INSERT INTO scheduled_games (game_id, game_date, home_team_id, away_team_id)
  SELECT p_game_id, v_game.simulation_date + 1 + (((c * 29 + r) * (make_date(v_game.season_year + 1, 4, 15) - v_game.simulation_date - 1) / 57)::INTEGER), home.id, away.id
  FROM rounds
  JOIN teams_ordered home ON home.slot = CASE WHEN c = 0 THEN home_slot ELSE away_slot END
  JOIN teams_ordered away ON away.slot = CASE WHEN c = 0 THEN away_slot ELSE home_slot END
  ON CONFLICT DO NOTHING;
  INSERT INTO league_standings (game_id, team_id) SELECT p_game_id, id FROM teams ON CONFLICT DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION initialize_game_schedule(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION initialize_game_schedule(UUID) TO authenticated;
CREATE OR REPLACE FUNCTION advance_simulation_day(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID, away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID, standing_team_id UUID, wins INTEGER, losses INTEGER)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_game games%ROWTYPE; v_new_date DATE; v_match scheduled_games%ROWTYPE; v_home_rating SMALLINT; v_away_rating SMALLINT; v_home_score SMALLINT; v_away_score SMALLINT; v_winner UUID; v_seed BIGINT; v_count INTEGER := 0;
BEGIN
  SELECT * INTO v_game FROM games WHERE id = p_game_id AND user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF v_game.simulation_date IS DISTINCT FROM p_expected_date THEN
    new_date := v_game.simulation_date;
    season_complete := v_game.simulation_date >= make_date(v_game.season_year + 1, 4, 15);
    RETURN NEXT;
    RETURN;
  END IF;
  v_new_date := v_game.simulation_date + 1;
  IF v_new_date > make_date(v_game.season_year + 1, 4, 15) THEN new_date := v_game.simulation_date; season_complete := true; RETURN NEXT; RETURN; END IF;
   IF NOT EXISTS (SELECT 1 FROM scheduled_games WHERE game_id = p_game_id) THEN
     PERFORM initialize_game_schedule(p_game_id);
  END IF;
  FOR v_match IN SELECT * FROM scheduled_games WHERE game_id = p_game_id AND game_date = v_new_date AND status = 'scheduled' FOR UPDATE LOOP
    SELECT base_rating INTO v_home_rating FROM teams WHERE id = v_match.home_team_id; SELECT base_rating INTO v_away_rating FROM teams WHERE id = v_match.away_team_id;
    v_seed := ('x' || substr(md5(p_game_id::TEXT || ':' || v_new_date::TEXT || ':' || v_match.home_team_id::TEXT || ':' || v_match.away_team_id::TEXT), 1, 8))::bit(32)::bigint;
    v_home_score := greatest(70, round(105 + (v_home_rating + 3 - 75) * 0.55 + (mod(abs(v_seed), 2400) / 100.0 - 12))); v_away_score := greatest(70, round(105 + (v_away_rating - 75) * 0.55 + (mod(abs(v_seed / 2400), 2400) / 100.0 - 12)));
    IF v_home_score = v_away_score THEN v_away_score := v_away_score - 1; END IF; v_winner := CASE WHEN v_home_score > v_away_score THEN v_match.home_team_id ELSE v_match.away_team_id END;
    UPDATE scheduled_games SET status = 'completed', home_score = v_home_score, away_score = v_away_score, winner_team_id = v_winner WHERE id = v_match.id;
    UPDATE league_standings SET wins = league_standings.wins + CASE WHEN team_id = v_winner THEN 1 ELSE 0 END, losses = league_standings.losses + CASE WHEN team_id <> v_winner AND team_id IN (v_match.home_team_id, v_match.away_team_id) THEN 1 ELSE 0 END WHERE game_id = p_game_id AND team_id IN (v_match.home_team_id, v_match.away_team_id);
    new_date := v_new_date; season_complete := false; result_id := v_match.id; home_team_id := v_match.home_team_id; away_team_id := v_match.away_team_id; home_score := v_home_score; away_score := v_away_score; winner_team_id := v_winner; standing_team_id := NULL; wins := NULL; losses := NULL; v_count := v_count + 1; RETURN NEXT;
  END LOOP;
  UPDATE games SET simulation_date = v_new_date, updated_at = now() WHERE id = p_game_id;
  IF v_count = 0 THEN new_date := v_new_date; season_complete := false; RETURN NEXT; END IF;
END;
$$;
REVOKE ALL ON FUNCTION advance_simulation_day(UUID, DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION advance_simulation_day(UUID, DATE) TO authenticated;

-- Canonical schema mirror for work unit 5. Keep byte-identical with migration 014 below.
BEGIN;

-- Game-owned copies of global source snapshots. Source payloads stay immutable and
-- are never queried by gameplay after this one initialization transaction.
ALTER TABLE game_player_states
  ADD CONSTRAINT game_player_states_game_player_team_unique UNIQUE (game_id, player_id, team_id);

CREATE TABLE game_contract_materializations (
  game_id UUID PRIMARY KEY REFERENCES games(id) ON DELETE CASCADE,
  source TEXT NOT NULL,
  season TEXT NOT NULL CHECK (season ~ '^\d{4}-\d{2}$'),
  source_version_ids UUID[] NOT NULL CHECK (cardinality(source_version_ids) = 30),
  materialized_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE game_contract_identities (
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES teams(id) ON DELETE RESTRICT,
  resolution_status TEXT NOT NULL CHECK (resolution_status IN ('observed-standard', 'official-two-way', 'estimated-minimum', 'inactive-excluded', 'unclassified')),
  contract_type TEXT CHECK (contract_type IS NULL OR contract_type IN ('standard', 'two-way')),
  provenance_quality TEXT CHECK (provenance_quality IS NULL OR provenance_quality IN ('observed', 'official', 'estimated')),
  source_method TEXT,
  estimated BOOLEAN NOT NULL DEFAULT false,
  cap_treatment TEXT NOT NULL CHECK (cap_treatment IN ('standard-cap-and-matching', 'excluded-two-way', 'excluded-inactive')),
  exclusion_evidence JSONB CHECK (exclusion_evidence IS NULL OR jsonb_typeof(exclusion_evidence) = 'object'),
  source_player_id TEXT,
  source_snapshot_version_id UUID REFERENCES contract_source_snapshot_versions(id) ON DELETE RESTRICT,
  match_method TEXT CHECK (match_method IS NULL OR match_method IN ('exact-provider-record', 'curated-exception')),
  match_evidence JSONB CHECK (match_evidence IS NULL OR jsonb_typeof(match_evidence) = 'object'),
  PRIMARY KEY (game_id, player_id),
  FOREIGN KEY (game_id, player_id, team_id)
    REFERENCES game_player_states(game_id, player_id, team_id) ON DELETE RESTRICT,
  CHECK (
    resolution_status <> 'unclassified'
  )
);

CREATE TABLE game_contract_agreements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES teams(id) ON DELETE RESTRICT,
  start_season_label TEXT CHECK (start_season_label IS NULL OR start_season_label ~ '^\d{4}-\d{2}$'),
  end_season_label TEXT CHECK (end_season_label IS NULL OR end_season_label ~ '^\d{4}-\d{2}$'),
  remaining_guaranteed_amount BIGINT CHECK (remaining_guaranteed_amount IS NULL OR remaining_guaranteed_amount >= 0),
  contract_type TEXT NOT NULL CHECK (contract_type IN ('standard', 'two-way')),
  provenance_quality TEXT NOT NULL CHECK (provenance_quality IN ('observed', 'official', 'estimated')),
  source_method TEXT NOT NULL,
  estimated BOOLEAN NOT NULL DEFAULT false,
  cap_treatment TEXT NOT NULL CHECK (cap_treatment IN ('standard-cap-and-matching', 'excluded-two-way')),
  UNIQUE (game_id, player_id),
  UNIQUE (id, game_id),
  FOREIGN KEY (game_id, player_id, team_id)
    REFERENCES game_player_states(game_id, player_id, team_id) ON DELETE RESTRICT
);

CREATE TABLE game_contract_seasons (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  agreement_id UUID NOT NULL,
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  season_label TEXT NOT NULL CHECK (season_label ~ '^\d{4}-\d{2}$'),
  start_year INTEGER NOT NULL,
  end_year INTEGER NOT NULL CHECK (end_year = start_year + 1),
  salary_amount BIGINT CHECK (salary_amount IS NULL OR salary_amount >= 0),
  option_kind TEXT NOT NULL CHECK (option_kind IN ('none', 'player', 'team', 'unknown')),
  guarantee_kind TEXT NOT NULL CHECK (guarantee_kind IN ('guaranteed', 'not-guaranteed', 'partially-guaranteed', 'unknown')),
  UNIQUE (agreement_id, season_label),
  CONSTRAINT game_contract_seasons_agreement_game_fkey FOREIGN KEY (agreement_id, game_id)
    REFERENCES game_contract_agreements(id, game_id) ON DELETE CASCADE
);

CREATE TABLE game_contract_provenance (
  agreement_id UUID PRIMARY KEY,
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  source TEXT NOT NULL,
  source_url TEXT NOT NULL CHECK (source_url ~ '^https://'),
  source_player_id TEXT NOT NULL,
  source_snapshot_version_id UUID NOT NULL REFERENCES contract_source_snapshot_versions(id) ON DELETE RESTRICT,
  observed_at TIMESTAMPTZ NOT NULL,
  notes JSONB CHECK (notes IS NULL OR jsonb_typeof(notes) = 'array'),
  CONSTRAINT game_contract_provenance_agreement_game_fkey FOREIGN KEY (agreement_id, game_id)
    REFERENCES game_contract_agreements(id, game_id) ON DELETE CASCADE
);

CREATE INDEX idx_game_contract_identities_game_team ON game_contract_identities(game_id, team_id);
CREATE INDEX idx_game_contract_agreements_game_team ON game_contract_agreements(game_id, team_id);
CREATE INDEX idx_game_contract_seasons_game_season ON game_contract_seasons(game_id, season_label);
CREATE INDEX idx_game_contract_provenance_source_version ON game_contract_provenance(source_snapshot_version_id);

ALTER TABLE game_contract_materializations ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_contract_identities ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_contract_agreements ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_contract_seasons ENABLE ROW LEVEL SECURITY;
ALTER TABLE game_contract_provenance ENABLE ROW LEVEL SECURITY;

CREATE POLICY game_contract_materializations_owner_read ON game_contract_materializations FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM games g WHERE g.id = game_id AND g.user_id = auth.uid()));
CREATE POLICY game_contract_identities_owner_read ON game_contract_identities FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM games g WHERE g.id = game_id AND g.user_id = auth.uid()));
CREATE POLICY game_contract_agreements_owner_read ON game_contract_agreements FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM games g WHERE g.id = game_id AND g.user_id = auth.uid()));
CREATE POLICY game_contract_seasons_owner_read ON game_contract_seasons FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM games g WHERE g.id = game_id AND g.user_id = auth.uid()));
CREATE POLICY game_contract_provenance_owner_read ON game_contract_provenance FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM games g WHERE g.id = game_id AND g.user_id = auth.uid()));

REVOKE ALL ON game_contract_materializations, game_contract_identities, game_contract_agreements,
  game_contract_seasons, game_contract_provenance FROM PUBLIC, anon;
GRANT SELECT ON game_contract_materializations, game_contract_identities, game_contract_agreements,
  game_contract_seasons, game_contract_provenance TO authenticated;
GRANT SELECT, INSERT ON game_contract_materializations, game_contract_identities, game_contract_agreements,
  game_contract_seasons, game_contract_provenance TO service_role;

CREATE FUNCTION enforce_game_contract_copy_immutability() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE v_game_id UUID;
BEGIN
  IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Game contract snapshots are immutable'; END IF;
  v_game_id := NEW.game_id;
  IF NOT EXISTS (SELECT 1 FROM games WHERE id = v_game_id AND status = 'initializing' AND deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Game contract snapshots may only be inserted while the game is initializing';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER game_contract_materializations_immutable BEFORE INSERT OR UPDATE OR DELETE ON game_contract_materializations
  FOR EACH ROW EXECUTE FUNCTION enforce_game_contract_copy_immutability();
CREATE TRIGGER game_contract_identities_immutable BEFORE INSERT OR UPDATE OR DELETE ON game_contract_identities
  FOR EACH ROW EXECUTE FUNCTION enforce_game_contract_copy_immutability();
CREATE TRIGGER game_contract_agreements_immutable BEFORE INSERT OR UPDATE OR DELETE ON game_contract_agreements
  FOR EACH ROW EXECUTE FUNCTION enforce_game_contract_copy_immutability();
CREATE TRIGGER game_contract_seasons_immutable BEFORE INSERT OR UPDATE OR DELETE ON game_contract_seasons
  FOR EACH ROW EXECUTE FUNCTION enforce_game_contract_copy_immutability();
CREATE TRIGGER game_contract_provenance_immutable BEFORE INSERT OR UPDATE OR DELETE ON game_contract_provenance
  FOR EACH ROW EXECUTE FUNCTION enforce_game_contract_copy_immutability();

CREATE OR REPLACE FUNCTION materialize_game_contract_snapshots(
  p_game_id UUID,
  p_user_id UUID,
  p_source TEXT,
  p_season TEXT,
  p_version_ids UUID[],
  p_identity_crosswalk JSONB,
  p_contract_classifications JSONB
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_existing UUID[];
  v_roster_count INTEGER;
  v_identity_count INTEGER;
  v_agreement_count INTEGER;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND OR v_game.user_id <> p_user_id OR v_game.status <> 'initializing'
     OR v_game.season_era_id <> 'modern' OR v_game.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Contract materialization requires an owned initializing modern game';
  END IF;
  IF p_season <> format('%s-%s', v_game.season_year, right((v_game.season_year + 1)::TEXT, 2)) THEN
    RAISE EXCEPTION 'Contract snapshot season does not match game season';
  END IF;
  IF jsonb_typeof(p_identity_crosswalk) <> 'array' THEN RAISE EXCEPTION 'Identity crosswalk must be an array'; END IF;
  IF jsonb_typeof(p_contract_classifications) <> 'array' THEN RAISE EXCEPTION 'Contract classifications must be an array'; END IF;

  SELECT source_version_ids INTO v_existing FROM game_contract_materializations WHERE game_id = p_game_id;
  IF FOUND THEN
    IF v_existing = p_version_ids THEN
      RETURN jsonb_build_object('status', 'already-materialized', 'agreementCount',
        (SELECT count(*) FROM game_contract_agreements WHERE game_id = p_game_id));
    END IF;
    RAISE EXCEPTION 'Game was already materialized from different source versions';
  END IF;

  IF cardinality(p_version_ids) <> 30 OR cardinality(ARRAY(SELECT DISTINCT unnest(p_version_ids))) <> 30 THEN
    RAISE EXCEPTION 'Exactly 30 distinct source snapshot versions are required';
  END IF;
  IF (SELECT count(*) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)
      AND v.source = p_source AND v.season = p_season) <> 30
     OR (SELECT count(DISTINCT v.team) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)) <> 30 THEN
    RAISE EXCEPTION 'Source snapshot version set is incomplete or inconsistent';
  END IF;
  IF ARRAY(SELECT DISTINCT v.team FROM contract_source_snapshot_versions v
      WHERE v.id = ANY(p_version_ids) ORDER BY v.team)
     <> ARRAY['ATL','BOS','BRK','CHI','CHO','CLE','DAL','DEN','DET','GSW','HOU','IND','LAC','LAL','MEM',
       'MIA','MIL','MIN','NOP','NYK','OKC','ORL','PHI','PHO','POR','SAC','SAS','TOR','UTA','WAS'] THEN
    RAISE EXCEPTION 'Source snapshot versions do not cover the canonical 30-team set';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'sourcePlayerId' HAVING count(*) > 1)
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'targetPlayerId' HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Identity crosswalk source and target identities must be unique';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x WHERE
    x->>'matchMethod' NOT IN ('exact-provider-record', 'curated-exception')
    OR jsonb_typeof(x->'evidence') <> 'object') THEN
    RAISE EXCEPTION 'Identity crosswalk contains unvalidated records';
  END IF;

  SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id;
  IF v_roster_count = 0 THEN RAISE EXCEPTION 'Modern roster must be seeded before contract materialization'; END IF;

  INSERT INTO game_contract_materializations(game_id, source, season, source_version_ids)
  VALUES (p_game_id, p_source, p_season, p_version_ids);

  WITH source_contracts AS (
    SELECT v.id version_id, v.observed_at, c.contract
    FROM contract_source_snapshot_versions v
    CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
    WHERE v.id = ANY(p_version_ids)
  ), crosswalk AS (
    SELECT x->>'sourcePlayerId' source_player_id, (x->>'targetPlayerId')::UUID target_player_id,
      x->>'matchMethod' match_method, x->'evidence' evidence
    FROM jsonb_array_elements(p_identity_crosswalk) x
  ), matched AS (
    SELECT gps.player_id, gps.team_id, sc.version_id, sc.observed_at, sc.contract,
      sc.contract->>'playerSlug' source_player_id, cw.match_method, cw.evidence
    FROM source_contracts sc
    JOIN crosswalk cw ON cw.source_player_id = sc.contract->>'playerSlug'
    JOIN game_player_states gps ON gps.game_id = p_game_id AND gps.player_id = cw.target_player_id
    JOIN teams t ON t.id = gps.team_id AND t.abbreviation = (cw.evidence->>'nbaTeam')
    WHERE sc.contract->>'teamAbbreviation' = (cw.evidence->>'sourceTeam')
  )
  INSERT INTO game_contract_identities(game_id, player_id, team_id, resolution_status, contract_type,
    provenance_quality, source_method, estimated, cap_treatment, exclusion_evidence, source_player_id,
    source_snapshot_version_id, match_method, match_evidence)
  SELECT p_game_id, gps.player_id, gps.team_id,
    CASE
      WHEN c.resolution->>'status' = 'excluded' THEN 'inactive-excluded'
      WHEN c.resolution->>'contractType' = 'two-way' THEN 'official-two-way'
      WHEN (c.resolution->>'estimated')::BOOLEAN THEN 'estimated-minimum'
      WHEN c.resolution->>'status' = 'resolved' THEN 'observed-standard'
      ELSE 'unclassified'
    END,
    c.resolution->>'contractType', c.resolution->>'quality', c.resolution->>'method',
    COALESCE((c.resolution->>'estimated')::BOOLEAN, false), c.resolution->>'capTreatment',
    c.resolution->'evidence',
    m.source_player_id, m.version_id, m.match_method, m.evidence
  FROM game_player_states gps
  LEFT JOIN matched m ON m.player_id = gps.player_id
  LEFT JOIN LATERAL (
    SELECT x->'resolution' resolution FROM jsonb_array_elements(p_contract_classifications) x
    WHERE (x->>'targetPlayerId')::UUID = gps.player_id
  ) c ON true
  WHERE gps.game_id = p_game_id;

  WITH source_contracts AS (
    SELECT v.id version_id, v.observed_at, c.contract
    FROM contract_source_snapshot_versions v
    CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
    WHERE v.id = ANY(p_version_ids)
  ), crosswalk AS (
    SELECT x->>'sourcePlayerId' source_player_id, (x->>'targetPlayerId')::UUID target_player_id
    FROM jsonb_array_elements(p_identity_crosswalk) x
  ), matched AS (
    SELECT gps.player_id, gps.team_id, sc.version_id, sc.observed_at, sc.contract,
      sc.contract->>'playerSlug' source_player_id
    FROM source_contracts sc
    JOIN crosswalk cw ON cw.source_player_id = sc.contract->>'playerSlug'
    JOIN game_player_states gps ON gps.game_id = p_game_id AND gps.player_id = cw.target_player_id
  ), inserted AS (
    INSERT INTO game_contract_agreements(game_id, player_id, team_id, start_season_label,
      end_season_label, remaining_guaranteed_amount, contract_type, provenance_quality, source_method,
      estimated, cap_treatment)
    SELECT p_game_id, player_id, team_id, NULL, NULL,
      NULLIF(contract->>'remainingGuaranteedAmount', '')::BIGINT, 'standard',
      CASE WHEN (c->'resolution'->>'estimated')::BOOLEAN THEN 'estimated' ELSE 'observed' END,
      c->'resolution'->>'method', COALESCE((c->'resolution'->>'estimated')::BOOLEAN, false),
      'standard-cap-and-matching'
    FROM matched
    JOIN LATERAL (SELECT x c FROM jsonb_array_elements(p_contract_classifications) x
      WHERE (x->>'targetPlayerId')::UUID = matched.player_id
        AND x->'resolution'->>'contractType' = 'standard') classified ON true
    RETURNING id, player_id
  )
  INSERT INTO game_contract_provenance(agreement_id, game_id, source, source_url, source_player_id,
    source_snapshot_version_id, observed_at, notes)
  SELECT i.id, p_game_id, p_source, m.contract->>'playerUrl', m.source_player_id,
    m.version_id, m.observed_at, m.contract->'contractNotes'
  FROM inserted i JOIN matched m USING (player_id);

  INSERT INTO game_contract_seasons(agreement_id, game_id, season_label, start_year, end_year,
    salary_amount, option_kind, guarantee_kind)
  SELECT a.id, p_game_id, s.value->>'season', split_part(s.value->>'season', '-', 1)::INTEGER,
    split_part(s.value->>'season', '-', 1)::INTEGER + 1,
    NULLIF(s.value->>'amount', '')::BIGINT, s.value->>'optionKind', 'unknown'
  FROM game_contract_agreements a
  JOIN game_contract_provenance pr ON pr.agreement_id = a.id
  JOIN contract_source_snapshot_versions v ON v.id = pr.source_snapshot_version_id
  CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
  CROSS JOIN LATERAL jsonb_array_elements(c.contract->'salaries') s(value)
  WHERE a.game_id = p_game_id AND c.contract->>'playerSlug' = pr.source_player_id;

  SELECT count(*) INTO v_identity_count FROM game_contract_identities WHERE game_id = p_game_id;
  SELECT count(*) INTO v_agreement_count FROM game_contract_agreements WHERE game_id = p_game_id;
  IF v_identity_count <> v_roster_count THEN RAISE EXCEPTION 'Every roster identity must be classified'; END IF;
  IF EXISTS (SELECT 1 FROM game_contract_identities WHERE game_id = p_game_id AND resolution_status = 'unclassified') OR EXISTS (
    SELECT 1 FROM game_contract_agreements a LEFT JOIN game_contract_seasons s
      ON s.agreement_id = a.id AND s.start_year = v_game.season_year
    WHERE a.game_id = p_game_id AND s.salary_amount IS NULL
  ) THEN RAISE EXCEPTION 'Contract coverage is insufficient; game activation is blocked'; END IF;
  RETURN jsonb_build_object('status', 'materialized', 'rosterCount', v_roster_count,
    'agreementCount', v_agreement_count, 'unmatchedCount', v_roster_count - v_agreement_count);
END;
$$;
REVOKE ALL ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  TO service_role;

-- Historical games retain the exact legacy template path. Modern games only seed
-- roster state here; canonical seasonal contracts are materialized by the service RPC.
CREATE OR REPLACE FUNCTION seed_game_data(p_game_id UUID, p_team_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_game games%ROWTYPE; v_roster_count INTEGER; v_contract_count INTEGER;
BEGIN
  SELECT * INTO v_game FROM games g WHERE g.id = p_game_id AND g.selected_team_id = p_team_id
    AND g.user_id = auth.uid() AND g.status = 'initializing' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'seed_game_data aborted: game is not initializing, not owned by the caller, or selected team does not match'; END IF;
  IF v_game.season_era_id <> 'modern' THEN
    IF NOT EXISTS (SELECT 1 FROM historical_roster_templates WHERE season_year = v_game.season_year) THEN
      RAISE EXCEPTION 'seed_game_data aborted: historical templates for season % are not loaded', v_game.season_year;
    END IF;
    INSERT INTO game_player_states(game_id, player_id, team_id, is_active)
      SELECT p_game_id, player_id, team_id, is_active FROM historical_roster_templates
      WHERE season_year = v_game.season_year ON CONFLICT (game_id, player_id) DO NOTHING;
    INSERT INTO contracts(game_id, player_id, team_id, start_year, end_year, salary_y1, salary_y2,
      salary_y3, salary_y4, salary_y5, is_player_option, is_team_option, is_guaranteed)
      SELECT p_game_id, player_id, team_id, start_year, end_year, salary_y1, salary_y2, salary_y3,
        salary_y4, salary_y5, is_player_option, is_team_option, is_guaranteed
      FROM historical_contract_templates WHERE season_year = v_game.season_year
      ON CONFLICT (game_id, player_id) DO NOTHING;
    SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id;
    SELECT count(*) INTO v_contract_count FROM contracts WHERE game_id = p_game_id;
    IF v_roster_count = 0 OR v_contract_count <> v_roster_count THEN
      RAISE EXCEPTION 'seed_game_data aborted: incomplete historical snapshot';
    END IF;
  ELSE
    INSERT INTO game_player_states(game_id, player_id, team_id)
      SELECT p_game_id, id, team_id FROM players WHERE team_id IS NOT NULL
      ON CONFLICT (game_id, player_id) DO NOTHING;
    IF EXISTS (SELECT 1 FROM contracts WHERE game_id = p_game_id) THEN
      RAISE EXCEPTION 'seed_game_data refuses legacy contracts for modern games';
    END IF;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION seed_game_data(UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION seed_game_data(UUID, UUID) TO authenticated;

COMMIT;

-- Canonical schema mirror for migration 015. Keep byte-identical below.
BEGIN;

ALTER TABLE players
  ADD COLUMN IF NOT EXISTS years_of_experience SMALLINT
  CHECK (years_of_experience IS NULL OR years_of_experience BETWEEN 0 AND 99);

CREATE OR REPLACE FUNCTION promote_current_roster(p_run_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_expected_team_count INTEGER; v_staged_team_count INTEGER;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('current-roster', 0));
  SELECT expected_team_count INTO v_expected_team_count FROM roster_refresh_runs
    WHERE id = p_run_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Roster refresh run is missing or not pending'; END IF;
  SELECT count(DISTINCT team_id) INTO v_staged_team_count FROM roster_refresh_staging WHERE run_id = p_run_id;
  IF v_staged_team_count <> v_expected_team_count
    OR EXISTS (SELECT 1 FROM teams t WHERE NOT EXISTS
      (SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.team_id = t.id))
    OR EXISTS (SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id
      AND NOT EXISTS (SELECT 1 FROM teams t WHERE t.id = s.team_id))
  THEN RAISE EXCEPTION 'Roster refresh run does not contain the complete team set'; END IF;
  UPDATE players p SET espn_id = s.player_source_id, updated_at = now()
    FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND p.espn_id IS NULL AND lower(p.full_name) = lower(s.payload->>'full_name');
  INSERT INTO players (espn_id, team_id, first_name, last_name, full_name, position,
    height, weight, jersey_number, years_of_experience, is_active)
  SELECT s.player_source_id, s.team_id, s.payload->>'first_name', s.payload->>'last_name',
    s.payload->>'full_name', s.payload->>'position', s.payload->>'height', s.payload->>'weight',
    s.payload->>'jersey_number', NULLIF(s.payload->>'years_of_experience', '')::SMALLINT, true
  FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND NOT EXISTS (SELECT 1 FROM players p WHERE p.espn_id = s.player_source_id);
  UPDATE players SET team_id = NULL, is_active = false, updated_at = now() WHERE team_id IS NOT NULL;
  UPDATE players p SET team_id = s.team_id, is_active = true, updated_at = now(),
    first_name = s.payload->>'first_name', last_name = s.payload->>'last_name',
    full_name = s.payload->>'full_name', position = s.payload->>'position',
    height = s.payload->>'height', weight = s.payload->>'weight',
    jersey_number = s.payload->>'jersey_number',
    years_of_experience = NULLIF(s.payload->>'years_of_experience', '')::SMALLINT
  FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND p.espn_id = s.player_source_id;
  UPDATE roster_refresh_runs SET status = 'success', completed_team_count = v_staged_team_count,
    updated_at = now() WHERE id = p_run_id;
END;
$$;
REVOKE ALL ON FUNCTION promote_current_roster(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION promote_current_roster(UUID) TO service_role;

COMMIT;

-- Canonical schema mirror for migration 016. Keep byte-identical below.
BEGIN;

-- Contract copy tables are immutable during normal operation, but an owned
-- initializing game may be safely compensated after a failed initialization.
CREATE OR REPLACE FUNCTION enforce_game_contract_copy_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_game_id UUID;
BEGIN
  v_game_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.game_id ELSE NEW.game_id END;
  IF NOT EXISTS (
    SELECT 1
    FROM games
    WHERE id = v_game_id
      AND status = 'initializing'
      AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Game contract snapshots may only be changed while the game is initializing';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  IF TG_OP <> 'INSERT' THEN
    RAISE EXCEPTION 'Game contract snapshots are immutable';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION rollback_seed_game_data(p_game_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_game games%ROWTYPE;
BEGIN
  SELECT * INTO v_game
  FROM games
  WHERE id = p_game_id
    AND user_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'rollback_seed_game_data aborted: game % is not owned by the caller', p_game_id;
  END IF;
  IF v_game.status <> 'initializing' OR v_game.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'rollback_seed_game_data aborted: game % is not initializing', p_game_id;
  END IF;

  -- Delete only game-owned initialization state. Canonical players, teams,
  -- roster promotion rows, and global source snapshots remain untouched.
  DELETE FROM game_contract_provenance WHERE game_id = p_game_id;
  DELETE FROM game_contract_seasons WHERE game_id = p_game_id;
  DELETE FROM game_contract_identities WHERE game_id = p_game_id;
  DELETE FROM game_contract_agreements WHERE game_id = p_game_id;
  DELETE FROM game_contract_materializations WHERE game_id = p_game_id;
  DELETE FROM contracts WHERE game_id = p_game_id;
  DELETE FROM game_player_states WHERE game_id = p_game_id;
  DELETE FROM game_pick_inventory WHERE game_id = p_game_id;
END;
$$;

REVOKE ALL ON FUNCTION rollback_seed_game_data(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION rollback_seed_game_data(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 016.

-- Canonical schema mirror for migration 017. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION store_contract_source_snapshot(
  p_source TEXT,
  p_team TEXT,
  p_season TEXT,
  p_source_url TEXT,
  p_observed_at TIMESTAMPTZ,
  p_fetched_at TIMESTAMPTZ,
  p_revalidation_revision BIGINT,
  p_content_hash TEXT,
  p_payload JSONB
)
RETURNS TABLE (
  version_id UUID,
  source TEXT,
  team TEXT,
  season TEXT,
  content_hash TEXT,
  observed_at TIMESTAMPTZ,
  stored_at TIMESTAMPTZ,
  revalidated_at TIMESTAMPTZ,
  payload JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_version_id UUID;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_source || ':' || p_team || ':' || p_season, 0));

  INSERT INTO contract_source_snapshot_versions (
    source, team, season, source_url, observed_at, fetched_at, content_hash, payload
  ) VALUES (
    p_source, p_team, p_season, p_source_url, p_observed_at, p_fetched_at, p_content_hash, p_payload
  )
  ON CONFLICT ON CONSTRAINT contract_source_snapshot_versions_content_unique DO NOTHING
  RETURNING id INTO v_version_id;

  IF v_version_id IS NULL THEN
    SELECT v.id INTO v_version_id
    FROM contract_source_snapshot_versions v
    WHERE v.source = p_source AND v.team = p_team AND v.season = p_season
      AND v.content_hash = p_content_hash;
  END IF;

  INSERT INTO current_contract_source_snapshots (
    source, team, season, version_id, revalidated_at, revalidation_revision
  )
  VALUES (p_source, p_team, p_season, v_version_id, p_fetched_at, p_revalidation_revision)
  ON CONFLICT ON CONSTRAINT current_contract_source_snapshots_pkey DO UPDATE SET
    version_id = EXCLUDED.version_id,
    revalidated_at = EXCLUDED.revalidated_at,
    revalidation_revision = EXCLUDED.revalidation_revision
  WHERE EXCLUDED.revalidation_revision > current_contract_source_snapshots.revalidation_revision;

  RETURN QUERY
  SELECT v.id, v.source, v.team, v.season, v.content_hash, v.observed_at, v.stored_at,
    c.revalidated_at, v.payload
  FROM current_contract_source_snapshots c
  JOIN contract_source_snapshot_versions v ON v.id = c.version_id
  WHERE c.source = p_source AND c.team = p_team AND c.season = p_season;
END;
$$;

REVOKE ALL ON FUNCTION store_contract_source_snapshot(TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, BIGINT, TEXT, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION store_contract_source_snapshot(TEXT, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, BIGINT, TEXT, JSONB)
  TO service_role;

COMMIT;
-- End canonical schema mirror for migration 017.

-- Canonical schema mirror for migration 018. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION materialize_game_contract_snapshots(
  p_game_id UUID,
  p_user_id UUID,
  p_source TEXT,
  p_season TEXT,
  p_version_ids UUID[],
  p_identity_crosswalk JSONB,
  p_contract_classifications JSONB
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_existing UUID[];
  v_roster_count INTEGER;
  v_identity_count INTEGER;
  v_agreement_count INTEGER;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND OR v_game.user_id <> p_user_id OR v_game.status <> 'initializing'
     OR v_game.season_era_id <> 'modern' OR v_game.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Contract materialization requires an owned initializing modern game';
  END IF;
  IF p_season <> format('%s-%s', v_game.season_year, right((v_game.season_year + 1)::TEXT, 2)) THEN
    RAISE EXCEPTION 'Contract snapshot season does not match game season';
  END IF;
  IF jsonb_typeof(p_identity_crosswalk) <> 'array' THEN RAISE EXCEPTION 'Identity crosswalk must be an array'; END IF;
  IF jsonb_typeof(p_contract_classifications) <> 'array' THEN RAISE EXCEPTION 'Contract classifications must be an array'; END IF;

  SELECT source_version_ids INTO v_existing FROM game_contract_materializations WHERE game_id = p_game_id;
  IF FOUND THEN
    IF v_existing = p_version_ids THEN
      RETURN jsonb_build_object('status', 'already-materialized', 'agreementCount',
        (SELECT count(*) FROM game_contract_agreements WHERE game_id = p_game_id));
    END IF;
    RAISE EXCEPTION 'Game was already materialized from different source versions';
  END IF;

  IF cardinality(p_version_ids) <> 30 OR cardinality(ARRAY(SELECT DISTINCT unnest(p_version_ids))) <> 30 THEN
    RAISE EXCEPTION 'Exactly 30 distinct source snapshot versions are required';
  END IF;
  IF (SELECT count(*) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)
      AND v.source = p_source AND v.season = p_season) <> 30
     OR (SELECT count(DISTINCT v.team) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)) <> 30 THEN
    RAISE EXCEPTION 'Source snapshot version set is incomplete or inconsistent';
  END IF;
  IF ARRAY(SELECT DISTINCT v.team FROM contract_source_snapshot_versions v
      WHERE v.id = ANY(p_version_ids) ORDER BY v.team)
     <> ARRAY['ATL','BOS','BRK','CHI','CHO','CLE','DAL','DEN','DET','GSW','HOU','IND','LAC','LAL','MEM',
       'MIA','MIL','MIN','NOP','NYK','OKC','ORL','PHI','PHO','POR','SAC','SAS','TOR','UTA','WAS'] THEN
    RAISE EXCEPTION 'Source snapshot versions do not cover the canonical 30-team set';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'sourcePlayerId' HAVING count(*) > 1)
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'targetPlayerId' HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Identity crosswalk source and target identities must be unique';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x WHERE
    x->>'matchMethod' NOT IN ('exact-provider-record', 'curated-exception')
    OR jsonb_typeof(x->'evidence') <> 'object') THEN
    RAISE EXCEPTION 'Identity crosswalk contains unvalidated records';
  END IF;

  SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id;
  IF v_roster_count = 0 THEN RAISE EXCEPTION 'Modern roster must be seeded before contract materialization'; END IF;

  INSERT INTO game_contract_materializations(game_id, source, season, source_version_ids)
  VALUES (p_game_id, p_source, p_season, p_version_ids);

  WITH source_contracts AS (
    SELECT v.id version_id, v.observed_at, c.contract
    FROM contract_source_snapshot_versions v
    CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
    WHERE v.id = ANY(p_version_ids)
  ), crosswalk AS (
    SELECT x->>'sourcePlayerId' source_player_id, (x->>'targetPlayerId')::UUID target_player_id,
      x->>'matchMethod' match_method, x->'evidence' evidence
    FROM jsonb_array_elements(p_identity_crosswalk) x
  ), matched AS (
    SELECT gps.player_id, gps.team_id, sc.version_id, sc.observed_at, sc.contract,
      sc.contract->>'playerSlug' source_player_id, cw.match_method, cw.evidence
    FROM source_contracts sc
    JOIN crosswalk cw ON cw.source_player_id = sc.contract->>'playerSlug'
    JOIN game_player_states gps ON gps.game_id = p_game_id AND gps.player_id = cw.target_player_id
    JOIN teams t ON t.id = gps.team_id AND t.abbreviation = (cw.evidence->>'nbaTeam')
    WHERE sc.contract->>'teamAbbreviation' = (cw.evidence->>'sourceTeam')
  )
  INSERT INTO game_contract_identities(game_id, player_id, team_id, resolution_status, contract_type,
    provenance_quality, source_method, estimated, cap_treatment, exclusion_evidence, source_player_id,
    source_snapshot_version_id, match_method, match_evidence)
  SELECT p_game_id, gps.player_id, gps.team_id,
    CASE
      WHEN c.resolution->>'status' = 'excluded' THEN 'inactive-excluded'
      WHEN c.resolution->>'contractType' = 'two-way' THEN 'official-two-way'
      WHEN (c.resolution->>'estimated')::BOOLEAN THEN 'estimated-minimum'
      WHEN c.resolution->>'status' = 'resolved' THEN 'observed-standard'
      ELSE 'unclassified'
    END,
    c.resolution->>'contractType', c.resolution->>'quality', c.resolution->>'method',
    COALESCE((c.resolution->>'estimated')::BOOLEAN, false), c.resolution->>'capTreatment',
    c.resolution->'evidence',
    m.source_player_id, m.version_id, m.match_method, m.evidence
  FROM game_player_states gps
  LEFT JOIN matched m ON m.player_id = gps.player_id
  LEFT JOIN LATERAL (
    SELECT x->'resolution' resolution FROM jsonb_array_elements(p_contract_classifications) x
    WHERE (x->>'targetPlayerId')::UUID = gps.player_id
  ) c ON true
  WHERE gps.game_id = p_game_id;

  WITH source_contracts AS (
    SELECT v.id version_id, v.observed_at, c.contract
    FROM contract_source_snapshot_versions v
    CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
    WHERE v.id = ANY(p_version_ids)
  ), crosswalk AS (
    SELECT x->>'sourcePlayerId' source_player_id, (x->>'targetPlayerId')::UUID target_player_id
    FROM jsonb_array_elements(p_identity_crosswalk) x
  ), matched AS (
    SELECT gps.player_id, gps.team_id, sc.version_id, sc.observed_at, sc.contract,
      sc.contract->>'playerSlug' source_player_id
    FROM source_contracts sc
    JOIN crosswalk cw ON cw.source_player_id = sc.contract->>'playerSlug'
    JOIN game_player_states gps ON gps.game_id = p_game_id AND gps.player_id = cw.target_player_id
  ), inserted AS (
    INSERT INTO game_contract_agreements(game_id, player_id, team_id, start_season_label,
      end_season_label, remaining_guaranteed_amount, contract_type, provenance_quality, source_method,
      estimated, cap_treatment)
    SELECT p_game_id, player_id, team_id, NULL, NULL,
      NULLIF(contract->>'remainingGuaranteedAmount', '')::BIGINT, 'standard',
      CASE WHEN (c->'resolution'->>'estimated')::BOOLEAN THEN 'estimated' ELSE 'observed' END,
      c->'resolution'->>'method', COALESCE((c->'resolution'->>'estimated')::BOOLEAN, false),
      'standard-cap-and-matching'
    FROM matched
    JOIN LATERAL (SELECT x c FROM jsonb_array_elements(p_contract_classifications) x
      WHERE (x->>'targetPlayerId')::UUID = matched.player_id
        AND x->'resolution'->>'contractType' = 'standard'
        AND COALESCE((x->'resolution'->>'estimated')::BOOLEAN, false) = false) classified ON true
    RETURNING id, player_id
  )
  INSERT INTO game_contract_provenance(agreement_id, game_id, source, source_url, source_player_id,
    source_snapshot_version_id, observed_at, notes)
  SELECT i.id, p_game_id, p_source, m.contract->>'playerUrl', m.source_player_id,
    m.version_id, m.observed_at, m.contract->'contractNotes'
  FROM inserted i JOIN matched m USING (player_id);

  INSERT INTO game_contract_agreements(game_id, player_id, team_id, start_season_label,
    end_season_label, remaining_guaranteed_amount, contract_type, provenance_quality, source_method,
    estimated, cap_treatment)
  SELECT p_game_id, gps.player_id, gps.team_id, p_season, p_season, NULL, 'standard', 'estimated',
    c.resolution->>'method', true, 'standard-cap-and-matching'
  FROM game_player_states gps
  JOIN LATERAL (
    SELECT x->'resolution' resolution
    FROM jsonb_array_elements(p_contract_classifications) x
    WHERE (x->>'targetPlayerId')::UUID = gps.player_id
  ) c ON true
  WHERE gps.game_id = p_game_id
    AND c.resolution->>'status' = 'resolved'
    AND c.resolution->>'contractType' = 'standard'
    AND (c.resolution->>'estimated')::BOOLEAN = true;

  INSERT INTO game_contract_seasons(agreement_id, game_id, season_label, start_year, end_year,
    salary_amount, option_kind, guarantee_kind)
  SELECT a.id, p_game_id, s.value->>'season', split_part(s.value->>'season', '-', 1)::INTEGER,
    split_part(s.value->>'season', '-', 1)::INTEGER + 1,
    NULLIF(s.value->>'amount', '')::BIGINT, s.value->>'optionKind', 'unknown'
  FROM game_contract_agreements a
  JOIN game_contract_provenance pr ON pr.agreement_id = a.id
  JOIN contract_source_snapshot_versions v ON v.id = pr.source_snapshot_version_id
  CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
  CROSS JOIN LATERAL jsonb_array_elements(c.contract->'salaries') s(value)
  WHERE a.game_id = p_game_id AND c.contract->>'playerSlug' = pr.source_player_id;

  INSERT INTO game_contract_seasons(agreement_id, game_id, season_label, start_year, end_year,
    salary_amount, option_kind, guarantee_kind)
  SELECT a.id, p_game_id, p_season, v_game.season_year, v_game.season_year + 1,
    (c.resolution->>'salaryAmount')::BIGINT, 'none', 'unknown'
  FROM game_contract_agreements a
  JOIN LATERAL (
    SELECT x->'resolution' resolution
    FROM jsonb_array_elements(p_contract_classifications) x
    WHERE (x->>'targetPlayerId')::UUID = a.player_id
  ) c ON true
  WHERE a.game_id = p_game_id
    AND a.estimated = true
    AND c.resolution->>'status' = 'resolved'
    AND c.resolution->>'contractType' = 'standard'
    AND (c.resolution->>'estimated')::BOOLEAN = true;

  SELECT count(*) INTO v_identity_count FROM game_contract_identities WHERE game_id = p_game_id;
  SELECT count(*) INTO v_agreement_count FROM game_contract_agreements WHERE game_id = p_game_id;
  IF v_identity_count <> v_roster_count THEN RAISE EXCEPTION 'Every roster identity must be classified'; END IF;
  IF EXISTS (SELECT 1 FROM game_contract_identities WHERE game_id = p_game_id AND resolution_status = 'unclassified') OR EXISTS (
    SELECT 1 FROM game_contract_agreements a LEFT JOIN game_contract_seasons s
      ON s.agreement_id = a.id AND s.start_year = v_game.season_year
    WHERE a.game_id = p_game_id AND s.salary_amount IS NULL
  ) THEN RAISE EXCEPTION 'Contract coverage is insufficient; game activation is blocked'; END IF;
  RETURN jsonb_build_object('status', 'materialized', 'rosterCount', v_roster_count,
    'agreementCount', v_agreement_count, 'unmatchedCount', v_roster_count - v_agreement_count);
END;
$$;
REVOKE ALL ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  TO service_role;

COMMIT;
-- End canonical schema mirror for migration 018.

-- Canonical schema mirror for migration 019. Keep byte-identical below.
BEGIN;

-- Migration order: 013 creates the source snapshot tables and 014 creates the
-- game contract copy tables. Migrations 015-018 may be applied in normal order,
-- but 018 is not a prerequisite for this complete function replacement.
-- Applying 019 after 014 (or after the already-applied 018) is sufficient.
CREATE OR REPLACE FUNCTION materialize_game_contract_snapshots(
  p_game_id UUID,
  p_user_id UUID,
  p_source TEXT,
  p_season TEXT,
  p_version_ids UUID[],
  p_identity_crosswalk JSONB,
  p_contract_classifications JSONB
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_existing UUID[];
  v_roster_count INTEGER;
  v_identity_count INTEGER;
  v_agreement_count INTEGER;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND OR v_game.user_id <> p_user_id OR v_game.status <> 'initializing'
     OR v_game.season_era_id <> 'modern' OR v_game.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Contract materialization requires an owned initializing modern game';
  END IF;
  IF p_season <> format('%s-%s', v_game.season_year, right((v_game.season_year + 1)::TEXT, 2)) THEN
    RAISE EXCEPTION 'Contract snapshot season does not match game season';
  END IF;
  IF jsonb_typeof(p_identity_crosswalk) <> 'array' THEN RAISE EXCEPTION 'Identity crosswalk must be an array'; END IF;
  IF jsonb_typeof(p_contract_classifications) <> 'array' THEN RAISE EXCEPTION 'Contract classifications must be an array'; END IF;

  SELECT source_version_ids INTO v_existing FROM game_contract_materializations WHERE game_id = p_game_id;
  IF FOUND THEN
    IF v_existing = p_version_ids THEN
      RETURN jsonb_build_object('status', 'already-materialized', 'agreementCount',
        (SELECT count(*) FROM game_contract_agreements WHERE game_id = p_game_id));
    END IF;
    RAISE EXCEPTION 'Game was already materialized from different source versions';
  END IF;

  IF cardinality(p_version_ids) <> 30 OR cardinality(ARRAY(SELECT DISTINCT unnest(p_version_ids))) <> 30 THEN
    RAISE EXCEPTION 'Exactly 30 distinct source snapshot versions are required';
  END IF;
  IF (SELECT count(*) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)
      AND v.source = p_source AND v.season = p_season) <> 30
     OR (SELECT count(DISTINCT v.team) FROM contract_source_snapshot_versions v WHERE v.id = ANY(p_version_ids)) <> 30 THEN
    RAISE EXCEPTION 'Source snapshot version set is incomplete or inconsistent';
  END IF;
  IF ARRAY(SELECT DISTINCT v.team FROM contract_source_snapshot_versions v
      WHERE v.id = ANY(p_version_ids) ORDER BY v.team)
     <> ARRAY['ATL','BOS','BRK','CHI','CHO','CLE','DAL','DEN','DET','GSW','HOU','IND','LAC','LAL','MEM',
       'MIA','MIL','MIN','NOP','NYK','OKC','ORL','PHI','PHO','POR','SAC','SAS','TOR','UTA','WAS'] THEN
    RAISE EXCEPTION 'Source snapshot versions do not cover the canonical 30-team set';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'sourcePlayerId' HAVING count(*) > 1)
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x
    GROUP BY x->>'targetPlayerId' HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Identity crosswalk source and target identities must be unique';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_identity_crosswalk) x WHERE
    x->>'matchMethod' NOT IN ('exact-provider-record', 'curated-exception')
    OR jsonb_typeof(x->'evidence') <> 'object') THEN
    RAISE EXCEPTION 'Identity crosswalk contains unvalidated records';
  END IF;

  SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id;
  IF v_roster_count = 0 THEN RAISE EXCEPTION 'Modern roster must be seeded before contract materialization'; END IF;

  -- This sentinel remains the first game-owned write. The complete transaction
  -- rolls back if any copy row or coverage invariant below fails.
  INSERT INTO game_contract_materializations(game_id, source, season, source_version_ids)
  VALUES (p_game_id, p_source, p_season, p_version_ids);

  -- One materialized classification lookup and one materialized source-contract
  -- lookup feed every copy operation in this statement. In particular, seasons
  -- join the already-keyed source row before expanding only that player's salaries.
  WITH classifications AS MATERIALIZED (
    SELECT (x->>'targetPlayerId')::UUID AS target_player_id, x->'resolution' AS resolution
    FROM jsonb_array_elements(p_contract_classifications) x
  ), crosswalk AS MATERIALIZED (
    SELECT x->>'sourcePlayerId' AS source_player_id, (x->>'targetPlayerId')::UUID AS target_player_id,
      x->>'matchMethod' AS match_method, x->'evidence' AS evidence
    FROM jsonb_array_elements(p_identity_crosswalk) x
  ), source_contracts AS MATERIALIZED (
    SELECT v.id AS source_snapshot_version_id, v.observed_at, c.contract,
      c.contract->>'playerSlug' AS source_player_id
    FROM contract_source_snapshot_versions v
    CROSS JOIN LATERAL jsonb_array_elements(v.payload->'contracts') c(contract)
    WHERE v.id = ANY(p_version_ids)
  ), matched AS MATERIALIZED (
    SELECT gps.player_id, gps.team_id, sc.source_snapshot_version_id, sc.observed_at, sc.contract,
      sc.source_player_id, cw.match_method, cw.evidence
    FROM source_contracts sc
    JOIN crosswalk cw ON cw.source_player_id = sc.source_player_id
    JOIN game_player_states gps ON gps.game_id = p_game_id AND gps.player_id = cw.target_player_id
    JOIN teams t ON t.id = gps.team_id AND t.abbreviation = (cw.evidence->>'nbaTeam')
    WHERE sc.contract->>'teamAbbreviation' = (cw.evidence->>'sourceTeam')
  ), inserted_identities AS (
    INSERT INTO game_contract_identities(game_id, player_id, team_id, resolution_status, contract_type,
      provenance_quality, source_method, estimated, cap_treatment, exclusion_evidence, source_player_id,
      source_snapshot_version_id, match_method, match_evidence)
    SELECT p_game_id, gps.player_id, gps.team_id,
      CASE
        WHEN c.resolution->>'status' = 'excluded' THEN 'inactive-excluded'
        WHEN c.resolution->>'contractType' = 'two-way' THEN 'official-two-way'
        WHEN (c.resolution->>'estimated')::BOOLEAN THEN 'estimated-minimum'
        WHEN c.resolution->>'status' = 'resolved' THEN 'observed-standard'
        ELSE 'unclassified'
      END,
      c.resolution->>'contractType', c.resolution->>'quality', c.resolution->>'method',
      COALESCE((c.resolution->>'estimated')::BOOLEAN, false), c.resolution->>'capTreatment',
      c.resolution->'evidence', m.source_player_id, m.source_snapshot_version_id, m.match_method, m.evidence
    FROM game_player_states gps
    LEFT JOIN matched m ON m.player_id = gps.player_id
    LEFT JOIN classifications c ON c.target_player_id = gps.player_id
    WHERE gps.game_id = p_game_id
  ), inserted_observed_agreements AS (
    INSERT INTO game_contract_agreements(game_id, player_id, team_id, start_season_label,
      end_season_label, remaining_guaranteed_amount, contract_type, provenance_quality, source_method,
      estimated, cap_treatment)
    SELECT p_game_id, m.player_id, m.team_id, NULL, NULL,
      NULLIF(m.contract->>'remainingGuaranteedAmount', '')::BIGINT, 'standard',
      c.resolution->>'quality', c.resolution->>'method', false, 'standard-cap-and-matching'
    FROM matched m
    JOIN classifications c ON c.target_player_id = m.player_id
    WHERE c.resolution->>'contractType' = 'standard'
      AND COALESCE((c.resolution->>'estimated')::BOOLEAN, false) = false
    RETURNING id, player_id
  ), inserted_estimated_agreements AS (
    INSERT INTO game_contract_agreements(game_id, player_id, team_id, start_season_label,
      end_season_label, remaining_guaranteed_amount, contract_type, provenance_quality, source_method,
      estimated, cap_treatment)
    SELECT p_game_id, gps.player_id, gps.team_id, p_season, p_season, NULL, 'standard', 'estimated',
      c.resolution->>'method', true, 'standard-cap-and-matching'
    FROM game_player_states gps
    JOIN classifications c ON c.target_player_id = gps.player_id
    WHERE gps.game_id = p_game_id
      AND c.resolution->>'status' = 'resolved'
      AND c.resolution->>'contractType' = 'standard'
      AND (c.resolution->>'estimated')::BOOLEAN = true
    RETURNING id, player_id
  ), inserted_provenance AS (
    INSERT INTO game_contract_provenance(agreement_id, game_id, source, source_url, source_player_id,
      source_snapshot_version_id, observed_at, notes)
    SELECT i.id, p_game_id, p_source, m.contract->>'playerUrl', m.source_player_id,
      m.source_snapshot_version_id, m.observed_at, m.contract->'contractNotes'
    FROM inserted_observed_agreements i
    JOIN matched m ON m.player_id = i.player_id
  ), inserted_estimated_seasons AS (
    INSERT INTO game_contract_seasons(agreement_id, game_id, season_label, start_year, end_year,
      salary_amount, option_kind, guarantee_kind)
    SELECT a.id, p_game_id, p_season, v_game.season_year, v_game.season_year + 1,
      (c.resolution->>'salaryAmount')::BIGINT, 'none', 'unknown'
    FROM inserted_estimated_agreements a
    JOIN classifications c ON c.target_player_id = a.player_id
    RETURNING agreement_id
  )
  INSERT INTO game_contract_seasons(agreement_id, game_id, season_label, start_year, end_year,
    salary_amount, option_kind, guarantee_kind)
  SELECT a.id, p_game_id, s.value->>'season', split_part(s.value->>'season', '-', 1)::INTEGER,
    split_part(s.value->>'season', '-', 1)::INTEGER + 1,
    NULLIF(s.value->>'amount', '')::BIGINT, s.value->>'optionKind', 'unknown'
  FROM inserted_observed_agreements a
  JOIN matched m ON m.player_id = a.player_id
  JOIN source_contracts sc
    ON sc.source_snapshot_version_id = m.source_snapshot_version_id
   AND sc.source_player_id = m.source_player_id
  CROSS JOIN LATERAL jsonb_array_elements(sc.contract->'salaries') s(value);

  SELECT count(*) INTO v_identity_count FROM game_contract_identities WHERE game_id = p_game_id;
  SELECT count(*) INTO v_agreement_count FROM game_contract_agreements WHERE game_id = p_game_id;
  IF v_identity_count <> v_roster_count THEN RAISE EXCEPTION 'Every roster identity must be classified'; END IF;
  IF EXISTS (SELECT 1 FROM game_contract_identities WHERE game_id = p_game_id AND resolution_status = 'unclassified') OR EXISTS (
    SELECT 1 FROM game_contract_agreements a LEFT JOIN game_contract_seasons s
      ON s.agreement_id = a.id AND s.start_year = v_game.season_year
    WHERE a.game_id = p_game_id AND s.salary_amount IS NULL
  ) THEN RAISE EXCEPTION 'Contract coverage is insufficient; game activation is blocked'; END IF;
  RETURN jsonb_build_object('status', 'materialized', 'rosterCount', v_roster_count,
    'agreementCount', v_agreement_count, 'unmatchedCount', v_roster_count - v_agreement_count);
END;
$$;
REVOKE ALL ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION materialize_game_contract_snapshots(UUID, UUID, TEXT, TEXT, UUID[], JSONB, JSONB)
  TO service_role;

COMMIT;
-- End canonical schema mirror for migration 019.
-- Canonical schema mirror for migration 020. Keep byte-identical below.
BEGIN;

CREATE TABLE IF NOT EXISTS free_agency_availability_enrollments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES players(id) ON DELETE RESTRICT,
  evidence_kind TEXT NOT NULL CHECK (evidence_kind = 'simulation-bootstrap-enrollment'),
  enrolled_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (game_id, player_id)
);

CREATE TABLE IF NOT EXISTS free_agency_pending_offers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id UUID NOT NULL,
  owner_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES teams(id) ON DELETE RESTRICT,
  season TEXT NOT NULL CHECK (season ~ '^\d{4}-\d{2}$'),
  annual_salary BIGINT NOT NULL CHECK (annual_salary > 0),
  years INTEGER NOT NULL CHECK (years BETWEEN 1 AND 5),
  due_date DATE NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status = 'pending'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (owner_id, game_id, request_id)
);
CREATE INDEX IF NOT EXISTS idx_free_agency_pending_offers_game_status
  ON free_agency_pending_offers(game_id, status, due_date);

ALTER TABLE free_agency_availability_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE free_agency_pending_offers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE free_agency_availability_enrollments, free_agency_pending_offers
  FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE free_agency_pending_offers TO authenticated;
CREATE POLICY free_agency_pending_offers_owner_read ON free_agency_pending_offers
  FOR SELECT TO authenticated USING (owner_id = auth.uid());

CREATE OR REPLACE FUNCTION enroll_simulated_free_agents(p_game_id UUID, p_player_ids UUID[])
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_player_id UUID;
  v_count INTEGER := 0;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  IF p_player_ids IS NULL OR cardinality(p_player_ids) = 0
     OR cardinality(ARRAY(SELECT DISTINCT unnest(p_player_ids))) <> cardinality(p_player_ids) THEN
    RAISE EXCEPTION 'Explicit unique player ids are required';
  END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND OR v_game.status <> 'active' OR v_game.season_era_id <> 'modern' OR v_game.deleted_at IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Active game with materialized contract coverage required';
  END IF;
  FOREACH v_player_id IN ARRAY p_player_ids LOOP
    IF NOT EXISTS (SELECT 1 FROM players p WHERE p.id = v_player_id AND p.is_active)
       OR EXISTS (SELECT 1 FROM contracts c WHERE c.game_id = p_game_id AND c.player_id = v_player_id)
       OR EXISTS (SELECT 1 FROM game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = v_player_id) THEN
      RAISE EXCEPTION 'Player is inactive or has a current game agreement';
    END IF;
    INSERT INTO game_player_states(game_id, player_id, team_id, is_active)
    VALUES (p_game_id, v_player_id, NULL, true)
    ON CONFLICT (game_id, player_id) DO NOTHING;
    IF NOT EXISTS (SELECT 1 FROM game_player_states s WHERE s.game_id = p_game_id
      AND s.player_id = v_player_id AND s.team_id IS NULL AND s.is_active) THEN
      RAISE EXCEPTION 'Player is not active and teamless in this game';
    END IF;
    INSERT INTO free_agency_availability_enrollments(game_id, player_id, evidence_kind)
    VALUES (p_game_id, v_player_id, 'simulation-bootstrap-enrollment')
    ON CONFLICT (game_id, player_id) DO NOTHING;
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION enroll_simulated_free_agents(UUID, UUID[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION enroll_simulated_free_agents(UUID, UUID[]) TO service_role;

CREATE OR REPLACE FUNCTION submit_free_agency_offer(
  p_game_id UUID, p_player_id UUID, p_request_id UUID, p_season TEXT,
  p_annual_salary BIGINT, p_years INTEGER
) RETURNS free_agency_pending_offers
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_player players%ROWTYPE;
  v_state game_player_states%ROWTYPE;
  v_existing free_agency_pending_offers%ROWTYPE;
  v_offer free_agency_pending_offers%ROWTYPE;
  v_payroll BIGINT;
  v_minimum BIGINT;
  v_cap BIGINT;
  v_maximum BIGINT;
  v_cap_room BIGINT;
  v_service_years INTEGER;
  v_roster_count INTEGER;
BEGIN
  IF auth.uid() IS NULL OR auth.role() <> 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_request_id IS NULL OR p_player_id IS NULL OR p_game_id IS NULL
     OR p_annual_salary IS NULL OR p_annual_salary <= 0 OR p_years IS NULL OR p_years NOT BETWEEN 1 AND 5
     OR p_season IS NULL OR p_season !~ '^\d{4}-\d{2}$'
     OR split_part(p_season, '-', 2)::INTEGER <> (split_part(p_season, '-', 1)::INTEGER + 1) % 100 THEN
    RAISE EXCEPTION 'Invalid offer terms';
  END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active game required'; END IF;
  SELECT * INTO v_existing FROM free_agency_pending_offers
    WHERE owner_id = auth.uid() AND game_id = p_game_id AND request_id = p_request_id;
  IF FOUND THEN
    IF (v_existing.player_id, v_existing.team_id, v_existing.season, v_existing.annual_salary, v_existing.years)
       IS DISTINCT FROM (p_player_id, v_game.selected_team_id, p_season, p_annual_salary, p_years) THEN
      RAISE EXCEPTION 'Idempotency key reused with changed offer payload';
    END IF;
    RETURN v_existing;
  END IF;
  SELECT * INTO v_player FROM players WHERE id = p_player_id AND is_active;
  SELECT * INTO v_state FROM game_player_states WHERE game_id = p_game_id AND player_id = p_player_id FOR UPDATE;
  IF NOT FOUND OR v_state.team_id IS NOT NULL OR NOT v_state.is_active
     OR NOT EXISTS (SELECT 1 FROM free_agency_availability_enrollments e
       WHERE e.game_id = p_game_id AND e.player_id = p_player_id
         AND e.evidence_kind = 'simulation-bootstrap-enrollment')
     OR EXISTS (SELECT 1 FROM contracts c WHERE c.game_id = p_game_id AND c.player_id = p_player_id)
     OR EXISTS (SELECT 1 FROM game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = p_player_id) THEN
    RAISE EXCEPTION 'Explicitly enrolled active teamless player without a game agreement required';
  END IF;
  IF p_season <> format('%s-%s', v_game.season_year, right((v_game.season_year + 1)::TEXT, 2)) THEN
    RAISE EXCEPTION 'Offer season must match current simulation season';
  END IF;
  IF p_season <> '2026-27' THEN RAISE EXCEPTION 'Verified minimum salary schedule unavailable'; END IF;
  v_service_years := LEAST(COALESCE(v_player.years_of_experience, -1), 10);
  IF v_service_years < 0 THEN RAISE EXCEPTION 'Player years of service are unknown'; END IF;
  -- These 2026-27 minimums mirror MINIMUM_SALARY_SCHEDULES in src/domain/contracts/MinimumSalarySchedule.ts.
  v_minimum := (ARRAY[1357763,2185116,2449421,2537526,2625627,2845883,3066143,3286399,3506659,3524115,3876529])[v_service_years + 1];
  -- Cap projection mirrors NBA_RULES.SALARY_CAP, BASE_SALARY_CAP_SEASON (2024), and MAX_ANNUAL_CAP_GROWTH (1.1) in src/domain/constants/nba-rules.ts.
  v_cap := round(140588000 * power(1.1, GREATEST(0, v_game.season_year - 2024)))::BIGINT;
  -- Experience tiers mirror NBA_RULES.MAX_SALARY_TIERS: 25% through year 6, 30% for years 7-9, then 35%.
  v_maximum := floor(v_cap * CASE WHEN v_service_years <= 6 THEN 0.25 WHEN v_service_years <= 9 THEN 0.30 ELSE 0.35 END);
  IF p_annual_salary < v_minimum OR p_annual_salary > v_maximum THEN RAISE EXCEPTION 'Salary outside verified minimum and maximum'; END IF;
  SELECT COALESCE(sum(s.salary_amount), 0) INTO v_payroll FROM game_contract_agreements a
    JOIN game_contract_seasons s ON s.agreement_id = a.id AND s.game_id = a.game_id
    JOIN game_player_states state ON state.game_id = a.game_id AND state.player_id = a.player_id
      AND state.team_id = v_game.selected_team_id
    WHERE a.game_id = p_game_id AND s.start_year = v_game.season_year;
  SELECT v_payroll + COALESCE(sum(CASE v_game.season_year - c.start_year
      WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
      WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE 0 END), 0) INTO v_payroll FROM contracts c
    JOIN game_player_states state ON state.game_id = c.game_id AND state.player_id = c.player_id
      AND state.team_id = v_game.selected_team_id
    WHERE c.game_id = p_game_id AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
      AND NOT EXISTS (SELECT 1 FROM game_contract_agreements a
      WHERE a.game_id = c.game_id AND a.player_id = c.player_id);
  SELECT count(*) INTO v_roster_count FROM game_player_states WHERE game_id = p_game_id AND team_id = v_game.selected_team_id AND is_active;
  IF v_roster_count >= 15 THEN RAISE EXCEPTION 'Roster maximum reached'; END IF;
  v_cap_room := GREATEST(0, v_cap - v_payroll);
  IF p_annual_salary > v_cap_room AND p_annual_salary <> v_minimum THEN RAISE EXCEPTION 'Offer exceeds cap room'; END IF;
  INSERT INTO free_agency_pending_offers(request_id, owner_id, game_id, player_id, team_id,
    season, annual_salary, years, due_date)
  VALUES (p_request_id, auth.uid(), p_game_id, p_player_id, v_game.selected_team_id,
    p_season, p_annual_salary, p_years, v_game.simulation_date + 1)
  RETURNING * INTO v_offer;
  RETURN v_offer;
END;
$$;
REVOKE ALL ON FUNCTION submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER) TO authenticated;

CREATE OR REPLACE FUNCTION list_pending_free_agency_offers(p_game_id UUID)
RETURNS SETOF free_agency_pending_offers
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT o.* FROM free_agency_pending_offers o JOIN games g ON g.id = o.game_id
  WHERE o.game_id = p_game_id AND o.owner_id = auth.uid() AND g.user_id = auth.uid()
    AND o.status = 'pending' ORDER BY o.due_date, o.created_at, o.id
$$;
REVOKE ALL ON FUNCTION list_pending_free_agency_offers(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION list_pending_free_agency_offers(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 020.

-- Canonical schema mirror for migration 021. Keep byte-identical below.
BEGIN;

-- Simulated agreements are game-owned runtime state, never imported observations.
CREATE TABLE game_runtime_contracts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_id UUID NOT NULL REFERENCES games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES players(id) ON DELETE RESTRICT,
  origin_kind TEXT NOT NULL CHECK (origin_kind = 'simulated-agreement'),
  start_year INTEGER NOT NULL,
  end_year INTEGER NOT NULL CHECK (end_year BETWEEN start_year AND start_year + 4),
  annual_salary BIGINT NOT NULL CHECK (annual_salary > 0),
  is_player_option BOOLEAN NOT NULL DEFAULT false,
  is_team_option BOOLEAN NOT NULL DEFAULT false,
  is_guaranteed BOOLEAN,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (game_id, player_id),
  CHECK (NOT (is_player_option AND is_team_option))
);

CREATE INDEX idx_game_runtime_contracts_game_player
  ON game_runtime_contracts(game_id, player_id);

ALTER TABLE game_runtime_contracts ENABLE ROW LEVEL SECURITY;
CREATE POLICY game_runtime_contracts_owner_read ON game_runtime_contracts
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM games g WHERE g.id = game_runtime_contracts.game_id AND g.user_id = auth.uid()
  ));

REVOKE ALL ON TABLE game_runtime_contracts FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE game_runtime_contracts TO authenticated;
REVOKE ALL ON TABLE game_runtime_contracts FROM service_role;

COMMIT;
-- End canonical schema mirror for migration 021.

-- Canonical schema mirror for migration 022. Keep byte-identical below.
BEGIN;

-- Imported team IDs are provenance, not mutable roster ownership. Retain the
-- game/player relation while roster rows move between teams.
ALTER TABLE game_contract_identities
  DROP CONSTRAINT IF EXISTS game_contract_identities_game_id_player_id_team_id_fkey;
ALTER TABLE game_contract_identities
  ADD CONSTRAINT game_contract_identities_game_player_fkey
  FOREIGN KEY (game_id, player_id)
  REFERENCES game_player_states(game_id, player_id) ON DELETE RESTRICT;

ALTER TABLE game_contract_agreements
  DROP CONSTRAINT IF EXISTS game_contract_agreements_game_id_player_id_team_id_fkey;
ALTER TABLE game_contract_agreements
  ADD CONSTRAINT game_contract_agreements_game_player_fkey
  FOREIGN KEY (game_id, player_id)
  REFERENCES game_player_states(game_id, player_id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS game_player_states_game_player_identity_unique
  ON game_player_states(game_id, player_id);

ALTER TABLE game_player_states
  DROP CONSTRAINT IF EXISTS game_player_states_game_player_team_unique;

COMMIT;
-- End canonical schema mirror for migration 022.

-- Canonical schema mirror for migration 023. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION guard_game_player_state_writes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF TG_OP = 'DELETE' THEN
    -- Allow existing game-delete cascades, but never direct roster removal.
    IF NOT EXISTS (SELECT 1 FROM public.games WHERE id = OLD.game_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'Direct roster deletion is not permitted';
  END IF;

  IF TG_OP = 'INSERT' THEN
    RAISE EXCEPTION 'Direct roster insertion is not permitted';
  END IF;

  IF (NEW.game_id, NEW.player_id, NEW.team_id, NEW.is_active)
     IS DISTINCT FROM (OLD.game_id, OLD.player_id, OLD.team_id, OLD.is_active) THEN
    RAISE EXCEPTION 'Roster identity, ownership, and eligibility are authoritative';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER game_player_states_write_integrity
  BEFORE INSERT OR UPDATE OR DELETE ON game_player_states
  FOR EACH ROW EXECUTE FUNCTION guard_game_player_state_writes();
REVOKE ALL ON FUNCTION guard_game_player_state_writes() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION guard_legacy_contract_writes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM public.games WHERE id = OLD.game_id) THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'Legacy contract identity and salary are authoritative';
END;
$$;

CREATE TRIGGER contracts_write_integrity
  BEFORE INSERT OR UPDATE OR DELETE ON contracts
  FOR EACH ROW EXECUTE FUNCTION guard_legacy_contract_writes();
REVOKE ALL ON FUNCTION guard_legacy_contract_writes() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION guard_game_clock_writes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') AND (
    NEW.user_id IS DISTINCT FROM OLD.user_id
    OR NEW.selected_team_id IS DISTINCT FROM OLD.selected_team_id
    OR NEW.season_year IS DISTINCT FROM OLD.season_year
    OR NEW.season_era_id IS DISTINCT FROM OLD.season_era_id
    OR NEW.simulation_date IS DISTINCT FROM OLD.simulation_date
    OR (NEW.status = 'initializing' AND OLD.status <> 'initializing')
  ) THEN
    RAISE EXCEPTION 'Game ownership, identity, and simulation clock are authoritative';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER games_write_integrity
  BEFORE UPDATE ON games
  FOR EACH ROW EXECUTE FUNCTION guard_game_clock_writes();
REVOKE ALL ON FUNCTION guard_game_clock_writes() FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 023.

-- Canonical schema mirror for migration 024. Keep byte-identical below.
BEGIN;

-- Trades and later signing transactions share a game-first lock order.
CREATE OR REPLACE FUNCTION execute_trade_transactional(
  p_game_id UUID,
  p_team_a_id UUID,
  p_team_b_id UUID,
  p_assets JSONB
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_game games%ROWTYPE;
  v_trade_id UUID;
  v_asset JSONB;
  v_type TEXT;
  v_id UUID;
  v_from UUID;
  v_to UUID;
  v_pick game_pick_inventory%ROWTYPE;
  v_state game_player_states%ROWTYPE;
  v_metadata JSONB;
  v_contract contracts%ROWTYPE;
  v_contract_count INTEGER;
  v_updated_count INTEGER;
BEGIN
  SELECT * INTO v_game FROM games WHERE id = p_game_id AND user_id = auth.uid() FOR UPDATE;
  IF NOT FOUND OR p_team_a_id = p_team_b_id THEN
    RAISE EXCEPTION 'Game or participating teams are invalid';
  END IF;
  IF jsonb_typeof(p_assets) <> 'array' OR jsonb_array_length(p_assets) < 2 THEN
    RAISE EXCEPTION 'A trade requires assets from both teams';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_assets) a WHERE NOT (a ? 'asset_type' AND a ? 'asset_id' AND a ? 'from_team_id'))
    OR (SELECT count(*) FROM jsonb_array_elements(p_assets) a WHERE a->>'from_team_id' = p_team_a_id::TEXT) = 0
    OR (SELECT count(*) FROM jsonb_array_elements(p_assets) a WHERE a->>'from_team_id' = p_team_b_id::TEXT) = 0 THEN
    RAISE EXCEPTION 'Each team must send at least one asset';
  END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(p_assets) a) <> (
    SELECT count(DISTINCT (a->>'asset_type') || ':' || (a->>'asset_id')) FROM jsonb_array_elements(p_assets) a
  ) THEN
    RAISE EXCEPTION 'Duplicate trade asset';
  END IF;

  INSERT INTO executed_trades (game_id, team_a_id, team_b_id)
  VALUES (p_game_id, p_team_a_id, p_team_b_id) RETURNING id INTO v_trade_id;
  FOR v_asset IN SELECT * FROM jsonb_array_elements(p_assets) LOOP
    v_type := v_asset->>'asset_type';
    v_id := (v_asset->>'asset_id')::UUID;
    v_from := (v_asset->>'from_team_id')::UUID;
    v_to := CASE WHEN v_from = p_team_a_id THEN p_team_b_id ELSE p_team_a_id END;
    IF v_from NOT IN (p_team_a_id, p_team_b_id) OR v_type NOT IN ('player', 'pick') THEN
      RAISE EXCEPTION 'Asset does not belong to this trade';
    END IF;
    IF v_type = 'player' THEN
      SELECT * INTO v_state FROM game_player_states
      WHERE game_id = p_game_id AND player_id = v_id FOR UPDATE;
      IF NOT FOUND OR v_state.team_id IS DISTINCT FROM v_from THEN
        RAISE EXCEPTION 'Player ownership is stale or invalid';
      END IF;
      SELECT count(*) INTO v_contract_count FROM contracts
      WHERE game_id = p_game_id AND player_id = v_id;
      IF v_contract_count = 0 AND NOT EXISTS (
        SELECT 1 FROM game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = v_id
      ) THEN
        RAISE EXCEPTION 'Player contract is missing';
      END IF;
      UPDATE game_player_states SET team_id = v_to, updated_at = now() WHERE id = v_state.id;
      IF v_contract_count > 0 THEN
        FOR v_contract IN SELECT * FROM contracts
          WHERE game_id = p_game_id AND player_id = v_id FOR UPDATE LOOP
          IF v_contract.team_id IS DISTINCT FROM v_from THEN
            RAISE EXCEPTION 'Player contract ownership is stale or invalid';
          END IF;
        END LOOP;
        UPDATE contracts SET team_id = v_to, updated_at = now()
        WHERE game_id = p_game_id AND player_id = v_id AND team_id = v_from;
        GET DIAGNOSTICS v_updated_count = ROW_COUNT;
        IF v_updated_count <> v_contract_count THEN
          RAISE EXCEPTION 'Player contract transfer was incomplete';
        END IF;
      END IF;
      v_metadata := jsonb_build_object('player_id', v_id);
    ELSE
      SELECT * INTO v_pick FROM game_pick_inventory
      WHERE game_id = p_game_id AND id = v_id FOR UPDATE;
      IF NOT FOUND OR v_pick.owner_team_id IS DISTINCT FROM v_from OR NOT v_pick.is_transferable THEN
        RAISE EXCEPTION 'Draft pick ownership is stale or invalid';
      END IF;
      SELECT jsonb_build_object('pick_id', p.id, 'draft_year', p.draft_year,
        'draft_round', p.draft_round, 'protection', p.protection,
        'original_team_id', p.original_team_id)
      INTO v_metadata FROM draft_picks p WHERE p.id = v_pick.draft_pick_id;
      UPDATE game_pick_inventory SET owner_team_id = v_to, updated_at = now() WHERE id = v_pick.id;
    END IF;
    INSERT INTO trade_asset_snapshots (executed_trade_id, asset_type, asset_id, from_team_id, to_team_id, metadata)
    VALUES (v_trade_id, v_type, v_id, v_from, v_to, coalesce(v_metadata, '{}'::jsonb));
  END LOOP;
  RETURN v_trade_id;
END;
$$;
REVOKE ALL ON FUNCTION execute_trade_transactional(UUID, UUID, UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION execute_trade_transactional(UUID, UUID, UUID, JSONB) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 024.

-- Canonical schema mirror for migration 025. Keep byte-identical below.
BEGIN;

ALTER TABLE public.free_agency_pending_offers
  DROP CONSTRAINT IF EXISTS free_agency_pending_offers_status_check;
ALTER TABLE public.free_agency_pending_offers
  ADD COLUMN resolved_at TIMESTAMPTZ,
  ADD COLUMN resolved_date DATE,
  ADD COLUMN resolution_reason TEXT,
  ADD COLUMN resolved_contract_id UUID,
  ADD CONSTRAINT free_agency_pending_offers_status_check
    CHECK (status IN ('pending', 'accepted', 'rejected')),
  ADD CONSTRAINT free_agency_pending_offers_resolution_state_check CHECK (
    (status = 'pending' AND resolved_at IS NULL AND resolved_date IS NULL
      AND resolution_reason IS NULL AND resolved_contract_id IS NULL)
    OR (status = 'accepted' AND resolved_at IS NOT NULL AND resolved_date IS NOT NULL
      AND resolution_reason IS NOT DISTINCT FROM 'selected_offer_accepted' AND resolved_contract_id IS NOT NULL)
    OR (status = 'rejected' AND resolved_at IS NOT NULL AND resolved_date IS NOT NULL
      AND resolution_reason IS NOT DISTINCT FROM 'another_offer_accepted' AND resolved_contract_id IS NULL)
  );

ALTER TABLE public.game_runtime_contracts ADD COLUMN source_offer_id UUID;
CREATE UNIQUE INDEX game_runtime_contracts_id_game_player_unique
  ON public.game_runtime_contracts(id, game_id, player_id);
CREATE UNIQUE INDEX free_agency_pending_offers_id_game_player_unique
  ON public.free_agency_pending_offers(id, game_id, player_id);
ALTER TABLE public.game_runtime_contracts
  ADD CONSTRAINT game_runtime_contracts_source_offer_game_player_fkey
    FOREIGN KEY (source_offer_id, game_id, player_id)
    REFERENCES public.free_agency_pending_offers(id, game_id, player_id) ON DELETE RESTRICT;
ALTER TABLE public.free_agency_pending_offers
  ADD CONSTRAINT free_agency_pending_offers_resolved_contract_game_player_fkey
    FOREIGN KEY (resolved_contract_id, game_id, player_id)
    REFERENCES public.game_runtime_contracts(id, game_id, player_id) ON DELETE RESTRICT;

CREATE OR REPLACE FUNCTION public.get_free_agency_financial_context(
  p_game_id UUID,
  p_player_id UUID
)
RETURNS TABLE (
  selected_team_id UUID,
  season_year INTEGER,
  simulation_date DATE,
  salary_cap BIGINT,
  payroll BIGINT,
  cap_room BIGINT,
  roster_count INTEGER,
  service_years INTEGER,
  minimum_salary BIGINT,
  maximum_salary BIGINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_payroll NUMERIC := 0;
BEGIN
  SELECT g.* INTO v_game
  FROM public.games g
  WHERE g.id = p_game_id
    AND g.user_id = auth.uid()
    AND g.status = 'active'
    AND g.season_era_id = 'modern'
    AND g.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;

  SELECT p.* INTO v_player FROM public.players p
  WHERE p.id = p_player_id AND p.is_active;
  IF NOT FOUND OR v_player.years_of_experience IS NULL
     OR v_player.years_of_experience NOT BETWEEN 0 AND 99 THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  IF v_game.season_year <> 2026 THEN
    RAISE EXCEPTION 'Verified minimum salary schedule unavailable for game season';
  END IF;

  -- Keep verified minimums/cap projection aligned with MinimumSalarySchedule and nba-rules.
  service_years := LEAST(v_player.years_of_experience, 10);
  minimum_salary := (ARRAY[
    1357763, 2185116, 2449421, 2537526, 2625627, 2845883,
    3066143, 3286399, 3506659, 3524115, 3876529
  ]::BIGINT[])[service_years + 1];
  salary_cap := round(140588000 * power(1.1, GREATEST(0, v_game.season_year - 2024)))::BIGINT;
  maximum_salary := floor(
    salary_cap * CASE WHEN service_years <= 6 THEN 0.25 WHEN service_years <= 9 THEN 0.30 ELSE 0.35 END
  )::BIGINT;

  IF EXISTS (
    SELECT 1
    FROM public.game_player_states s
    LEFT JOIN public.game_runtime_contracts r
      ON r.game_id = s.game_id AND r.player_id = s.player_id
    LEFT JOIN public.game_contract_identities i
      ON i.game_id = s.game_id AND i.player_id = s.player_id
    LEFT JOIN public.game_contract_agreements a
      ON a.game_id = s.game_id AND a.player_id = s.player_id
    LEFT JOIN public.game_contract_seasons cs
      ON cs.game_id = a.game_id AND cs.agreement_id = a.id
      AND cs.start_year = v_game.season_year
    WHERE s.game_id = p_game_id
      AND s.team_id = v_game.selected_team_id
      AND r.id IS NULL
      AND (
        (i.player_id IS NOT NULL AND i.cap_treatment = 'standard-cap-and-matching'
          AND (a.id IS NULL OR a.cap_treatment <> 'standard-cap-and-matching'
            OR cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (a.id IS NOT NULL AND a.cap_treatment = 'standard-cap-and-matching'
          AND (cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (i.player_id IS NULL AND a.id IS NULL AND NOT EXISTS (
          SELECT 1 FROM public.contracts c
          WHERE c.game_id = s.game_id AND c.player_id = s.player_id
        ))
      )
  ) THEN
    RAISE EXCEPTION 'Canonical current-season standard salary context is incomplete';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.contracts c
    JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    WHERE c.game_id = p_game_id AND s.team_id = v_game.selected_team_id
      AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
        WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
        WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
        WHERE r.game_id = c.game_id AND r.player_id = c.player_id)
      AND (
        (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) IS NULL
        OR (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) < 0
      )
  ) THEN
    RAISE EXCEPTION 'Legacy current-season salary context is incomplete';
  END IF;

  SELECT COALESCE(sum(cs.salary_amount), 0) INTO v_payroll
  FROM public.game_contract_agreements a
  JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id
    AND cs.start_year = v_game.season_year
  JOIN public.game_player_states s ON s.game_id = a.game_id AND s.player_id = a.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE a.game_id = p_game_id
    AND a.cap_treatment = 'standard-cap-and-matching'
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = a.game_id AND r.player_id = a.player_id);

  SELECT v_payroll + COALESCE(sum(r.annual_salary), 0) INTO v_payroll
  FROM public.game_runtime_contracts r
  JOIN public.game_player_states s ON s.game_id = r.game_id AND s.player_id = r.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE r.game_id = p_game_id
    AND r.start_year <= v_game.season_year AND r.end_year >= v_game.season_year;

  SELECT v_payroll + COALESCE(sum(
    CASE v_game.season_year - c.start_year
      WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
      WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE 0 END
  ), 0) INTO v_payroll
  FROM public.contracts c
  JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE c.game_id = p_game_id
    AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
      WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
      WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = c.game_id AND r.player_id = c.player_id);

  IF v_payroll < 0 OR v_payroll > 9007199254740991 THEN
    RAISE EXCEPTION 'Current payroll is outside supported safe integer range';
  END IF;
  SELECT count(*)::INTEGER INTO roster_count
  FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.team_id = v_game.selected_team_id AND s.is_active;

  selected_team_id := v_game.selected_team_id;
  season_year := v_game.season_year;
  simulation_date := v_game.simulation_date;
  payroll := v_payroll::BIGINT;
  cap_room := GREATEST(0, salary_cap - payroll);
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_financial_context(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.submit_free_agency_offer(
  p_game_id UUID, p_player_id UUID, p_request_id UUID, p_season TEXT,
  p_annual_salary BIGINT, p_years INTEGER
) RETURNS public.free_agency_pending_offers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_state public.game_player_states%ROWTYPE;
  v_existing public.free_agency_pending_offers%ROWTYPE;
  v_offer public.free_agency_pending_offers%ROWTYPE;
  v_financial RECORD;
BEGIN
  IF auth.uid() IS NULL OR auth.role() <> 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_request_id IS NULL OR p_player_id IS NULL OR p_game_id IS NULL
     OR p_annual_salary IS NULL OR p_annual_salary <= 0 OR p_annual_salary > 9007199254740991
     OR p_years IS NULL OR p_years NOT BETWEEN 1 AND 5
     OR p_season IS NULL OR p_season !~ '^\d{4}-\d{2}$'
     OR split_part(p_season, '-', 2)::INTEGER <> (split_part(p_season, '-', 1)::INTEGER + 1) % 100 THEN
    RAISE EXCEPTION 'Invalid offer terms';
  END IF;

  SELECT g.* INTO v_game FROM public.games g
  WHERE g.id = p_game_id AND g.user_id = auth.uid()
    AND g.status = 'active' AND g.season_era_id = 'modern' AND g.deleted_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active game required'; END IF;

  SELECT o.* INTO v_existing FROM public.free_agency_pending_offers o
  WHERE o.owner_id = auth.uid() AND o.game_id = p_game_id AND o.request_id = p_request_id
  FOR UPDATE;
  IF FOUND THEN
    IF (v_existing.player_id, v_existing.team_id, v_existing.season, v_existing.annual_salary, v_existing.years)
       IS DISTINCT FROM (p_player_id, v_game.selected_team_id, p_season, p_annual_salary, p_years) THEN
      RAISE EXCEPTION 'Idempotency key reused with changed offer payload';
    END IF;
    IF v_existing.status <> 'pending' THEN RAISE EXCEPTION 'Offer request has already been resolved'; END IF;
    RETURN v_existing;
  END IF;

  SELECT p.* INTO v_player FROM public.players p WHERE p.id = p_player_id AND p.is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Explicitly enrolled active teamless player required'; END IF;
  SELECT s.* INTO v_state FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.player_id = p_player_id FOR UPDATE;
  IF NOT FOUND OR NOT v_state.is_active OR v_state.team_id IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM public.free_agency_availability_enrollments e
       WHERE e.game_id = p_game_id AND e.player_id = p_player_id
         AND e.evidence_kind = 'simulation-bootstrap-enrollment')
     OR EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = p_player_id)
     OR EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = p_player_id)
     OR EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = p_player_id) THEN
    RAISE EXCEPTION 'Explicitly enrolled active teamless player without a game agreement required';
  END IF;

  SELECT f.* INTO v_financial
  FROM public.get_free_agency_financial_context(p_game_id, p_player_id) f;
  IF NOT FOUND THEN RAISE EXCEPTION 'Authoritative financial context unavailable'; END IF;
  IF p_season <> format('%s-%s', v_financial.season_year, right((v_financial.season_year + 1)::TEXT, 2))
     OR p_season <> '2026-27' THEN
    RAISE EXCEPTION 'Offer season must match the supported game financial season';
  END IF;
  IF p_annual_salary < v_financial.minimum_salary OR p_annual_salary > v_financial.maximum_salary THEN
    RAISE EXCEPTION 'Salary outside verified minimum and maximum';
  END IF;
  IF v_financial.roster_count + 1 > 15 THEN RAISE EXCEPTION 'Roster maximum reached'; END IF;
  IF p_annual_salary > v_financial.cap_room AND p_annual_salary <> v_financial.minimum_salary THEN
    RAISE EXCEPTION 'Offer exceeds cap room';
  END IF;

  INSERT INTO public.free_agency_pending_offers(request_id, owner_id, game_id, player_id, team_id,
    season, annual_salary, years, due_date)
  VALUES (p_request_id, auth.uid(), p_game_id, p_player_id, v_financial.selected_team_id,
    p_season, p_annual_salary, p_years, v_financial.simulation_date + 1)
  RETURNING * INTO v_offer;
  RETURN v_offer;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER)
  TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 025.

-- Canonical schema mirror for migration 026. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION public.resolve_free_agency_offer(
  p_game_id UUID,
  p_offer_id UUID
)
RETURNS public.free_agency_pending_offers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_offer public.free_agency_pending_offers%ROWTYPE;
  v_competitor public.free_agency_pending_offers%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_state public.game_player_states%ROWTYPE;
  v_financial RECORD;
  v_runtime_contract_id UUID;
  v_resolved_at TIMESTAMPTZ;
  v_updated_count INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authenticated game owner required'; END IF;

  -- Match trade/submission lock order: serialize at the game before player/offer rows.
  SELECT g.* INTO v_game FROM public.games g
  WHERE g.id = p_game_id AND g.user_id = auth.uid()
    AND g.status = 'active' AND g.season_era_id = 'modern' AND g.deleted_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;

  SELECT o.* INTO v_offer FROM public.free_agency_pending_offers o
  WHERE o.id = p_offer_id AND o.game_id = p_game_id AND o.owner_id = auth.uid()
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game offer not found'; END IF;

  IF v_offer.status = 'accepted' THEN
    IF v_offer.resolved_contract_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.id = v_offer.resolved_contract_id AND r.game_id = p_game_id
        AND r.player_id = v_offer.player_id AND r.source_offer_id = v_offer.id
    ) THEN
      RAISE EXCEPTION 'Accepted offer resolution record is inconsistent';
    END IF;
    RETURN v_offer;
  ELSIF v_offer.status = 'rejected' THEN
    IF v_offer.resolved_at IS NULL OR v_offer.resolved_date IS NULL
       OR v_offer.resolution_reason <> 'another_offer_accepted' THEN
      RAISE EXCEPTION 'Rejected offer resolution record is inconsistent';
    END IF;
    RETURN v_offer;
  ELSIF v_offer.status <> 'pending' THEN
    RAISE EXCEPTION 'Offer status is not resolvable';
  END IF;

  IF v_game.simulation_date < v_offer.due_date THEN
    RAISE EXCEPTION 'Offer is not due';
  END IF;
  IF v_offer.team_id IS DISTINCT FROM v_game.selected_team_id THEN
    RAISE EXCEPTION 'Offer team does not match the selected game team';
  END IF;
  IF v_offer.season <> format('%s-%s', v_game.season_year, right((v_game.season_year + 1)::TEXT, 2))
     OR v_offer.season <> '2026-27' THEN
    RAISE EXCEPTION 'Offer season must match the supported game financial season';
  END IF;
  IF v_offer.annual_salary <= 0 OR v_offer.annual_salary > 9007199254740991
     OR v_offer.years NOT BETWEEN 1 AND 5 THEN
    RAISE EXCEPTION 'Stored offer terms are outside supported bounds';
  END IF;

  SELECT p.* INTO v_player FROM public.players p
  WHERE p.id = v_offer.player_id AND p.is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active explicitly enrolled player required'; END IF;
  SELECT s.* INTO v_state FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.player_id = v_offer.player_id
  FOR UPDATE;
  IF NOT FOUND OR NOT v_state.is_active OR v_state.team_id IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM public.free_agency_availability_enrollments e
       WHERE e.game_id = p_game_id AND e.player_id = v_offer.player_id
         AND e.evidence_kind = 'simulation-bootstrap-enrollment')
     OR EXISTS (SELECT 1 FROM public.contracts c
       WHERE c.game_id = p_game_id AND c.player_id = v_offer.player_id)
     OR EXISTS (SELECT 1 FROM public.game_contract_agreements a
       WHERE a.game_id = p_game_id AND a.player_id = v_offer.player_id)
     OR EXISTS (SELECT 1 FROM public.game_runtime_contracts r
       WHERE r.game_id = p_game_id AND r.player_id = v_offer.player_id) THEN
    RAISE EXCEPTION 'Explicitly enrolled active teamless player without an agreement required';
  END IF;

  SELECT f.* INTO v_financial
  FROM public.get_free_agency_financial_context(p_game_id, v_offer.player_id) f;
  IF NOT FOUND THEN RAISE EXCEPTION 'Authoritative financial context unavailable'; END IF;
  IF v_offer.annual_salary < v_financial.minimum_salary
     OR v_offer.annual_salary > v_financial.maximum_salary THEN
    RAISE EXCEPTION 'Salary outside verified minimum and maximum';
  END IF;
  IF v_financial.roster_count + 1 > 15 THEN RAISE EXCEPTION 'Roster maximum reached'; END IF;
  IF v_offer.annual_salary > v_financial.cap_room
     AND v_offer.annual_salary <> v_financial.minimum_salary THEN
    RAISE EXCEPTION 'Offer exceeds cap room';
  END IF;

  v_resolved_at := clock_timestamp();
  INSERT INTO public.game_runtime_contracts(
    game_id, player_id, origin_kind, start_year, end_year, annual_salary,
    is_player_option, is_team_option, is_guaranteed, source_offer_id
  ) VALUES (
    p_game_id, v_offer.player_id, 'simulated-agreement', v_financial.season_year,
    v_financial.season_year + v_offer.years - 1, v_offer.annual_salary,
    false, false, NULL, v_offer.id
  ) RETURNING id INTO v_runtime_contract_id;

  UPDATE public.game_player_states s
  SET team_id = v_financial.selected_team_id, updated_at = now()
  WHERE s.game_id = p_game_id AND s.player_id = v_offer.player_id
    AND s.team_id IS NULL AND s.is_active;
  GET DIAGNOSTICS v_updated_count = ROW_COUNT;
  IF v_updated_count <> 1 THEN RAISE EXCEPTION 'Roster assignment changed during offer resolution'; END IF;

  FOR v_competitor IN
    SELECT o.* FROM public.free_agency_pending_offers o
    WHERE o.game_id = p_game_id AND o.player_id = v_offer.player_id AND o.status = 'pending'
    ORDER BY o.id FOR UPDATE
  LOOP
    IF v_competitor.id = v_offer.id THEN
      UPDATE public.free_agency_pending_offers o
      SET status = 'accepted', resolved_at = v_resolved_at,
          resolved_date = v_game.simulation_date,
          resolution_reason = 'selected_offer_accepted',
          resolved_contract_id = v_runtime_contract_id
      WHERE o.id = v_competitor.id
      RETURNING o.* INTO v_offer;
    ELSE
      UPDATE public.free_agency_pending_offers o
      SET status = 'rejected', resolved_at = v_resolved_at,
          resolved_date = v_game.simulation_date,
          resolution_reason = 'another_offer_accepted',
          resolved_contract_id = NULL
      WHERE o.id = v_competitor.id;
    END IF;
  END LOOP;

  IF v_offer.status <> 'accepted' OR v_offer.resolved_contract_id IS DISTINCT FROM v_runtime_contract_id THEN
    RAISE EXCEPTION 'Offer competitors were not terminalized consistently';
  END IF;
  RETURN v_offer;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_free_agency_offer(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 026.

-- Canonical schema mirror for migration 027. Keep byte-identical below.
BEGIN;

-- Private overload: human submission and AI resolution share the same payroll rules.
CREATE FUNCTION public.get_free_agency_financial_context(
  p_game_id UUID, p_player_id UUID, p_team_id UUID
) RETURNS TABLE (
  selected_team_id UUID, season_year INTEGER, simulation_date DATE, salary_cap BIGINT,
  payroll BIGINT, cap_room BIGINT, roster_count INTEGER, service_years INTEGER,
  minimum_salary BIGINT, maximum_salary BIGINT
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_payroll NUMERIC := 0;
BEGIN
  SELECT g.* INTO v_game FROM public.games g
  WHERE g.id = p_game_id AND g.user_id = auth.uid() AND g.status = 'active'
    AND g.season_era_id = 'modern' AND g.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  IF p_team_id IS NULL OR NOT (
    p_team_id = v_game.selected_team_id
    OR EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
    OR EXISTS (SELECT 1 FROM public.league_standings s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
  ) THEN RAISE EXCEPTION 'Team does not participate in this game'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;
  -- This is only a local record; the save's selected team is never changed.
  v_game.selected_team_id := p_team_id;
  SELECT p.* INTO v_player FROM public.players p WHERE p.id = p_player_id AND p.is_active;
  IF NOT FOUND OR v_player.years_of_experience IS NULL
     OR v_player.years_of_experience NOT BETWEEN 0 AND 99 THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  IF v_game.season_year <> 2026 THEN
    RAISE EXCEPTION 'Verified minimum salary schedule unavailable for game season';
  END IF;
  -- Verified schedules and cap projection match MinimumSalarySchedule and nba-rules.
  service_years := LEAST(v_player.years_of_experience, 10);
  minimum_salary := (ARRAY[
    1357763, 2185116, 2449421, 2537526, 2625627, 2845883,
    3066143, 3286399, 3506659, 3524115, 3876529
  ]::BIGINT[])[service_years + 1];
  salary_cap := round(140588000 * power(1.1, GREATEST(0, v_game.season_year - 2024)))::BIGINT;
  maximum_salary := floor(salary_cap * CASE WHEN service_years <= 6 THEN 0.25
    WHEN service_years <= 9 THEN 0.30 ELSE 0.35 END)::BIGINT;

  IF EXISTS (
    SELECT 1 FROM public.game_player_states s
    LEFT JOIN public.game_runtime_contracts r ON r.game_id = s.game_id AND r.player_id = s.player_id
    LEFT JOIN public.game_contract_identities i ON i.game_id = s.game_id AND i.player_id = s.player_id
    LEFT JOIN public.game_contract_agreements a ON a.game_id = s.game_id AND a.player_id = s.player_id
    LEFT JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id
      AND cs.start_year = v_game.season_year
    WHERE s.game_id = p_game_id AND s.team_id = v_game.selected_team_id AND r.id IS NULL
      AND (
        (i.player_id IS NOT NULL AND i.cap_treatment = 'standard-cap-and-matching'
          AND (a.id IS NULL OR a.cap_treatment <> 'standard-cap-and-matching'
            OR cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (a.id IS NOT NULL AND a.cap_treatment = 'standard-cap-and-matching'
          AND (cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (i.player_id IS NULL AND a.id IS NULL AND NOT EXISTS (
          SELECT 1 FROM public.contracts c WHERE c.game_id = s.game_id AND c.player_id = s.player_id
        ))
      )
  ) THEN RAISE EXCEPTION 'Canonical current-season standard salary context is incomplete'; END IF;

  IF EXISTS (
    SELECT 1 FROM public.contracts c
    JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    WHERE c.game_id = p_game_id AND s.team_id = v_game.selected_team_id
      AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
        WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
        WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
        WHERE r.game_id = c.game_id AND r.player_id = c.player_id)
      AND (
        (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) IS NULL
        OR (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) < 0
      )
  ) THEN RAISE EXCEPTION 'Legacy current-season salary context is incomplete'; END IF;

  SELECT COALESCE(sum(cs.salary_amount), 0) INTO v_payroll
  FROM public.game_contract_agreements a
  JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id
    AND cs.start_year = v_game.season_year
  JOIN public.game_player_states s ON s.game_id = a.game_id AND s.player_id = a.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE a.game_id = p_game_id AND a.cap_treatment = 'standard-cap-and-matching'
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = a.game_id AND r.player_id = a.player_id);

  SELECT v_payroll + COALESCE(sum(r.annual_salary), 0) INTO v_payroll
  FROM public.game_runtime_contracts r
  JOIN public.game_player_states s ON s.game_id = r.game_id AND s.player_id = r.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE r.game_id = p_game_id AND r.start_year <= v_game.season_year AND r.end_year >= v_game.season_year;

  SELECT v_payroll + COALESCE(sum(
    CASE v_game.season_year - c.start_year
      WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
      WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE 0 END
  ), 0) INTO v_payroll
  FROM public.contracts c
  JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE c.game_id = p_game_id AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
      WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
      WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = c.game_id AND r.player_id = c.player_id);
  IF v_payroll < 0 OR v_payroll > 9007199254740991 THEN
    RAISE EXCEPTION 'Current payroll is outside supported safe integer range';
  END IF;
  SELECT count(*)::INTEGER INTO roster_count FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.team_id = v_game.selected_team_id AND s.is_active;
  selected_team_id := v_game.selected_team_id;
  season_year := v_game.season_year;
  simulation_date := v_game.simulation_date;
  payroll := v_payroll::BIGINT;
  cap_room := GREATEST(0, salary_cap - payroll);
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_financial_context(UUID, UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

-- Preserve the two-argument contract used by the selected-team submission API.
CREATE OR REPLACE FUNCTION public.get_free_agency_financial_context(p_game_id UUID, p_player_id UUID)
RETURNS TABLE (
  selected_team_id UUID, season_year INTEGER, simulation_date DATE, salary_cap BIGINT,
  payroll BIGINT, cap_room BIGINT, roster_count INTEGER, service_years INTEGER,
  minimum_salary BIGINT, maximum_salary BIGINT
)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT f.* FROM public.get_free_agency_financial_context(p_game_id, p_player_id,
    (SELECT g.selected_team_id FROM public.games g WHERE g.id = p_game_id)) f;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_financial_context(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 027.

-- Canonical schema mirror for migration 028. Keep byte-identical below.
BEGIN;

ALTER TABLE public.free_agency_pending_offers
  ADD COLUMN offer_origin TEXT NOT NULL DEFAULT 'human' CHECK (offer_origin IN ('human', 'ai')),
  ADD COLUMN ai_decision_date DATE,
  ADD COLUMN resolution_detail TEXT,
  ADD CONSTRAINT free_agency_offer_origin_date_check
    CHECK ((offer_origin = 'ai') = (ai_decision_date IS NOT NULL)),
  DROP CONSTRAINT free_agency_pending_offers_resolution_state_check;
ALTER TABLE public.free_agency_pending_offers
  ADD CONSTRAINT free_agency_pending_offers_resolution_state_check CHECK (
    (status = 'pending' AND resolved_at IS NULL AND resolved_date IS NULL
      AND resolution_reason IS NULL AND resolved_contract_id IS NULL)
    OR (status = 'accepted' AND resolved_at IS NOT NULL AND resolved_date IS NOT NULL
      AND resolution_reason IS NOT DISTINCT FROM 'selected_offer_accepted' AND resolved_contract_id IS NOT NULL)
    OR (status = 'rejected' AND resolved_at IS NOT NULL AND resolved_date IS NOT NULL
      AND resolution_reason IS NOT NULL AND resolution_reason IN ('another_offer_accepted', 'offer_no_longer_legal')
      AND resolved_contract_id IS NULL)
  ),
  ADD CONSTRAINT free_agency_offer_resolution_detail_check CHECK (
    (resolution_reason IS NOT DISTINCT FROM 'offer_no_longer_legal') = (resolution_detail IS NOT NULL)
    AND (resolution_detail IS NULL OR length(btrim(resolution_detail)) > 0)
  );
CREATE UNIQUE INDEX free_agency_one_ai_offer_per_team_day
  ON public.free_agency_pending_offers(game_id, team_id, ai_decision_date) WHERE offer_origin = 'ai';

-- Ranking and signing call this same authoritative evaluator under the game lock.
CREATE FUNCTION public.assess_free_agency_offer(p_game_id UUID, p_offer_id UUID)
RETURNS TABLE (rejection_reason TEXT, score NUMERIC)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; o public.free_agency_pending_offers%ROWTYPE;
  f RECORD; quality INTEGER;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  SELECT * INTO o FROM public.free_agency_pending_offers
  WHERE game_id = p_game_id AND id = p_offer_id AND owner_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game offer not found'; END IF;
  score := 0;
  IF o.status <> 'pending' THEN rejection_reason := 'Offer is not pending';
  ELSIF g.simulation_date < o.due_date THEN rejection_reason := 'Offer is not due';
  ELSIF o.offer_origin = 'human' AND o.team_id IS DISTINCT FROM g.selected_team_id THEN
    rejection_reason := 'Offer team does not match the selected game team';
  ELSIF o.offer_origin = 'ai' AND (o.team_id = g.selected_team_id OR NOT (
    EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id = o.team_id)
    OR EXISTS (SELECT 1 FROM public.league_standings s WHERE s.game_id = p_game_id AND s.team_id = o.team_id)
  )) THEN rejection_reason := 'AI team does not participate in this game';
  ELSIF o.season <> format('%s-%s', g.season_year, right((g.season_year + 1)::TEXT, 2))
    OR o.season <> '2026-27' THEN rejection_reason := 'Offer season must match the supported game financial season';
  ELSIF o.annual_salary <= 0 OR o.annual_salary > 9007199254740991 OR o.years NOT BETWEEN 1 AND 5 THEN
    rejection_reason := 'Stored offer terms are outside supported bounds';
  ELSIF NOT EXISTS (SELECT 1 FROM public.players p WHERE p.id = o.player_id AND p.is_active) THEN
    rejection_reason := 'Active explicitly enrolled player required';
  ELSIF NOT EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id
      AND s.player_id = o.player_id AND s.is_active AND s.team_id IS NULL)
    OR NOT EXISTS (SELECT 1 FROM public.free_agency_availability_enrollments e
      WHERE e.game_id = p_game_id AND e.player_id = o.player_id AND e.evidence_kind = 'simulation-bootstrap-enrollment')
    OR EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = o.player_id)
    OR EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = o.player_id)
    OR EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = o.player_id) THEN
    rejection_reason := 'Explicitly enrolled active teamless player without an agreement required';
  END IF;
  IF rejection_reason IS NOT NULL THEN RETURN NEXT; RETURN; END IF;

  -- Missing financial evidence is an integrity error, never a zero-payroll assumption.
  SELECT * INTO STRICT f FROM public.get_free_agency_financial_context(p_game_id, o.player_id, o.team_id);
  IF o.annual_salary < f.minimum_salary OR o.annual_salary > f.maximum_salary THEN
    rejection_reason := 'Salary outside verified minimum and maximum';
  ELSIF f.roster_count + 1 > 15 THEN rejection_reason := 'Roster maximum reached';
  ELSIF o.annual_salary > f.cap_room AND o.annual_salary <> f.minimum_salary THEN
    rejection_reason := 'Offer exceeds cap room';
  ELSE
    SELECT LEAST(100, GREATEST(0, base_rating)) INTO quality FROM public.teams WHERE id = o.team_id;
    -- Same 60/25/15 simulation weights as evaluateFreeAgencyOffer. Duration is not scored in v1.
    score := (o.annual_salary - f.minimum_salary)::NUMERIC / GREATEST(f.minimum_salary, f.maximum_salary) * 60
      + GREATEST(0, 15 - f.roster_count)::NUMERIC / 15 * 25 + quality::NUMERIC / 100 * 15;
  END IF;
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.assess_free_agency_offer(UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.resolve_free_agency_offer(p_game_id UUID, p_offer_id UUID)
RETURNS public.free_agency_pending_offers
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; o public.free_agency_pending_offers%ROWTYPE;
  assessment RECORD; contract_id UUID; resolved_time TIMESTAMPTZ := clock_timestamp(); updated_count INTEGER;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  SELECT * INTO o FROM public.free_agency_pending_offers
  WHERE id = p_offer_id AND game_id = p_game_id AND owner_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game offer not found'; END IF;
  IF o.status = 'accepted' THEN
    IF NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.id = o.resolved_contract_id
      AND r.game_id = p_game_id AND r.player_id = o.player_id AND r.source_offer_id = o.id) THEN
      RAISE EXCEPTION 'Accepted offer resolution record is inconsistent';
    END IF;
    RETURN o;
  ELSIF o.status = 'rejected' THEN RETURN o;
  END IF;
  PERFORM 1 FROM public.game_player_states WHERE game_id = p_game_id AND player_id = o.player_id FOR UPDATE;
  SELECT * INTO STRICT assessment FROM public.assess_free_agency_offer(p_game_id, p_offer_id);
  IF assessment.rejection_reason IS NOT NULL THEN RAISE EXCEPTION '%', assessment.rejection_reason; END IF;

  INSERT INTO public.game_runtime_contracts(game_id, player_id, origin_kind, start_year, end_year,
    annual_salary, is_player_option, is_team_option, is_guaranteed, source_offer_id)
  VALUES (p_game_id, o.player_id, 'simulated-agreement', g.season_year, g.season_year + o.years - 1,
    o.annual_salary, false, false, NULL, o.id) RETURNING id INTO contract_id;
  UPDATE public.game_player_states SET team_id = o.team_id, updated_at = now()
  WHERE game_id = p_game_id AND player_id = o.player_id AND team_id IS NULL AND is_active;
  GET DIAGNOSTICS updated_count = ROW_COUNT;
  IF updated_count <> 1 THEN RAISE EXCEPTION 'Roster assignment changed during offer resolution'; END IF;
  UPDATE public.free_agency_pending_offers SET status = 'accepted', resolved_at = resolved_time,
    resolved_date = g.simulation_date, resolution_reason = 'selected_offer_accepted', resolved_contract_id = contract_id
  WHERE id = p_offer_id RETURNING * INTO o;
  UPDATE public.free_agency_pending_offers SET status = 'rejected', resolved_at = resolved_time,
    resolved_date = g.simulation_date, resolution_reason = 'another_offer_accepted'
  WHERE game_id = p_game_id AND player_id = o.player_id AND status = 'pending';
  RETURN o;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_free_agency_offer(UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 028.

-- Canonical schema mirror for migration 029. Keep byte-identical below.
BEGIN;

CREATE FUNCTION public.generate_ai_free_agency_offers(p_game_id UUID) RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; team UUID; player UUID; f RECORD;
  salary BIGINT; offer_id UUID; inserted INTEGER; total INTEGER := 0;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  FOR team IN
    SELECT s.team_id FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id IS NOT NULL
    UNION SELECT s.team_id FROM public.league_standings s WHERE s.game_id = p_game_id ORDER BY team_id
  LOOP
    IF team = g.selected_team_id OR EXISTS (SELECT 1 FROM public.free_agency_pending_offers o
      WHERE o.game_id = p_game_id AND o.team_id = team AND o.offer_origin = 'ai'
        AND o.ai_decision_date = g.simulation_date) THEN CONTINUE; END IF;
    -- No player rating exists in persistence: v1 deliberately uses stable player identity.
    FOR player IN
      SELECT e.player_id FROM public.free_agency_availability_enrollments e
      JOIN public.game_player_states s ON s.game_id = e.game_id AND s.player_id = e.player_id
      JOIN public.players p ON p.id = e.player_id
      WHERE e.game_id = p_game_id AND s.team_id IS NULL AND s.is_active AND p.is_active
        AND p.years_of_experience BETWEEN 0 AND 99 AND e.evidence_kind = 'simulation-bootstrap-enrollment'
        AND NOT EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = e.player_id)
        AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = e.player_id)
        AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = e.player_id)
        AND NOT EXISTS (SELECT 1 FROM public.free_agency_pending_offers o WHERE o.game_id = p_game_id
          AND o.player_id = e.player_id AND o.team_id = team AND o.status = 'pending')
      ORDER BY e.player_id
    LOOP
      SELECT * INTO STRICT f FROM public.get_free_agency_financial_context(p_game_id, player, team);
      IF f.roster_count >= 15 THEN EXIT; END IF;
      salary := CASE WHEN f.cap_room >= floor(f.minimum_salary * 1.10)
        THEN LEAST(f.maximum_salary, floor(f.minimum_salary * 1.10)::BIGINT) ELSE f.minimum_salary END;
      offer_id := md5('free-agency-ai-v1:' || p_game_id::TEXT || ':' || g.simulation_date::TEXT || ':' || team::TEXT)::UUID;
      INSERT INTO public.free_agency_pending_offers(id, request_id, owner_id, game_id, player_id, team_id,
        season, annual_salary, years, due_date, offer_origin, ai_decision_date)
      VALUES (offer_id, gen_random_uuid(), g.user_id, p_game_id, player, team,
        format('%s-%s', g.season_year, right((g.season_year + 1)::TEXT, 2)), salary, 1,
        g.simulation_date + 1, 'ai', g.simulation_date)
      ON CONFLICT (game_id, team_id, ai_decision_date) WHERE offer_origin = 'ai' DO NOTHING;
      GET DIAGNOSTICS inserted = ROW_COUNT;
      total := total + inserted;
      EXIT;
    END LOOP;
  END LOOP;
  RETURN total;
END;
$$;
REVOKE ALL ON FUNCTION public.generate_ai_free_agency_offers(UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.resolve_due_free_agency_market(p_game_id UUID) RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; player UUID; o public.free_agency_pending_offers%ROWTYPE;
  assessment RECORD; winner UUID; winner_team UUID; best NUMERIC; total INTEGER := 0;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  -- Older due groups first, then player identity. Later groups see updated cap/roster.
  FOR player IN SELECT player_id FROM public.free_agency_pending_offers
    WHERE game_id = p_game_id AND owner_id = auth.uid() AND status = 'pending' AND due_date <= g.simulation_date
    GROUP BY player_id ORDER BY min(due_date), player_id
  LOOP
    winner := NULL; winner_team := NULL; best := NULL;
    FOR o IN SELECT * FROM public.free_agency_pending_offers
      WHERE game_id = p_game_id AND player_id = player AND owner_id = auth.uid()
        AND status = 'pending' AND due_date <= g.simulation_date ORDER BY id FOR UPDATE
    LOOP
      SELECT * INTO STRICT assessment FROM public.assess_free_agency_offer(p_game_id, o.id);
      IF assessment.rejection_reason IS NOT NULL THEN
        UPDATE public.free_agency_pending_offers SET status = 'rejected', resolved_at = clock_timestamp(),
          resolved_date = g.simulation_date, resolution_reason = 'offer_no_longer_legal',
          resolution_detail = assessment.rejection_reason WHERE id = o.id;
      ELSIF winner IS NULL OR assessment.score > best OR (assessment.score = best AND (o.team_id, o.id) < (winner_team, winner)) THEN
        winner := o.id; winner_team := o.team_id; best := assessment.score;
      END IF;
    END LOOP;
    IF winner IS NOT NULL THEN
      PERFORM public.resolve_free_agency_offer(p_game_id, winner);
      total := total + 1;
    END IF;
  END LOOP;
  RETURN total;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_due_free_agency_market(UUID) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 029.

-- Canonical schema mirror for migration 030. Keep byte-identical below.
BEGIN;

-- Keep the proven sports/clock implementation, but remove every client bypass.
ALTER FUNCTION public.advance_simulation_day(UUID, DATE) RENAME TO advance_simulation_day_core;
ALTER FUNCTION public.advance_simulation_day_core(UUID, DATE) SET search_path = pg_catalog, public, pg_temp;
REVOKE ALL ON FUNCTION public.advance_simulation_day_core(UUID, DATE) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.advance_simulation_day(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (
  new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID,
  away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID,
  standing_team_id UUID, wins INTEGER, losses INTEGER
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; run_market BOOLEAN;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  -- Stale retries and terminal no-ops must not generate bids or resolve the market.
  IF g.simulation_date IS DISTINCT FROM p_expected_date OR g.simulation_date >= make_date(g.season_year + 1, 4, 15) THEN
    RETURN QUERY SELECT * FROM public.advance_simulation_day_core(p_game_id, p_expected_date);
    RETURN;
  END IF;
  run_market := g.season_era_id = 'modern' AND (
    EXISTS (SELECT 1 FROM public.free_agency_availability_enrollments WHERE game_id = p_game_id)
    OR EXISTS (SELECT 1 FROM public.free_agency_pending_offers WHERE game_id = p_game_id AND status = 'pending')
  );
  IF run_market THEN PERFORM public.generate_ai_free_agency_offers(p_game_id); END IF;
  -- RETURN QUERY buffers rows; market failure still rolls back sports, standings and clock.
  RETURN QUERY SELECT * FROM public.advance_simulation_day_core(p_game_id, p_expected_date);
  IF run_market THEN PERFORM public.resolve_due_free_agency_market(p_game_id); END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day(UUID, DATE) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.advance_simulation_day(UUID, DATE) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 030.

-- Canonical schema mirror for migration 031. Keep byte-identical below.
BEGIN;

CREATE FUNCTION public.get_free_agency_market(p_game_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE;
  ready BOOLEAN;
  finance RECORD;
  result JSONB;
  candidates JSONB;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO g FROM public.games
  WHERE id = p_game_id AND user_id = auth.uid() AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game not found'; END IF;

  ready := g.status = 'active' AND g.season_era_id = 'modern' AND g.season_year = 2026
    AND EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id);
  result := jsonb_build_object(
    'game_id', g.id,
    'supported', ready,
    'context', NULL,
    'candidates', '[]'::jsonb,
    'offers', COALESCE((
      SELECT jsonb_agg(to_jsonb(o) || jsonb_build_object(
        'player_name', concat_ws(' ', p.first_name, p.last_name),
        'team_name', t.name
      ) ORDER BY o.created_at DESC, o.id DESC)
      FROM public.free_agency_pending_offers o
      LEFT JOIN public.players p ON p.id = o.player_id
      LEFT JOIN public.teams t ON t.id = o.team_id
      WHERE o.game_id = p_game_id AND o.owner_id = auth.uid()
    ), '[]'::jsonb)
  );
  IF NOT ready THEN RETURN result; END IF;

  -- A valid probe supplies the private helper's required player argument; it never enrolls a player.
  SELECT f.* INTO finance
  FROM public.game_player_states s
  JOIN public.players p ON p.id = s.player_id AND p.is_active
    AND p.years_of_experience BETWEEN 0 AND 99
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE s.game_id = p_game_id
  ORDER BY s.player_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active player with known years of service required for market context'; END IF;

  result := jsonb_set(result, '{context}', jsonb_build_object(
    'team_id', finance.selected_team_id,
    'season', format('%s-%s', finance.season_year, right((finance.season_year + 1)::TEXT, 2)),
    'simulation_date', finance.simulation_date,
    'salary_cap', finance.salary_cap,
    'payroll', finance.payroll,
    'cap_room', finance.cap_room,
    'roster_count', finance.roster_count
  ));

  IF EXISTS (
    SELECT 1 FROM public.free_agency_availability_enrollments e
    JOIN public.game_player_states s ON s.game_id = e.game_id AND s.player_id = e.player_id
    JOIN public.players p ON p.id = e.player_id AND p.is_active
    WHERE e.game_id = p_game_id AND e.evidence_kind = 'simulation-bootstrap-enrollment'
      AND s.is_active AND s.team_id IS NULL
      AND (p.years_of_experience IS NULL OR p.years_of_experience NOT BETWEEN 0 AND 99)
      AND NOT EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = p.id)
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = p.id)
      AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = p.id)
  ) THEN RAISE EXCEPTION 'Active player with known years of service required'; END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'player_id', p.id, 'first_name', p.first_name, 'last_name', p.last_name,
    'position', p.position, 'minimum_salary', f.minimum_salary, 'maximum_salary', f.maximum_salary
  ) ORDER BY p.id), '[]'::jsonb) INTO candidates
  FROM public.free_agency_availability_enrollments e
  JOIN public.players p ON p.id = e.player_id AND p.is_active
  JOIN public.game_player_states s ON s.game_id = e.game_id AND s.player_id = e.player_id
    AND s.is_active AND s.team_id IS NULL
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE e.game_id = p_game_id AND e.evidence_kind = 'simulation-bootstrap-enrollment'
    AND p.years_of_experience BETWEEN 0 AND 99
    AND NOT EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = p.id);
  result := jsonb_set(result, '{candidates}', candidates);
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_market(UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_free_agency_market(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 031.

-- Canonical schema mirror for migration 032. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION public.get_simulation_team_rating(p_game_id UUID, p_team_id UUID)
RETURNS SMALLINT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE;
  base SMALLINT;
  available INTEGER;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  SELECT t.base_rating INTO base FROM public.teams t WHERE t.id = p_team_id;
  IF base IS NULL THEN RAISE EXCEPTION 'Simulation team not found'; END IF;
  IF g.season_era_id <> 'modern'
     OR NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id)
     OR NOT EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id) THEN
    RETURN base;
  END IF;
  SELECT count(*)::INTEGER INTO available FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.team_id = p_team_id AND s.is_active AND NOT s.is_injured;
  RETURN LEAST(100, GREATEST(0, base + 2 * (LEAST(available, 15) - 12)))::SMALLINT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_simulation_team_rating(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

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
  FOR v_match IN SELECT * FROM public.scheduled_games
    WHERE game_id = p_game_id AND game_date = v_new_date AND status = 'scheduled' FOR UPDATE
  LOOP
    v_home_rating := public.get_simulation_team_rating(p_game_id, v_match.home_team_id);
    v_away_rating := public.get_simulation_team_rating(p_game_id, v_match.away_team_id);
    v_seed := ('x' || substr(md5(p_game_id::TEXT || ':' || v_new_date::TEXT || ':' ||
      v_match.home_team_id::TEXT || ':' || v_match.away_team_id::TEXT), 1, 8))::bit(32)::bigint;
    v_home_score := greatest(70, round(105 + (v_home_rating + 3 - 75) * 0.55 +
      (mod(abs(v_seed), 2400) / 100.0 - 12)));
    v_away_score := greatest(70, round(105 + (v_away_rating - 75) * 0.55 +
      (mod(abs(v_seed / 2400), 2400) / 100.0 - 12)));
    IF v_home_score = v_away_score THEN v_away_score := v_away_score - 1; END IF;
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
  IF v_count = 0 THEN new_date := v_new_date; season_complete := false; RETURN NEXT; END IF;
END;
$$;
ALTER FUNCTION public.advance_simulation_day_core(UUID, DATE) SET search_path = pg_catalog, public, pg_temp;
REVOKE ALL ON FUNCTION public.advance_simulation_day_core(UUID, DATE) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 032.

-- Canonical schema mirror for migration 033. Keep byte-identical below.
BEGIN;

CREATE TABLE public.free_agency_imports (
  game_id UUID PRIMARY KEY REFERENCES public.games(id) ON DELETE CASCADE,
  snapshot JSONB NOT NULL,
  enrolled_count INTEGER NOT NULL CHECK (enrolled_count >= 0),
  skipped_count INTEGER NOT NULL CHECK (skipped_count >= 0),
  imported_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.free_agency_imports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.free_agency_imports FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.free_agency_imports TO authenticated;
CREATE POLICY free_agency_imports_owner_read ON public.free_agency_imports
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
      AND g.deleted_at IS NULL
  ));

CREATE FUNCTION public.import_initial_free_agents(p_game_id UUID, p_owner_id UUID, p_snapshot JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE;
  prior public.free_agency_imports%ROWTYPE;
  candidate JSONB;
  player public.players%ROWTYPE;
  enrolled INTEGER := 0;
  skipped INTEGER := 0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  -- Serialize with global roster promotion and other imports before resolving identities.
  PERFORM pg_advisory_xact_lock(hashtextextended('current-roster', 0));
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = p_owner_id
    AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND OR g.status <> 'active' OR g.season_era_id <> 'modern' OR g.season_year <> 2026
    OR NOT EXISTS (SELECT 1 FROM public.game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Owned active materialized modern 2026 game required';
  END IF;
  SELECT * INTO prior FROM public.free_agency_imports WHERE game_id = p_game_id;
  IF FOUND THEN
    RETURN jsonb_build_object('enrolled_count', prior.enrolled_count, 'skipped_count', prior.skipped_count);
  END IF;
  IF p_snapshot IS NULL
    OR p_snapshot->>'sourceUrl' IS DISTINCT FROM 'https://www.nba.com/players/free-agent-tracker/2026'
    OR p_snapshot->>'seasonYear' IS DISTINCT FROM '2026'
    OR jsonb_typeof(p_snapshot->'players') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Validated NBA tracker snapshot required';
  END IF;
  IF jsonb_array_length(p_snapshot->'players') NOT BETWEEN 1 AND 1000 THEN
    RAISE EXCEPTION 'Invalid NBA tracker size';
  END IF;
  FOR candidate IN SELECT value FROM jsonb_array_elements(p_snapshot->'players') LOOP
    -- Options and restricted/two-way agreements require unsupported transaction rules.
    IF candidate->>'season' IS DISTINCT FROM '2026'
      OR candidate->>'type' IS DISTINCT FROM 'ufa' OR candidate->>'newTeamId' IS DISTINCT FROM '0'
      OR candidate->>'isPlayerOption' IS DISTINCT FROM 'false'
      OR candidate->>'isTeamOption' IS DISTINCT FROM 'false'
      OR candidate->>'isEarlyTerminationOption' IS DISTINCT FROM 'false'
      OR candidate->>'isTwoWayFreeAgent' IS DISTINCT FROM 'false' THEN
      CONTINUE;
    END IF;
    IF (candidate->>'playerId')::INTEGER <= 0 OR (candidate->>'exp')::INTEGER NOT BETWEEN 0 AND 99
      OR NULLIF(trim(candidate->>'playerFirstName'), '') IS NULL
      OR NULLIF(trim(candidate->>'playerLastName'), '') IS NULL
      OR NULLIF(trim(candidate->>'playerDisplayName'), '') IS NULL
      OR candidate->>'position' !~ '^[GFC](-[GFC])?$' THEN
      RAISE EXCEPTION 'Invalid NBA tracker player';
    END IF;
    SELECT * INTO player FROM public.players WHERE nba_id = (candidate->>'playerId')::INTEGER;
    IF NOT FOUND THEN
      -- An ESPN-only identity must be reconciled, never duplicated or rebound by name alone.
      IF EXISTS (SELECT 1 FROM public.players p
        WHERE lower(p.full_name) = lower(candidate->>'playerDisplayName')) THEN
        skipped := skipped + 1;
        CONTINUE;
      END IF;
      INSERT INTO public.players(nba_id, first_name, last_name, full_name, position, years_of_experience, is_active)
      VALUES ((candidate->>'playerId')::INTEGER, candidate->>'playerFirstName', candidate->>'playerLastName',
        candidate->>'playerDisplayName', candidate->>'position', (candidate->>'exp')::SMALLINT, true)
      RETURNING * INTO player;
    END IF;
    IF player.team_id IS NOT NULL
      OR EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id
        AND s.player_id = player.id AND (s.team_id IS NOT NULL OR NOT s.is_active))
      OR EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = player.id)
      OR EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = player.id)
      OR EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = player.id) THEN
      skipped := skipped + 1;
      CONTINUE;
    END IF;
    UPDATE public.players SET is_active = true,
      years_of_experience = COALESCE(years_of_experience, (candidate->>'exp')::SMALLINT)
    WHERE id = player.id;
    PERFORM public.enroll_simulated_free_agents(p_game_id, ARRAY[player.id]);
    enrolled := enrolled + 1;
  END LOOP;
  INSERT INTO public.free_agency_imports(game_id, snapshot, enrolled_count, skipped_count)
  VALUES (p_game_id, p_snapshot, enrolled, skipped);
  RETURN jsonb_build_object('enrolled_count', enrolled, 'skipped_count', skipped);
END;
$$;
REVOKE ALL ON FUNCTION public.import_initial_free_agents(UUID, UUID, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.import_initial_free_agents(UUID, UUID, JSONB) TO service_role;

COMMIT;
-- End canonical schema mirror for migration 033.

-- Canonical schema mirror for migration 034. Keep byte-identical below.
BEGIN;

-- Market reads, human submissions and AI assessment share standard roster slots.
CREATE OR REPLACE FUNCTION public.get_free_agency_financial_context(
  p_game_id UUID, p_player_id UUID, p_team_id UUID
) RETURNS TABLE (
  selected_team_id UUID, season_year INTEGER, simulation_date DATE, salary_cap BIGINT,
  payroll BIGINT, cap_room BIGINT, roster_count INTEGER, service_years INTEGER,
  minimum_salary BIGINT, maximum_salary BIGINT
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_payroll NUMERIC := 0;
BEGIN
  SELECT g.* INTO v_game FROM public.games g
  WHERE g.id = p_game_id AND g.user_id = auth.uid() AND g.status = 'active'
    AND g.season_era_id = 'modern' AND g.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  IF p_team_id IS NULL OR NOT (
    p_team_id = v_game.selected_team_id
    OR EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
    OR EXISTS (SELECT 1 FROM public.league_standings s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
  ) THEN RAISE EXCEPTION 'Team does not participate in this game'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;
  v_game.selected_team_id := p_team_id;
  SELECT p.* INTO v_player FROM public.players p WHERE p.id = p_player_id AND p.is_active;
  IF NOT FOUND OR v_player.years_of_experience IS NULL
     OR v_player.years_of_experience NOT BETWEEN 0 AND 99 THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  IF v_game.season_year <> 2026 THEN
    RAISE EXCEPTION 'Verified minimum salary schedule unavailable for game season';
  END IF;
  service_years := LEAST(v_player.years_of_experience, 10);
  minimum_salary := (ARRAY[
    1357763, 2185116, 2449421, 2537526, 2625627, 2845883,
    3066143, 3286399, 3506659, 3524115, 3876529
  ]::BIGINT[])[service_years + 1];
  salary_cap := round(140588000 * power(1.1, GREATEST(0, v_game.season_year - 2024)))::BIGINT;
  maximum_salary := floor(salary_cap * CASE WHEN service_years <= 6 THEN 0.25
    WHEN service_years <= 9 THEN 0.30 ELSE 0.35 END)::BIGINT;

  IF EXISTS (
    SELECT 1 FROM public.game_player_states s
    LEFT JOIN public.game_runtime_contracts r ON r.game_id = s.game_id AND r.player_id = s.player_id
    LEFT JOIN public.game_contract_identities i ON i.game_id = s.game_id AND i.player_id = s.player_id
    LEFT JOIN public.game_contract_agreements a ON a.game_id = s.game_id AND a.player_id = s.player_id
    LEFT JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id
      AND cs.start_year = v_game.season_year
    WHERE s.game_id = p_game_id AND s.team_id = v_game.selected_team_id AND r.id IS NULL
      AND (
        (i.player_id IS NOT NULL AND i.cap_treatment = 'standard-cap-and-matching'
          AND (a.id IS NULL OR a.cap_treatment <> 'standard-cap-and-matching'
            OR cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (a.id IS NOT NULL AND a.cap_treatment = 'standard-cap-and-matching'
          AND (cs.id IS NULL OR cs.salary_amount IS NULL))
        OR (i.player_id IS NULL AND a.id IS NULL AND NOT EXISTS (
          SELECT 1 FROM public.contracts c WHERE c.game_id = s.game_id AND c.player_id = s.player_id
        ))
      )
  ) THEN RAISE EXCEPTION 'Canonical current-season standard salary context is incomplete'; END IF;

  IF EXISTS (
    SELECT 1 FROM public.contracts c
    JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    WHERE c.game_id = p_game_id AND s.team_id = v_game.selected_team_id
      AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
        WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
        WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
        WHERE r.game_id = c.game_id AND r.player_id = c.player_id)
      AND (
        (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) IS NULL
        OR (CASE v_game.season_year - c.start_year
          WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
          WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE NULL END) < 0
      )
  ) THEN RAISE EXCEPTION 'Legacy current-season salary context is incomplete'; END IF;

  SELECT COALESCE(sum(cs.salary_amount), 0) INTO v_payroll
  FROM public.game_contract_agreements a
  JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id
    AND cs.start_year = v_game.season_year
  JOIN public.game_player_states s ON s.game_id = a.game_id AND s.player_id = a.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE a.game_id = p_game_id AND a.cap_treatment = 'standard-cap-and-matching'
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = a.game_id AND r.player_id = a.player_id);

  SELECT v_payroll + COALESCE(sum(r.annual_salary), 0) INTO v_payroll
  FROM public.game_runtime_contracts r
  JOIN public.game_player_states s ON s.game_id = r.game_id AND s.player_id = r.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE r.game_id = p_game_id AND r.start_year <= v_game.season_year AND r.end_year >= v_game.season_year;

  SELECT v_payroll + COALESCE(sum(
    CASE v_game.season_year - c.start_year
      WHEN 0 THEN c.salary_y1 WHEN 1 THEN c.salary_y2 WHEN 2 THEN c.salary_y3
      WHEN 3 THEN c.salary_y4 WHEN 4 THEN c.salary_y5 ELSE 0 END
  ), 0) INTO v_payroll
  FROM public.contracts c
  JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    AND s.team_id = v_game.selected_team_id
  WHERE c.game_id = p_game_id AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i
      WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
      WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_runtime_contracts r
      WHERE r.game_id = c.game_id AND r.player_id = c.player_id);
  IF v_payroll < 0 OR v_payroll > 9007199254740991 THEN
    RAISE EXCEPTION 'Current payroll is outside supported safe integer range';
  END IF;
  SELECT count(*)::INTEGER INTO roster_count FROM public.game_player_states s
  LEFT JOIN public.game_contract_identities i ON i.game_id = s.game_id AND i.player_id = s.player_id
  LEFT JOIN public.game_runtime_contracts r ON r.game_id = s.game_id AND r.player_id = s.player_id
  WHERE s.game_id = p_game_id AND s.team_id = v_game.selected_team_id AND s.is_active
    AND (r.id IS NOT NULL OR COALESCE(i.cap_treatment, 'standard-cap-and-matching')
      NOT IN ('excluded-two-way', 'excluded-inactive'));
  selected_team_id := v_game.selected_team_id;
  season_year := v_game.season_year;
  simulation_date := v_game.simulation_date;
  payroll := v_payroll::BIGINT;
  cap_room := GREATEST(0, salary_cap - payroll);
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_financial_context(UUID, UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 034.

-- Canonical schema mirror for migration 035. Keep byte-identical below.
BEGIN;

-- Releases are runtime events. Imported agreement/identity snapshots remain immutable.
CREATE TABLE public.game_roster_releases (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE RESTRICT,
  request_id UUID NOT NULL,
  contract_id UUID,
  contract_origin TEXT NOT NULL CHECK (contract_origin IN ('observed', 'simulated')),
  salary_by_year JSONB NOT NULL CHECK (jsonb_typeof(salary_by_year) = 'object'),
  released_date DATE NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (game_id, request_id)
);
CREATE INDEX game_roster_releases_player ON public.game_roster_releases(game_id, player_id);
ALTER TABLE public.game_roster_releases ENABLE ROW LEVEL SECURITY;
CREATE POLICY game_roster_releases_owner_read ON public.game_roster_releases
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
  ));
REVOKE ALL ON public.game_roster_releases FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_roster_releases TO authenticated;

-- Aggregate in PostgreSQL so PostgREST's row limit cannot truncate cap charges.
CREATE FUNCTION public.get_roster_release_cap_charge(p_game_id UUID, p_team_id UUID, p_season_year INTEGER)
RETURNS BIGINT LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT COALESCE(sum((salary_by_year ->> p_season_year::TEXT)::BIGINT), 0)::BIGINT
  FROM public.game_roster_releases WHERE game_id = p_game_id AND team_id = p_team_id;
$$;
REVOKE ALL ON FUNCTION public.get_roster_release_cap_charge(UUID, UUID, INTEGER) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_roster_release_cap_charge(UUID, UUID, INTEGER) TO authenticated;

ALTER TABLE public.game_runtime_contracts ADD COLUMN released_at TIMESTAMPTZ;
ALTER TABLE public.game_runtime_contracts DROP CONSTRAINT game_runtime_contracts_game_id_player_id_key;
CREATE UNIQUE INDEX game_runtime_contracts_one_active_player
  ON public.game_runtime_contracts(game_id, player_id) WHERE released_at IS NULL;
CREATE VIEW public.game_active_runtime_contracts WITH (security_invoker = true) AS
  SELECT * FROM public.game_runtime_contracts WHERE released_at IS NULL;
REVOKE ALL ON public.game_active_runtime_contracts FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_active_runtime_contracts TO authenticated;

-- This predicate is shared by market reads, human submissions and AI decisions.
CREATE FUNCTION public.is_available_free_agent(p_game_id UUID, p_player_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
    WHERE s.game_id = p_game_id AND s.player_id = p_player_id
      AND s.team_id IS NULL AND s.is_active AND p.is_active)
    AND (EXISTS (SELECT 1 FROM public.free_agency_availability_enrollments e
      WHERE e.game_id = p_game_id AND e.player_id = p_player_id)
      OR EXISTS (SELECT 1 FROM public.game_roster_releases x
        WHERE x.game_id = p_game_id AND x.player_id = p_player_id))
    AND NOT EXISTS (SELECT 1 FROM public.game_active_runtime_contracts r
      WHERE r.game_id = p_game_id AND r.player_id = p_player_id)
    AND (EXISTS (SELECT 1 FROM public.game_roster_releases x
        WHERE x.game_id = p_game_id AND x.player_id = p_player_id AND x.contract_origin = 'observed')
      OR (NOT EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = p_player_id)
        AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a
          WHERE a.game_id = p_game_id AND a.player_id = p_player_id)));
$$;
REVOKE ALL ON FUNCTION public.is_available_free_agent(UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.release_roster_player(
  p_game_id UUID, p_player_id UUID, p_request_id UUID, p_contract_id UUID
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; s public.game_player_states%ROWTYPE;
  r public.game_runtime_contracts%ROWTYPE; a public.game_contract_agreements%ROWTYPE;
  c public.contracts%ROWTYPE; previous public.game_roster_releases%ROWTYPE;
  salaries JSONB := '{}'; origin TEXT := 'observed'; current_contract UUID; release_id UUID;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_game_id IS NULL OR p_player_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'Release identifiers required';
  END IF;
  -- Same game-first lock order as trades, signing and simulation days.
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND season_year = 2026
    AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern 2026 game required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;
  SELECT * INTO previous FROM public.game_roster_releases WHERE game_id = p_game_id AND request_id = p_request_id;
  IF FOUND THEN
    IF previous.player_id <> p_player_id OR previous.contract_id IS DISTINCT FROM p_contract_id THEN
      RAISE EXCEPTION 'Idempotency key reused with changed release payload';
    END IF;
    RETURN previous.id;
  END IF;
  SELECT * INTO s FROM public.game_player_states WHERE game_id = p_game_id AND player_id = p_player_id FOR UPDATE;
  IF NOT FOUND OR s.team_id IS DISTINCT FROM g.selected_team_id OR NOT s.is_active THEN
    RAISE EXCEPTION 'Player is not on the selected team active roster';
  END IF;
  SELECT * INTO r FROM public.game_active_runtime_contracts WHERE game_id = p_game_id AND player_id = p_player_id;
  IF FOUND THEN
    current_contract := r.id; origin := 'simulated';
    SELECT jsonb_object_agg(y::TEXT, CASE WHEN r.is_guaranteed IS false THEN 0 ELSE r.annual_salary END)
    INTO salaries FROM generate_series(GREATEST(g.season_year, r.start_year), r.end_year) y;
  ELSE
    SELECT * INTO a FROM public.game_contract_agreements WHERE game_id = p_game_id AND player_id = p_player_id;
    IF FOUND THEN
      current_contract := a.id;
      IF a.cap_treatment = 'standard-cap-and-matching' THEN
        IF NOT EXISTS (SELECT 1 FROM public.game_contract_seasons WHERE game_id = p_game_id
          AND agreement_id = a.id AND start_year = g.season_year AND salary_amount IS NOT NULL)
          OR EXISTS (SELECT 1 FROM public.game_contract_seasons WHERE game_id = p_game_id
            AND agreement_id = a.id AND start_year >= g.season_year AND salary_amount IS NULL) THEN
          RAISE EXCEPTION 'Release salary coverage is incomplete';
        END IF;
        -- ponytail: unknown/partial guarantees retain full salary; no stretch or set-off in v1.
        SELECT jsonb_object_agg(start_year::TEXT, CASE WHEN guarantee_kind = 'not-guaranteed' THEN 0 ELSE salary_amount END)
        INTO salaries FROM public.game_contract_seasons
        WHERE game_id = p_game_id AND agreement_id = a.id AND start_year >= g.season_year;
      END IF;
    ELSIF EXISTS (SELECT 1 FROM public.game_contract_identities WHERE game_id = p_game_id
      AND player_id = p_player_id AND cap_treatment = 'excluded-two-way') THEN
      current_contract := NULL;
    ELSE
      SELECT * INTO c FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id;
      IF NOT FOUND OR (SELECT count(*) FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id) <> 1 THEN
        RAISE EXCEPTION 'Release salary coverage is incomplete';
      END IF;
      current_contract := c.id;
      SELECT jsonb_object_agg(y::TEXT, CASE WHEN c.is_guaranteed IS false THEN 0 ELSE
        (ARRAY[c.salary_y1, c.salary_y2, c.salary_y3, c.salary_y4, c.salary_y5])[y - c.start_year + 1] END)
      INTO salaries FROM generate_series(GREATEST(g.season_year, c.start_year), c.end_year) y;
      IF EXISTS (SELECT 1 FROM jsonb_each(salaries) WHERE value = 'null'::JSONB) THEN
        RAISE EXCEPTION 'Release salary coverage is incomplete';
      END IF;
    END IF;
  END IF;
  IF current_contract IS DISTINCT FROM p_contract_id THEN RAISE EXCEPTION 'Player contract changed; refresh the roster'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each_text(COALESCE(salaries, '{}'))
    WHERE value IS NULL OR value::NUMERIC < 0 OR value::NUMERIC > 9007199254740991) THEN
    RAISE EXCEPTION 'Release salary coverage is incomplete';
  END IF;
  INSERT INTO public.game_roster_releases(game_id, player_id, team_id, request_id, contract_id,
    contract_origin, salary_by_year, released_date)
  VALUES (p_game_id, p_player_id, g.selected_team_id, p_request_id, current_contract,
    origin, COALESCE(salaries, '{}'), g.simulation_date) RETURNING id INTO release_id;
  UPDATE public.game_runtime_contracts SET released_at = now() WHERE id = r.id;
  -- Legacy compatibility rows describe live contracts, unlike immutable imported snapshots.
  DELETE FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id;
  UPDATE public.game_player_states SET team_id = NULL, updated_at = now() WHERE id = s.id;
  RETURN release_id;
END;
$$;
REVOKE ALL ON FUNCTION public.release_roster_player(UUID, UUID, UUID, UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.release_roster_player(UUID, UUID, UUID, UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_free_agency_financial_context(
  p_game_id UUID, p_player_id UUID, p_team_id UUID
) RETURNS TABLE (
  selected_team_id UUID, season_year INTEGER, simulation_date DATE, salary_cap BIGINT,
  payroll BIGINT, cap_room BIGINT, roster_count INTEGER, service_years INTEGER,
  minimum_salary BIGINT, maximum_salary BIGINT
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_game public.games%ROWTYPE; v_player public.players%ROWTYPE; v_payroll NUMERIC := 0;
BEGIN
  SELECT g.* INTO v_game FROM public.games g
  WHERE g.id = p_game_id AND g.user_id = auth.uid() AND g.status = 'active'
    AND g.season_era_id = 'modern' AND g.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  IF p_team_id IS NULL OR NOT (p_team_id = v_game.selected_team_id
    OR EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
    OR EXISTS (SELECT 1 FROM public.league_standings s WHERE s.game_id = p_game_id AND s.team_id = p_team_id)
  ) THEN RAISE EXCEPTION 'Team does not participate in this game'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;
  SELECT p.* INTO v_player FROM public.players p WHERE p.id = p_player_id AND p.is_active;
  IF NOT FOUND OR v_player.years_of_experience IS NULL OR v_player.years_of_experience NOT BETWEEN 0 AND 99 THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  IF v_game.season_year <> 2026 THEN RAISE EXCEPTION 'Verified minimum salary schedule unavailable for game season'; END IF;
  service_years := LEAST(v_player.years_of_experience, 10);
  minimum_salary := (ARRAY[1357763,2185116,2449421,2537526,2625627,2845883,3066143,3286399,3506659,3524115,3876529]::BIGINT[])[service_years + 1];
  salary_cap := round(140588000 * power(1.1, GREATEST(0, v_game.season_year - 2024)))::BIGINT;
  maximum_salary := floor(salary_cap * CASE WHEN service_years <= 6 THEN 0.25 WHEN service_years <= 9 THEN 0.30 ELSE 0.35 END)::BIGINT;
  IF EXISTS (
    SELECT 1 FROM public.game_player_states s
    LEFT JOIN public.game_active_runtime_contracts r ON r.game_id = s.game_id AND r.player_id = s.player_id
    LEFT JOIN public.game_contract_identities i ON i.game_id = s.game_id AND i.player_id = s.player_id
    LEFT JOIN public.game_contract_agreements a ON a.game_id = s.game_id AND a.player_id = s.player_id
    LEFT JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id AND cs.start_year = v_game.season_year
    WHERE s.game_id = p_game_id AND s.team_id = p_team_id AND r.id IS NULL AND (
      (i.player_id IS NOT NULL AND i.cap_treatment = 'standard-cap-and-matching'
        AND (a.id IS NULL OR a.cap_treatment <> 'standard-cap-and-matching' OR cs.id IS NULL OR cs.salary_amount IS NULL))
      OR (a.id IS NOT NULL AND a.cap_treatment = 'standard-cap-and-matching' AND (cs.id IS NULL OR cs.salary_amount IS NULL))
      OR (i.player_id IS NULL AND a.id IS NULL AND NOT EXISTS (
        SELECT 1 FROM public.contracts c WHERE c.game_id = s.game_id AND c.player_id = s.player_id))
    )
  ) THEN RAISE EXCEPTION 'Canonical current-season standard salary context is incomplete'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.contracts c JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id
    WHERE c.game_id = p_game_id AND s.team_id = p_team_id AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
      AND NOT EXISTS (SELECT 1 FROM public.game_active_runtime_contracts r WHERE r.game_id = c.game_id AND r.player_id = c.player_id)
      AND (COALESCE((ARRAY[c.salary_y1,c.salary_y2,c.salary_y3,c.salary_y4,c.salary_y5])[v_game.season_year-c.start_year+1], -1) < 0)
  ) THEN RAISE EXCEPTION 'Legacy current-season salary context is incomplete'; END IF;
  SELECT COALESCE(sum(cs.salary_amount), 0) INTO v_payroll
  FROM public.game_contract_agreements a
  JOIN public.game_contract_seasons cs ON cs.game_id = a.game_id AND cs.agreement_id = a.id AND cs.start_year = v_game.season_year
  JOIN public.game_player_states s ON s.game_id = a.game_id AND s.player_id = a.player_id AND s.team_id = p_team_id
  WHERE a.game_id = p_game_id AND a.cap_treatment = 'standard-cap-and-matching'
    AND NOT EXISTS (SELECT 1 FROM public.game_active_runtime_contracts r WHERE r.game_id = a.game_id AND r.player_id = a.player_id);
  SELECT v_payroll + COALESCE(sum(r.annual_salary), 0) INTO v_payroll
  FROM public.game_active_runtime_contracts r
  JOIN public.game_player_states s ON s.game_id = r.game_id AND s.player_id = r.player_id AND s.team_id = p_team_id
  WHERE r.game_id = p_game_id AND r.start_year <= v_game.season_year AND r.end_year >= v_game.season_year;
  SELECT v_payroll + COALESCE(sum((ARRAY[c.salary_y1,c.salary_y2,c.salary_y3,c.salary_y4,c.salary_y5])[v_game.season_year-c.start_year+1]), 0)
  INTO v_payroll FROM public.contracts c
  JOIN public.game_player_states s ON s.game_id = c.game_id AND s.player_id = c.player_id AND s.team_id = p_team_id
  WHERE c.game_id = p_game_id AND c.start_year <= v_game.season_year AND c.end_year >= v_game.season_year
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_identities i WHERE i.game_id = c.game_id AND i.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = c.game_id AND a.player_id = c.player_id)
    AND NOT EXISTS (SELECT 1 FROM public.game_active_runtime_contracts r WHERE r.game_id = c.game_id AND r.player_id = c.player_id);
  SELECT v_payroll + COALESCE(sum((x.salary_by_year ->> v_game.season_year::TEXT)::BIGINT), 0) INTO v_payroll
  FROM public.game_roster_releases x WHERE x.game_id = p_game_id AND x.team_id = p_team_id;
  IF v_payroll < 0 OR v_payroll > 9007199254740991 THEN RAISE EXCEPTION 'Current payroll is outside supported safe integer range'; END IF;
  SELECT count(*)::INTEGER INTO roster_count FROM public.game_player_states s
  LEFT JOIN public.game_contract_identities i ON i.game_id = s.game_id AND i.player_id = s.player_id
  LEFT JOIN public.game_active_runtime_contracts r ON r.game_id = s.game_id AND r.player_id = s.player_id
  WHERE s.game_id = p_game_id AND s.team_id = p_team_id AND s.is_active
    AND (r.id IS NOT NULL OR COALESCE(i.cap_treatment, 'standard-cap-and-matching') NOT IN ('excluded-two-way', 'excluded-inactive'));
  selected_team_id := p_team_id; season_year := v_game.season_year; simulation_date := v_game.simulation_date;
  payroll := v_payroll::BIGINT; cap_room := GREATEST(0, salary_cap - payroll);
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_financial_context(UUID, UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.submit_free_agency_offer(
  p_game_id UUID, p_player_id UUID, p_request_id UUID, p_season TEXT, p_annual_salary BIGINT, p_years INTEGER
) RETURNS public.free_agency_pending_offers LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; existing public.free_agency_pending_offers%ROWTYPE;
  result public.free_agency_pending_offers%ROWTYPE; f RECORD;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_request_id IS NULL OR p_player_id IS NULL OR p_game_id IS NULL
    OR p_annual_salary IS NULL OR p_annual_salary <= 0 OR p_annual_salary > 9007199254740991
    OR p_years IS NULL OR p_years NOT BETWEEN 1 AND 5 OR p_season IS NULL OR p_season !~ '^\d{4}-\d{2}$'
    OR split_part(p_season, '-', 2)::INTEGER <> (split_part(p_season, '-', 1)::INTEGER + 1) % 100 THEN
    RAISE EXCEPTION 'Invalid offer terms';
  END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active game required'; END IF;
  SELECT * INTO existing FROM public.free_agency_pending_offers
  WHERE owner_id = auth.uid() AND game_id = p_game_id AND request_id = p_request_id FOR UPDATE;
  IF FOUND THEN
    IF (existing.player_id, existing.team_id, existing.season, existing.annual_salary, existing.years)
      IS DISTINCT FROM (p_player_id, g.selected_team_id, p_season, p_annual_salary, p_years) THEN
      RAISE EXCEPTION 'Idempotency key reused with changed offer payload';
    END IF;
    IF existing.status <> 'pending' THEN RAISE EXCEPTION 'Offer request has already been resolved'; END IF;
    RETURN existing;
  END IF;
  PERFORM 1 FROM public.game_player_states WHERE game_id = p_game_id AND player_id = p_player_id FOR UPDATE;
  IF NOT public.is_available_free_agent(p_game_id, p_player_id) THEN
    RAISE EXCEPTION 'Explicitly enrolled active teamless player without a game agreement required';
  END IF;
  SELECT * INTO STRICT f FROM public.get_free_agency_financial_context(p_game_id, p_player_id);
  IF p_season <> format('%s-%s', f.season_year, right((f.season_year + 1)::TEXT, 2)) OR p_season <> '2026-27' THEN
    RAISE EXCEPTION 'Offer season must match the supported game financial season';
  END IF;
  IF p_annual_salary < f.minimum_salary OR p_annual_salary > f.maximum_salary THEN RAISE EXCEPTION 'Salary outside verified minimum and maximum'; END IF;
  IF f.roster_count + 1 > 15 THEN RAISE EXCEPTION 'Roster maximum reached'; END IF;
  IF p_annual_salary > f.cap_room AND p_annual_salary <> f.minimum_salary THEN RAISE EXCEPTION 'Offer exceeds cap room'; END IF;
  INSERT INTO public.free_agency_pending_offers(request_id, owner_id, game_id, player_id, team_id, season, annual_salary, years, due_date)
  VALUES (p_request_id, auth.uid(), p_game_id, p_player_id, f.selected_team_id, p_season, p_annual_salary, p_years, f.simulation_date + 1)
  RETURNING * INTO result;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.submit_free_agency_offer(UUID, UUID, UUID, TEXT, BIGINT, INTEGER) TO authenticated;

CREATE OR REPLACE FUNCTION public.assess_free_agency_offer(p_game_id UUID, p_offer_id UUID)
RETURNS TABLE (rejection_reason TEXT, score NUMERIC)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; o public.free_agency_pending_offers%ROWTYPE; f RECORD; quality INTEGER;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  SELECT * INTO o FROM public.free_agency_pending_offers WHERE game_id = p_game_id AND id = p_offer_id AND owner_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game offer not found'; END IF;
  score := 0;
  IF o.status <> 'pending' THEN rejection_reason := 'Offer is not pending';
  ELSIF g.simulation_date < o.due_date THEN rejection_reason := 'Offer is not due';
  ELSIF o.offer_origin = 'human' AND o.team_id IS DISTINCT FROM g.selected_team_id THEN
    rejection_reason := 'Offer team does not match the selected game team';
  ELSIF o.offer_origin = 'ai' AND (o.team_id = g.selected_team_id OR NOT (
    EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id = o.team_id)
    OR EXISTS (SELECT 1 FROM public.league_standings s WHERE s.game_id = p_game_id AND s.team_id = o.team_id)
  )) THEN rejection_reason := 'AI team does not participate in this game';
  ELSIF o.season <> format('%s-%s', g.season_year, right((g.season_year + 1)::TEXT, 2)) OR o.season <> '2026-27' THEN
    rejection_reason := 'Offer season must match the supported game financial season';
  ELSIF o.annual_salary <= 0 OR o.annual_salary > 9007199254740991 OR o.years NOT BETWEEN 1 AND 5 THEN
    rejection_reason := 'Stored offer terms are outside supported bounds';
  ELSIF NOT public.is_available_free_agent(p_game_id, o.player_id) THEN
    rejection_reason := 'Explicitly enrolled active teamless player without an agreement required';
  END IF;
  IF rejection_reason IS NOT NULL THEN RETURN NEXT; RETURN; END IF;
  SELECT * INTO STRICT f FROM public.get_free_agency_financial_context(p_game_id, o.player_id, o.team_id);
  IF o.annual_salary < f.minimum_salary OR o.annual_salary > f.maximum_salary THEN
    rejection_reason := 'Salary outside verified minimum and maximum';
  ELSIF f.roster_count + 1 > 15 THEN rejection_reason := 'Roster maximum reached';
  ELSIF o.annual_salary > f.cap_room AND o.annual_salary <> f.minimum_salary THEN rejection_reason := 'Offer exceeds cap room';
  ELSE
    SELECT LEAST(100, GREATEST(0, base_rating)) INTO quality FROM public.teams WHERE id = o.team_id;
    score := (o.annual_salary - f.minimum_salary)::NUMERIC / GREATEST(f.minimum_salary, f.maximum_salary) * 60
      + GREATEST(0, 15 - f.roster_count)::NUMERIC / 15 * 25 + quality::NUMERIC / 100 * 15;
  END IF;
  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION public.assess_free_agency_offer(UUID, UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.generate_ai_free_agency_offers(p_game_id UUID) RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; team UUID; player UUID; f RECORD;
  salary BIGINT; offer_id UUID; inserted INTEGER; total INTEGER := 0;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern game required'; END IF;
  FOR team IN SELECT s.team_id FROM public.game_player_states s WHERE s.game_id = p_game_id AND s.team_id IS NOT NULL
    UNION SELECT s.team_id FROM public.league_standings s WHERE s.game_id = p_game_id ORDER BY team_id
  LOOP
    IF team = g.selected_team_id OR EXISTS (SELECT 1 FROM public.free_agency_pending_offers o
      WHERE o.game_id = p_game_id AND o.team_id = team AND o.offer_origin = 'ai' AND o.ai_decision_date = g.simulation_date) THEN CONTINUE; END IF;
    FOR player IN SELECT s.player_id FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
      WHERE s.game_id = p_game_id AND p.years_of_experience BETWEEN 0 AND 99
        AND public.is_available_free_agent(p_game_id, s.player_id)
        AND NOT EXISTS (SELECT 1 FROM public.free_agency_pending_offers o WHERE o.game_id = p_game_id
          AND o.player_id = s.player_id AND o.team_id = team AND o.status = 'pending') ORDER BY s.player_id
    LOOP
      SELECT * INTO STRICT f FROM public.get_free_agency_financial_context(p_game_id, player, team);
      IF f.roster_count >= 15 THEN EXIT; END IF;
      salary := CASE WHEN f.cap_room >= floor(f.minimum_salary * 1.10)
        THEN LEAST(f.maximum_salary, floor(f.minimum_salary * 1.10)::BIGINT) ELSE f.minimum_salary END;
      offer_id := md5('free-agency-ai-v1:' || p_game_id::TEXT || ':' || g.simulation_date::TEXT || ':' || team::TEXT)::UUID;
      INSERT INTO public.free_agency_pending_offers(id, request_id, owner_id, game_id, player_id, team_id,
        season, annual_salary, years, due_date, offer_origin, ai_decision_date)
      VALUES (offer_id, gen_random_uuid(), g.user_id, p_game_id, player, team,
        format('%s-%s', g.season_year, right((g.season_year + 1)::TEXT, 2)), salary, 1, g.simulation_date + 1, 'ai', g.simulation_date)
      ON CONFLICT (game_id, team_id, ai_decision_date) WHERE offer_origin = 'ai' DO NOTHING;
      GET DIAGNOSTICS inserted = ROW_COUNT;
      total := total + inserted;
      EXIT;
    END LOOP;
  END LOOP;
  RETURN total;
END;
$$;
REVOKE ALL ON FUNCTION public.generate_ai_free_agency_offers(UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_free_agency_market(p_game_id UUID) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; ready BOOLEAN; finance RECORD; result JSONB; candidates JSONB;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid() AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game not found'; END IF;
  ready := g.status = 'active' AND g.season_era_id = 'modern' AND g.season_year = 2026
    AND EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id);
  result := jsonb_build_object('game_id', g.id, 'supported', ready, 'context', NULL, 'candidates', '[]'::jsonb,
    'offers', COALESCE((SELECT jsonb_agg(to_jsonb(o) || jsonb_build_object(
      'player_name', concat_ws(' ', p.first_name, p.last_name), 'team_name', t.name) ORDER BY o.created_at DESC, o.id DESC)
      FROM public.free_agency_pending_offers o LEFT JOIN public.players p ON p.id = o.player_id
      LEFT JOIN public.teams t ON t.id = o.team_id WHERE o.game_id = p_game_id AND o.owner_id = auth.uid()), '[]'::jsonb));
  IF NOT ready THEN RETURN result; END IF;
  SELECT f.* INTO finance FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
    AND p.is_active AND p.years_of_experience BETWEEN 0 AND 99
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE s.game_id = p_game_id ORDER BY s.player_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active player with known years of service required for market context'; END IF;
  result := jsonb_set(result, '{context}', jsonb_build_object('team_id', finance.selected_team_id,
    'season', format('%s-%s', finance.season_year, right((finance.season_year + 1)::TEXT, 2)),
    'simulation_date', finance.simulation_date, 'salary_cap', finance.salary_cap,
    'payroll', finance.payroll, 'cap_room', finance.cap_room, 'roster_count', finance.roster_count));
  IF EXISTS (SELECT 1 FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
    WHERE s.game_id = p_game_id AND public.is_available_free_agent(p_game_id, p.id)
      AND (p.years_of_experience IS NULL OR p.years_of_experience NOT BETWEEN 0 AND 99)) THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('player_id', p.id, 'first_name', p.first_name,
    'last_name', p.last_name, 'position', p.position, 'minimum_salary', f.minimum_salary, 'maximum_salary', f.maximum_salary)
    ORDER BY p.id), '[]'::jsonb) INTO candidates
  FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE s.game_id = p_game_id AND public.is_available_free_agent(p_game_id, p.id)
    AND p.years_of_experience BETWEEN 0 AND 99;
  RETURN jsonb_set(result, '{candidates}', candidates);
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_market(UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_free_agency_market(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 035.

-- Canonical schema mirror for migration 036. Keep byte-identical below.
BEGIN;

-- Imported salary grids contain empty future cells, not a salary obligation for every column.
CREATE OR REPLACE FUNCTION public.release_roster_player(
  p_game_id UUID, p_player_id UUID, p_request_id UUID, p_contract_id UUID
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE; s public.game_player_states%ROWTYPE;
  r public.game_runtime_contracts%ROWTYPE; a public.game_contract_agreements%ROWTYPE;
  c public.contracts%ROWTYPE; previous public.game_roster_releases%ROWTYPE;
  salaries JSONB := '{}'; origin TEXT := 'observed'; current_contract UUID; release_id UUID;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_game_id IS NULL OR p_player_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'Release identifiers required';
  END IF;
  -- Same game-first lock order as trades, signing and simulation days.
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND season_era_id = 'modern' AND season_year = 2026
    AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned active modern 2026 game required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Materialized contract coverage required';
  END IF;
  SELECT * INTO previous FROM public.game_roster_releases WHERE game_id = p_game_id AND request_id = p_request_id;
  IF FOUND THEN
    IF previous.player_id <> p_player_id OR previous.contract_id IS DISTINCT FROM p_contract_id THEN
      RAISE EXCEPTION 'Idempotency key reused with changed release payload';
    END IF;
    RETURN previous.id;
  END IF;
  SELECT * INTO s FROM public.game_player_states WHERE game_id = p_game_id AND player_id = p_player_id FOR UPDATE;
  IF NOT FOUND OR s.team_id IS DISTINCT FROM g.selected_team_id OR NOT s.is_active THEN
    RAISE EXCEPTION 'Player is not on the selected team active roster';
  END IF;
  SELECT * INTO r FROM public.game_active_runtime_contracts WHERE game_id = p_game_id AND player_id = p_player_id;
  IF FOUND THEN
    current_contract := r.id; origin := 'simulated';
    SELECT jsonb_object_agg(y::TEXT, CASE WHEN r.is_guaranteed IS false THEN 0 ELSE r.annual_salary END)
    INTO salaries FROM generate_series(GREATEST(g.season_year, r.start_year), r.end_year) y;
  ELSE
    SELECT * INTO a FROM public.game_contract_agreements WHERE game_id = p_game_id AND player_id = p_player_id;
    IF FOUND THEN
      current_contract := a.id;
      IF a.cap_treatment = 'standard-cap-and-matching' THEN
        IF NOT EXISTS (SELECT 1 FROM public.game_contract_seasons WHERE game_id = p_game_id
          AND agreement_id = a.id AND start_year = g.season_year AND salary_amount IS NOT NULL) THEN
          RAISE EXCEPTION 'Release salary coverage is incomplete';
        END IF;
        -- ponytail: retain known salaries with unknown/partial guarantees; no stretch or set-off in v1.
        SELECT jsonb_object_agg(start_year::TEXT, CASE WHEN guarantee_kind = 'not-guaranteed' THEN 0 ELSE salary_amount END)
        INTO salaries FROM public.game_contract_seasons
        WHERE game_id = p_game_id AND agreement_id = a.id AND start_year >= g.season_year
          AND salary_amount IS NOT NULL;
      END IF;
    ELSIF EXISTS (SELECT 1 FROM public.game_contract_identities WHERE game_id = p_game_id
      AND player_id = p_player_id AND cap_treatment = 'excluded-two-way') THEN
      current_contract := NULL;
    ELSE
      SELECT * INTO c FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id;
      IF NOT FOUND OR (SELECT count(*) FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id) <> 1 THEN
        RAISE EXCEPTION 'Release salary coverage is incomplete';
      END IF;
      current_contract := c.id;
      SELECT jsonb_object_agg(y::TEXT, CASE WHEN c.is_guaranteed IS false THEN 0 ELSE
        (ARRAY[c.salary_y1, c.salary_y2, c.salary_y3, c.salary_y4, c.salary_y5])[y - c.start_year + 1] END)
      INTO salaries FROM generate_series(GREATEST(g.season_year, c.start_year), c.end_year) y;
      IF EXISTS (SELECT 1 FROM jsonb_each(salaries) WHERE value = 'null'::JSONB) THEN
        RAISE EXCEPTION 'Release salary coverage is incomplete';
      END IF;
    END IF;
  END IF;
  IF current_contract IS DISTINCT FROM p_contract_id THEN RAISE EXCEPTION 'Player contract changed; refresh the roster'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each_text(COALESCE(salaries, '{}'))
    WHERE value IS NULL OR value::NUMERIC < 0 OR value::NUMERIC > 9007199254740991) THEN
    RAISE EXCEPTION 'Release salary coverage is incomplete';
  END IF;
  INSERT INTO public.game_roster_releases(game_id, player_id, team_id, request_id, contract_id,
    contract_origin, salary_by_year, released_date)
  VALUES (p_game_id, p_player_id, g.selected_team_id, p_request_id, current_contract,
    origin, COALESCE(salaries, '{}'), g.simulation_date) RETURNING id INTO release_id;
  UPDATE public.game_runtime_contracts SET released_at = now() WHERE id = r.id;
  -- Legacy compatibility rows describe live contracts, unlike immutable imported snapshots.
  DELETE FROM public.contracts WHERE game_id = p_game_id AND player_id = p_player_id;
  UPDATE public.game_player_states SET team_id = NULL, updated_at = now() WHERE id = s.id;
  RETURN release_id;
END;
$$;
REVOKE ALL ON FUNCTION public.release_roster_player(UUID, UUID, UUID, UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.release_roster_player(UUID, UUID, UUID, UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 036.

-- Canonical schema mirror for migration 037. Keep byte-identical below.
BEGIN;

CREATE TABLE public.player_rating_source_versions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_version TEXT NOT NULL CHECK (game_version ~ '^2K[0-9]{2}$'),
  content_hash TEXT NOT NULL CHECK (content_hash ~ '^[a-f0-9]{64}$'),
  payload JSONB NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  stored_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (game_version, content_hash),
  UNIQUE (id, game_version)
);

CREATE TABLE public.player_rating_source_cache (
  game_version TEXT PRIMARY KEY CHECK (game_version ~ '^2K[0-9]{2}$'),
  version_id UUID,
  revalidated_at TIMESTAMPTZ,
  lease_id UUID,
  lease_expires_at TIMESTAMPTZ,
  next_refresh_at TIMESTAMPTZ NOT NULL DEFAULT '-infinity',
  FOREIGN KEY (version_id, game_version)
    REFERENCES public.player_rating_source_versions(id, game_version),
  CHECK ((version_id IS NULL) = (revalidated_at IS NULL)),
  CHECK ((lease_id IS NULL) = (lease_expires_at IS NULL))
);

ALTER TABLE public.player_rating_source_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.player_rating_source_cache ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.player_rating_source_versions, public.player_rating_source_cache
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.player_rating_source_versions, public.player_rating_source_cache TO service_role;

CREATE FUNCTION public.acquire_player_rating_refresh(p_game_version TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  head public.player_rating_source_cache%ROWTYPE;
  token UUID;
  v_now TIMESTAMPTZ;
  snapshot JSONB;
BEGIN
  IF p_game_version IS NULL OR p_game_version !~ '^2K[0-9]{2}$' THEN
    RAISE EXCEPTION 'Invalid player rating edition';
  END IF;
  INSERT INTO public.player_rating_source_cache(game_version) VALUES (p_game_version)
    ON CONFLICT DO NOTHING;
  SELECT * INTO head FROM public.player_rating_source_cache
    WHERE game_version = p_game_version FOR UPDATE;
  v_now := clock_timestamp();
  IF head.next_refresh_at <= v_now
     AND (head.lease_expires_at IS NULL OR head.lease_expires_at <= v_now) THEN
    token := gen_random_uuid();
    UPDATE public.player_rating_source_cache SET lease_id = token,
      lease_expires_at = v_now + interval '60 seconds'
      WHERE game_version = p_game_version;
  END IF;
  IF head.version_id IS NOT NULL THEN
    SELECT jsonb_build_object('version_id', v.id, 'revalidated_at', head.revalidated_at,
      'snapshot', v.payload) INTO snapshot
      FROM public.player_rating_source_versions v WHERE v.id = head.version_id;
  END IF;
  RETURN jsonb_build_object('lease_id', token, 'current', snapshot,
    'refresh_in_progress', COALESCE(head.lease_expires_at > v_now AND token IS NULL, false),
    'fresh', COALESCE(head.revalidated_at > v_now - interval '24 hours', false));
END;
$$;

CREATE FUNCTION public.publish_player_rating_snapshot(
  p_game_version TEXT, p_lease_id UUID, p_snapshot JSONB
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  head public.player_rating_source_cache%ROWTYPE;
  version_uuid UUID;
  hash TEXT := p_snapshot->>'contentHash';
  v_now TIMESTAMPTZ;
  snapshot JSONB;
BEGIN
  IF p_snapshot IS NULL OR jsonb_typeof(p_snapshot) <> 'object'
     OR p_snapshot->>'source' IS DISTINCT FROM 'nba2kapi'
     OR p_snapshot->>'sourceUrl' IS DISTINCT FROM 'https://api.nba2kapi.com/api/players/bulk?teamType=curr'
     OR p_snapshot->>'gameVersion' IS DISTINCT FROM p_game_version
     OR hash IS NULL OR hash !~ '^[a-f0-9]{64}$'
     OR jsonb_typeof(p_snapshot->'players') IS DISTINCT FROM 'array'
     OR jsonb_typeof(p_snapshot->'excludedPlayers') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Invalid player rating snapshot';
  END IF;
  IF jsonb_array_length(p_snapshot->'players') = 0
     OR jsonb_array_length(p_snapshot->'players') + jsonb_array_length(p_snapshot->'excludedPlayers') > 10000 THEN
    RAISE EXCEPTION 'Invalid player rating snapshot size';
  END IF;
  SELECT * INTO head FROM public.player_rating_source_cache
    WHERE game_version = p_game_version FOR UPDATE;
  v_now := clock_timestamp();
  IF NOT FOUND OR p_lease_id IS NULL OR head.lease_id IS DISTINCT FROM p_lease_id
     OR head.lease_expires_at <= v_now THEN
    RAISE EXCEPTION 'Player rating refresh lease lost';
  END IF;
  INSERT INTO public.player_rating_source_versions(game_version, content_hash, payload)
    VALUES (p_game_version, hash, p_snapshot)
    ON CONFLICT (game_version, content_hash) DO NOTHING RETURNING id INTO version_uuid;
  IF version_uuid IS NULL THEN
    SELECT id INTO version_uuid FROM public.player_rating_source_versions
      WHERE game_version = p_game_version AND content_hash = hash;
  END IF;
  UPDATE public.player_rating_source_cache SET version_id = version_uuid,
    revalidated_at = v_now, next_refresh_at = v_now + interval '24 hours',
    lease_id = NULL, lease_expires_at = NULL WHERE game_version = p_game_version;
  SELECT payload INTO snapshot FROM public.player_rating_source_versions WHERE id = version_uuid;
  RETURN jsonb_build_object('version_id', version_uuid, 'revalidated_at', v_now,
    'snapshot', snapshot);
END;
$$;

CREATE FUNCTION public.fail_player_rating_refresh(p_game_version TEXT, p_lease_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  UPDATE public.player_rating_source_cache SET lease_id = NULL, lease_expires_at = NULL,
    next_refresh_at = clock_timestamp() + interval '5 minutes'
    WHERE game_version = p_game_version AND lease_id = p_lease_id;
END;
$$;

REVOKE ALL ON FUNCTION public.acquire_player_rating_refresh(TEXT),
  public.publish_player_rating_snapshot(TEXT, UUID, JSONB),
  public.fail_player_rating_refresh(TEXT, UUID) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.acquire_player_rating_refresh(TEXT),
  public.publish_player_rating_snapshot(TEXT, UUID, JSONB),
  public.fail_player_rating_refresh(TEXT, UUID) TO service_role;

COMMIT;
-- End canonical schema mirror for migration 037.

-- Canonical schema mirror for migration 038. Keep byte-identical below.
BEGIN;

CREATE FUNCTION public.is_valid_player_attributes(p_attributes JSONB)
RETURNS BOOLEAN LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  attribute TEXT;
BEGIN
  IF jsonb_typeof(p_attributes) <> 'object' THEN RETURN false; END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(p_attributes)) <> 14 THEN RETURN false; END IF;
  FOREACH attribute IN ARRAY ARRAY[
    'closeShot', 'midRangeShot', 'threePointShot', 'freeThrow', 'drawFoul', 'ballHandle',
    'passAccuracy', 'interiorDefense', 'perimeterDefense', 'steal', 'block',
    'offensiveRebound', 'defensiveRebound', 'stamina'
  ] LOOP
    IF NOT (p_attributes ? attribute)
       OR jsonb_typeof(p_attributes->attribute) <> 'number'
       OR p_attributes->>attribute !~ '^[0-9]+$' THEN RETURN false; END IF;
    IF (p_attributes->>attribute)::NUMERIC NOT BETWEEN 0 AND 99 THEN RETURN false; END IF;
  END LOOP;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.is_valid_player_attributes(JSONB)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE public.game_attribute_materializations (
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  season_year INTEGER NOT NULL CHECK (season_year BETWEEN 1900 AND 3000),
  source_version_id UUID NOT NULL REFERENCES public.player_rating_source_versions(id),
  player_count INTEGER NOT NULL CHECK (player_count BETWEEN 1 AND 10000),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (game_id, season_year)
);

CREATE TABLE public.game_player_attributes (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  player_id UUID NOT NULL,
  origin TEXT NOT NULL CHECK (origin IN ('nba2kapi', 'estimated')),
  match_method TEXT NOT NULL,
  attributes JSONB NOT NULL CHECK (public.is_valid_player_attributes(attributes)),
  source_slug TEXT,
  source_overall SMALLINT CHECK (source_overall BETWEEN 0 AND 99),
  generator_version TEXT,
  identity_evidence JSONB NOT NULL CHECK (jsonb_typeof(identity_evidence) = 'object'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (game_id, season_year, player_id),
  UNIQUE (game_id, season_year, source_slug),
  FOREIGN KEY (game_id, season_year)
    REFERENCES public.game_attribute_materializations(game_id, season_year) ON DELETE CASCADE,
  FOREIGN KEY (game_id, player_id)
    REFERENCES public.game_player_states(game_id, player_id) ON DELETE NO ACTION
    DEFERRABLE INITIALLY DEFERRED,
  CHECK (
    (origin = 'nba2kapi' AND NULLIF(trim(source_slug), '') IS NOT NULL
      AND source_overall IS NOT NULL AND generator_version IS NULL
      AND match_method IN ('name-and-team', 'name-and-height', 'reviewed-espn-alias'))
    OR
    (origin = 'estimated' AND source_slug IS NULL AND source_overall IS NULL
      AND generator_version IS NOT DISTINCT FROM 'replacement-v1'
      AND match_method IN ('missing-source', 'incomplete-attributes', 'ambiguous-identity', 'uncorroborated-identity'))
  )
);

ALTER TABLE public.game_attribute_materializations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.game_player_attributes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.game_attribute_materializations, public.game_player_attributes
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_attribute_materializations, public.game_player_attributes
  TO authenticated, service_role;
CREATE POLICY game_attribute_materializations_owner_read ON public.game_attribute_materializations
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
      AND g.deleted_at IS NULL
  ));
CREATE POLICY game_player_attributes_owner_read ON public.game_player_attributes
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
      AND g.deleted_at IS NULL
  ));

COMMIT;
-- End canonical schema mirror for migration 038.

-- Canonical schema mirror for migration 039. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION public.materialize_game_player_attributes(
  p_game_id UUID,
  p_owner_id UUID,
  p_season_year INTEGER,
  p_source_version_id UUID,
  p_rows JSONB
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  v_game public.games%ROWTYPE;
  v_source public.player_rating_source_versions%ROWTYPE;
  v_header public.game_attribute_materializations%ROWTYPE;
  v_row JSONB;
  v_source_player JSONB;
  v_player_id UUID;
  v_origin TEXT;
  v_match_method TEXT;
  v_source_slug TEXT;
  v_source_overall SMALLINT;
  v_generator_version TEXT;
  v_expected_count INTEGER;
  v_count INTEGER;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF p_game_id IS NULL OR p_owner_id IS NULL OR p_source_version_id IS NULL
     OR p_season_year IS NULL OR p_rows IS NULL OR jsonb_typeof(p_rows) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_rows) NOT BETWEEN 1 AND 10000 THEN
    RAISE EXCEPTION 'Invalid player attribute materialization input';
  END IF;

  SELECT * INTO v_game FROM public.games
    WHERE id = p_game_id AND user_id = p_owner_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND OR v_game.status <> 'initializing' OR v_game.season_era_id <> 'modern'
     OR v_game.season_year <> p_season_year THEN
    RAISE EXCEPTION 'Owned initializing modern game required';
  END IF;
  SELECT * INTO v_source FROM public.player_rating_source_versions
    WHERE id = p_source_version_id;
  IF NOT FOUND OR v_source.game_version <> '2K27'
     OR jsonb_typeof(v_source.payload->'players') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Validated current player rating source required';
  END IF;
  SELECT count(*)::INTEGER INTO v_expected_count FROM public.game_player_states
    WHERE game_id = p_game_id;
  IF v_expected_count <> jsonb_array_length(p_rows) THEN
    RAISE EXCEPTION 'Player attribute coverage does not match game roster';
  END IF;

  SELECT * INTO v_header FROM public.game_attribute_materializations
    WHERE game_id = p_game_id AND season_year = p_season_year FOR UPDATE;
  IF FOUND THEN
    IF v_header.source_version_id <> p_source_version_id
       OR v_header.player_count <> v_expected_count
       OR (SELECT count(DISTINCT input."playerId")
         FROM jsonb_to_recordset(p_rows) AS input("playerId" UUID)) <> v_expected_count THEN
      RAISE EXCEPTION 'Attribute materialization retry changed its source or coverage';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM jsonb_to_recordset(p_rows) AS input(
        "playerId" UUID, origin TEXT, "matchMethod" TEXT, attributes JSONB,
        "sourceSlug" TEXT, "sourceOverall" SMALLINT, "generatorVersion" TEXT,
        "identityEvidence" JSONB
      )
      LEFT JOIN public.game_player_attributes existing
        ON existing.game_id = p_game_id AND existing.season_year = p_season_year
       AND existing.player_id = input."playerId"
      WHERE existing.player_id IS NULL
         OR existing.origin IS DISTINCT FROM input.origin
         OR existing.match_method IS DISTINCT FROM input."matchMethod"
         OR existing.attributes IS DISTINCT FROM input.attributes
         OR existing.source_slug IS DISTINCT FROM input."sourceSlug"
         OR existing.source_overall IS DISTINCT FROM input."sourceOverall"
         OR existing.generator_version IS DISTINCT FROM input."generatorVersion"
         OR existing.identity_evidence IS DISTINCT FROM input."identityEvidence"
    ) OR (
      SELECT count(*) FROM public.game_player_attributes
      WHERE game_id = p_game_id AND season_year = p_season_year
    ) <> v_expected_count THEN
      RAISE EXCEPTION 'Attribute materialization retry changed its payload';
    END IF;
    RETURN jsonb_build_object('status', 'already-materialized', 'playerCount', v_expected_count,
      'sourceVersionId', p_source_version_id);
  END IF;

  FOR v_row IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
    v_player_id := NULLIF(v_row->>'playerId', '')::UUID;
    v_origin := v_row->>'origin';
    v_match_method := v_row->>'matchMethod';
    v_source_slug := NULLIF(v_row->>'sourceSlug', '');
    v_source_overall := NULLIF(v_row->>'sourceOverall', '')::SMALLINT;
    v_generator_version := NULLIF(v_row->>'generatorVersion', '');
    IF v_player_id IS NULL OR v_origin IS NULL OR v_match_method IS NULL
       OR jsonb_typeof(v_row->'attributes') IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_row->'identityEvidence') IS DISTINCT FROM 'object'
       OR NOT public.is_valid_player_attributes(v_row->'attributes') THEN
      RAISE EXCEPTION 'Invalid player attribute row';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.game_player_states
      WHERE game_id = p_game_id AND player_id = v_player_id) THEN
      RAISE EXCEPTION 'Player does not belong to game roster';
    END IF;
    IF v_origin = 'nba2kapi' THEN
      IF v_source_slug IS NULL OR v_source_overall IS NULL OR v_generator_version IS NOT NULL
         OR v_match_method NOT IN ('name-and-team', 'name-and-height', 'reviewed-espn-alias') THEN
        RAISE EXCEPTION 'Invalid imported player attribute provenance';
      END IF;
      SELECT value INTO v_source_player FROM jsonb_array_elements(v_source.payload->'players')
        WHERE value->>'slug' = v_source_slug;
      IF v_source_player IS NULL
         OR (v_source_player->'attributes') IS DISTINCT FROM v_row->'attributes'
         OR (v_source_player->>'overall')::SMALLINT IS DISTINCT FROM v_source_overall THEN
        RAISE EXCEPTION 'Imported player attributes do not match source version';
      END IF;
    ELSIF v_origin = 'estimated' THEN
      IF v_source_slug IS NOT NULL OR v_source_overall IS NOT NULL
         OR v_generator_version IS DISTINCT FROM 'replacement-v1'
         OR v_match_method NOT IN ('missing-source', 'incomplete-attributes',
           'ambiguous-identity', 'uncorroborated-identity') THEN
        RAISE EXCEPTION 'Invalid estimated player attribute provenance';
      END IF;
    ELSE
      RAISE EXCEPTION 'Unknown player attribute origin';
    END IF;
  END LOOP;

  INSERT INTO public.game_attribute_materializations(
    game_id, season_year, source_version_id, player_count
  ) VALUES (p_game_id, p_season_year, p_source_version_id, v_expected_count);
  INSERT INTO public.game_player_attributes(
    game_id, season_year, player_id, origin, match_method, attributes,
    source_slug, source_overall, generator_version, identity_evidence
  )
  SELECT p_game_id, p_season_year, input."playerId", input.origin, input."matchMethod",
    input.attributes, NULLIF(input."sourceSlug", ''), input."sourceOverall",
    NULLIF(input."generatorVersion", ''), input."identityEvidence"
  FROM jsonb_to_recordset(p_rows) AS input(
    "playerId" UUID, origin TEXT, "matchMethod" TEXT, attributes JSONB,
    "sourceSlug" TEXT, "sourceOverall" SMALLINT, "generatorVersion" TEXT,
    "identityEvidence" JSONB
  );
  GET DIAGNOSTICS v_count = ROW_COUNT;
  IF v_count <> v_expected_count THEN
    RAISE EXCEPTION 'Player attribute materialization inserted incomplete coverage';
  END IF;
  RETURN jsonb_build_object('status', 'materialized', 'playerCount', v_count,
    'sourceVersionId', p_source_version_id);
END;
$$;

REVOKE ALL ON FUNCTION public.materialize_game_player_attributes(UUID, UUID, INTEGER, UUID, JSONB)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.materialize_game_player_attributes(UUID, UUID, INTEGER, UUID, JSONB)
  TO service_role;

COMMIT;
-- End canonical schema mirror for migration 039.

-- Canonical schema mirror for migration 040. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION enroll_simulated_free_agents(p_game_id UUID, p_player_ids UUID[])
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_game games%ROWTYPE;
  v_player_id UUID;
  v_count INTEGER := 0;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  IF p_player_ids IS NULL OR cardinality(p_player_ids) = 0
     OR cardinality(ARRAY(SELECT DISTINCT unnest(p_player_ids))) <> cardinality(p_player_ids) THEN
    RAISE EXCEPTION 'Explicit unique player ids are required';
  END IF;
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND OR v_game.status NOT IN ('active', 'initializing') OR v_game.season_era_id <> 'modern'
     OR v_game.deleted_at IS NOT NULL
     OR NOT EXISTS (SELECT 1 FROM game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Initializing or active game with materialized contract coverage required';
  END IF;
  FOREACH v_player_id IN ARRAY p_player_ids LOOP
    IF NOT EXISTS (SELECT 1 FROM players p WHERE p.id = v_player_id AND p.is_active)
       OR EXISTS (SELECT 1 FROM contracts c WHERE c.game_id = p_game_id AND c.player_id = v_player_id)
       OR EXISTS (SELECT 1 FROM game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = v_player_id) THEN
      RAISE EXCEPTION 'Player is inactive or has a current game agreement';
    END IF;
    INSERT INTO game_player_states(game_id, player_id, team_id, is_active)
    VALUES (p_game_id, v_player_id, NULL, true)
    ON CONFLICT (game_id, player_id) DO NOTHING;
    IF NOT EXISTS (SELECT 1 FROM game_player_states s WHERE s.game_id = p_game_id
      AND s.player_id = v_player_id AND s.team_id IS NULL AND s.is_active) THEN
      RAISE EXCEPTION 'Player is not active and teamless in this game';
    END IF;
    INSERT INTO free_agency_availability_enrollments(game_id, player_id, evidence_kind)
    VALUES (p_game_id, v_player_id, 'simulation-bootstrap-enrollment')
    ON CONFLICT (game_id, player_id) DO NOTHING;
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.import_initial_free_agents(
  p_game_id UUID, p_owner_id UUID, p_snapshot JSONB
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE;
  prior public.free_agency_imports%ROWTYPE;
  candidate JSONB;
  player public.players%ROWTYPE;
  enrolled INTEGER := 0;
  skipped INTEGER := 0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Service role required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('current-roster', 0));
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = p_owner_id
    AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND OR g.status NOT IN ('active', 'initializing') OR g.season_era_id <> 'modern'
    OR g.season_year <> 2026
    OR NOT EXISTS (SELECT 1 FROM public.game_contract_materializations WHERE game_id = p_game_id) THEN
    RAISE EXCEPTION 'Owned initializing or active materialized modern 2026 game required';
  END IF;
  SELECT * INTO prior FROM public.free_agency_imports WHERE game_id = p_game_id;
  IF FOUND THEN
    RETURN jsonb_build_object('enrolled_count', prior.enrolled_count, 'skipped_count', prior.skipped_count);
  END IF;
  IF p_snapshot IS NULL
    OR p_snapshot->>'sourceUrl' IS DISTINCT FROM 'https://www.nba.com/players/free-agent-tracker/2026'
    OR p_snapshot->>'seasonYear' IS DISTINCT FROM '2026'
    OR jsonb_typeof(p_snapshot->'players') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Validated NBA tracker snapshot required';
  END IF;
  IF jsonb_array_length(p_snapshot->'players') NOT BETWEEN 1 AND 1000 THEN
    RAISE EXCEPTION 'Invalid NBA tracker size';
  END IF;
  FOR candidate IN SELECT value FROM jsonb_array_elements(p_snapshot->'players') LOOP
    IF candidate->>'season' IS DISTINCT FROM '2026'
      OR candidate->>'type' IS DISTINCT FROM 'ufa' OR candidate->>'newTeamId' IS DISTINCT FROM '0'
      OR candidate->>'isPlayerOption' IS DISTINCT FROM 'false'
      OR candidate->>'isTeamOption' IS DISTINCT FROM 'false'
      OR candidate->>'isEarlyTerminationOption' IS DISTINCT FROM 'false'
      OR candidate->>'isTwoWayFreeAgent' IS DISTINCT FROM 'false' THEN
      CONTINUE;
    END IF;
    IF (candidate->>'playerId')::INTEGER <= 0 OR (candidate->>'exp')::INTEGER NOT BETWEEN 0 AND 99
      OR NULLIF(trim(candidate->>'playerFirstName'), '') IS NULL
      OR NULLIF(trim(candidate->>'playerLastName'), '') IS NULL
      OR NULLIF(trim(candidate->>'playerDisplayName'), '') IS NULL
      OR candidate->>'position' !~ '^[GFC](-[GFC])?$' THEN
      RAISE EXCEPTION 'Invalid NBA tracker player';
    END IF;
    SELECT * INTO player FROM public.players WHERE nba_id = (candidate->>'playerId')::INTEGER;
    IF NOT FOUND THEN
      IF EXISTS (SELECT 1 FROM public.players p
        WHERE lower(p.full_name) = lower(candidate->>'playerDisplayName')) THEN
        skipped := skipped + 1;
        CONTINUE;
      END IF;
      INSERT INTO public.players(nba_id, first_name, last_name, full_name, position, years_of_experience, is_active)
      VALUES ((candidate->>'playerId')::INTEGER, candidate->>'playerFirstName', candidate->>'playerLastName',
        candidate->>'playerDisplayName', candidate->>'position', (candidate->>'exp')::SMALLINT, true)
      RETURNING * INTO player;
    END IF;
    IF player.team_id IS NOT NULL
      OR EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id
        AND s.player_id = player.id AND (s.team_id IS NOT NULL OR NOT s.is_active))
      OR EXISTS (SELECT 1 FROM public.contracts c WHERE c.game_id = p_game_id AND c.player_id = player.id)
      OR EXISTS (SELECT 1 FROM public.game_contract_agreements a WHERE a.game_id = p_game_id AND a.player_id = player.id)
      OR EXISTS (SELECT 1 FROM public.game_runtime_contracts r WHERE r.game_id = p_game_id AND r.player_id = player.id) THEN
      skipped := skipped + 1;
      CONTINUE;
    END IF;
    UPDATE public.players SET is_active = true,
      years_of_experience = COALESCE(years_of_experience, (candidate->>'exp')::SMALLINT)
    WHERE id = player.id;
    PERFORM public.enroll_simulated_free_agents(p_game_id, ARRAY[player.id]);
    enrolled := enrolled + 1;
  END LOOP;
  INSERT INTO public.free_agency_imports(game_id, snapshot, enrolled_count, skipped_count)
  VALUES (p_game_id, p_snapshot, enrolled, skipped);
  RETURN jsonb_build_object('enrolled_count', enrolled, 'skipped_count', skipped);
END;
$$;

REVOKE ALL ON FUNCTION enroll_simulated_free_agents(UUID, UUID[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION enroll_simulated_free_agents(UUID, UUID[]) TO service_role;
REVOKE ALL ON FUNCTION public.import_initial_free_agents(UUID, UUID, JSONB)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.import_initial_free_agents(UUID, UUID, JSONB) TO service_role;

COMMIT;
-- End canonical schema mirror for migration 040.

-- Canonical schema mirror for migration 041. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION rollback_seed_game_data(p_game_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_game games%ROWTYPE;
BEGIN
  SELECT * INTO v_game
  FROM games
  WHERE id = p_game_id
    AND user_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'rollback_seed_game_data aborted: game % is not owned by the caller', p_game_id;
  END IF;
  IF v_game.status <> 'initializing' OR v_game.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'rollback_seed_game_data aborted: game % is not initializing', p_game_id;
  END IF;

  DELETE FROM game_player_attributes WHERE game_id = p_game_id;
  DELETE FROM game_attribute_materializations WHERE game_id = p_game_id;
  DELETE FROM free_agency_imports WHERE game_id = p_game_id;
  DELETE FROM free_agency_availability_enrollments WHERE game_id = p_game_id;
  DELETE FROM game_contract_provenance WHERE game_id = p_game_id;
  DELETE FROM game_contract_seasons WHERE game_id = p_game_id;
  DELETE FROM game_contract_identities WHERE game_id = p_game_id;
  DELETE FROM game_contract_agreements WHERE game_id = p_game_id;
  DELETE FROM game_contract_materializations WHERE game_id = p_game_id;
  DELETE FROM contracts WHERE game_id = p_game_id;
  DELETE FROM game_player_states WHERE game_id = p_game_id;
  DELETE FROM game_pick_inventory WHERE game_id = p_game_id;
END;
$$;

REVOKE ALL ON FUNCTION rollback_seed_game_data(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION rollback_seed_game_data(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 041.

-- Canonical schema mirror for migration 042. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION public.get_simulation_team_rating(p_game_id UUID, p_team_id UUID)
RETURNS SMALLINT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  g public.games%ROWTYPE;
  base SMALLINT;
  available INTEGER;
  rated_available INTEGER;
  average_quality NUMERIC;
  quality_adjustment INTEGER := 0;
BEGIN
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  SELECT t.base_rating INTO base FROM public.teams t WHERE t.id = p_team_id;
  IF base IS NULL THEN RAISE EXCEPTION 'Simulation team not found'; END IF;
  IF g.season_era_id <> 'modern'
     OR NOT EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id)
     OR NOT EXISTS (SELECT 1 FROM public.game_player_states s WHERE s.game_id = p_game_id) THEN
    RETURN base;
  END IF;
  SELECT count(*)::INTEGER INTO available FROM public.game_player_states s
  WHERE s.game_id = p_game_id AND s.team_id = p_team_id AND s.is_active AND NOT s.is_injured;
  SELECT count(*)::INTEGER,
    avg((a.attributes->>'closeShot')::NUMERIC + (a.attributes->>'midRangeShot')::NUMERIC
      + (a.attributes->>'threePointShot')::NUMERIC + (a.attributes->>'freeThrow')::NUMERIC
      + (a.attributes->>'drawFoul')::NUMERIC + (a.attributes->>'ballHandle')::NUMERIC
      + (a.attributes->>'passAccuracy')::NUMERIC + (a.attributes->>'interiorDefense')::NUMERIC
      + (a.attributes->>'perimeterDefense')::NUMERIC + (a.attributes->>'steal')::NUMERIC
      + (a.attributes->>'block')::NUMERIC + (a.attributes->>'offensiveRebound')::NUMERIC
      + (a.attributes->>'defensiveRebound')::NUMERIC + (a.attributes->>'stamina')::NUMERIC) / 14.0
  INTO rated_available, average_quality
  FROM public.game_player_states s
  JOIN public.game_player_attributes a
    ON a.game_id = s.game_id AND a.season_year = g.season_year AND a.player_id = s.player_id
  WHERE s.game_id = p_game_id AND s.team_id = p_team_id AND s.is_active AND NOT s.is_injured;
  IF rated_available = available AND rated_available > 0 THEN
    quality_adjustment := round((average_quality - 60) * 0.2)::INTEGER;
  END IF;
  RETURN LEAST(100, GREATEST(0,
    base + 2 * (LEAST(available, 15) - 12) + quality_adjustment))::SMALLINT;
END;
$$;
REVOKE ALL ON FUNCTION public.get_simulation_team_rating(UUID, UUID)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 042.

-- Canonical schema mirror for migration 043. Keep byte-identical below.
BEGIN;

ALTER TABLE players
  ADD COLUMN IF NOT EXISTS age SMALLINT CHECK (age BETWEEN 0 AND 120),
  ADD COLUMN IF NOT EXISTS birth_date DATE;

CREATE OR REPLACE FUNCTION promote_current_roster(p_run_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_expected_team_count INTEGER; v_staged_team_count INTEGER;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('current-roster', 0));
  SELECT expected_team_count INTO v_expected_team_count FROM roster_refresh_runs
    WHERE id = p_run_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Roster refresh run is missing or not pending'; END IF;
  SELECT count(DISTINCT team_id) INTO v_staged_team_count FROM roster_refresh_staging WHERE run_id = p_run_id;
  IF v_staged_team_count <> v_expected_team_count
    OR EXISTS (SELECT 1 FROM teams t WHERE NOT EXISTS
      (SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.team_id = t.id))
    OR EXISTS (SELECT 1 FROM roster_refresh_staging s WHERE s.run_id = p_run_id
      AND NOT EXISTS (SELECT 1 FROM teams t WHERE t.id = s.team_id))
  THEN RAISE EXCEPTION 'Roster refresh run does not contain the complete team set'; END IF;
  UPDATE players p SET espn_id = s.player_source_id, updated_at = now()
    FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND p.espn_id IS NULL AND lower(p.full_name) = lower(s.payload->>'full_name');
  INSERT INTO players (espn_id, team_id, first_name, last_name, full_name, position,
    height, weight, jersey_number, years_of_experience, age, birth_date, is_active)
  SELECT s.player_source_id, s.team_id, s.payload->>'first_name', s.payload->>'last_name',
    s.payload->>'full_name', s.payload->>'position', s.payload->>'height', s.payload->>'weight',
    s.payload->>'jersey_number', NULLIF(s.payload->>'years_of_experience', '')::SMALLINT,
    NULLIF(s.payload->>'age', '')::SMALLINT, NULLIF(s.payload->>'birth_date', '')::DATE, true
  FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND NOT EXISTS (SELECT 1 FROM players p WHERE p.espn_id = s.player_source_id);
  UPDATE players SET team_id = NULL, is_active = false, updated_at = now() WHERE team_id IS NOT NULL;
  UPDATE players p SET team_id = s.team_id, is_active = true, updated_at = now(),
    first_name = s.payload->>'first_name', last_name = s.payload->>'last_name',
    full_name = s.payload->>'full_name', position = s.payload->>'position',
    height = s.payload->>'height', weight = s.payload->>'weight',
    jersey_number = s.payload->>'jersey_number',
    years_of_experience = NULLIF(s.payload->>'years_of_experience', '')::SMALLINT,
    age = COALESCE(NULLIF(s.payload->>'age', '')::SMALLINT, p.age),
    birth_date = COALESCE(NULLIF(s.payload->>'birth_date', '')::DATE, p.birth_date)
  FROM roster_refresh_staging s WHERE s.run_id = p_run_id AND s.provider = 'espn'
    AND p.espn_id = s.player_source_id;
  UPDATE roster_refresh_runs SET status = 'success', completed_team_count = v_staged_team_count,
    updated_at = now() WHERE id = p_run_id;
END;
$$;
REVOKE ALL ON FUNCTION promote_current_roster(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION promote_current_roster(UUID) TO service_role;

COMMIT;
-- End canonical schema mirror for migration 043.

-- Canonical schema mirror for migration 044. Keep byte-identical below.
BEGIN;

-- Stateless draws keep retries reproducible without changing the session RNG.
CREATE FUNCTION public.possession_random(p_seed TEXT, p_draw INTEGER)
RETURNS DOUBLE PRECISION LANGUAGE sql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT ('x' || substr(md5(p_seed || ':' || p_draw::TEXT), 1, 8))::bit(32)::bigint / 4294967296.0
$$;
REVOKE ALL ON FUNCTION public.possession_random(TEXT, INTEGER)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.simulate_possession_game(p_home JSONB, p_away JSONB, p_seed TEXT)
RETURNS JSONB LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  roster JSONB := p_home || p_away;
  home_count INTEGER := jsonb_array_length(p_home);
  player_count INTEGER := jsonb_array_length(roster);
  attrs JSONB[];
  -- seconds, FGM, FGA, 3PM, 3PA, FTM, FTA, OREB, DREB, AST, STL, BLK, TOV, PF, PTS.
  stats INTEGER[][] := array_fill(0, ARRAY[player_count, 15]);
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

  LOOP
    pairs := CASE WHEN period <= 4 THEN 25 ELSE 11 END;
    duration := CASE WHEN period <= 4 THEN 720 ELSE 300 END;
    FOR tick IN 1..pairs LOOP
      -- Five-player shifts, weighted by quality/stamina, with a ten-player rotation.
      -- shortcut: foul-outs apply at shift boundaries; use event-clock substitutions for play-by-play.
      IF tick = 1 OR (tick - 1) % 5 = 0 THEN
        SELECT array_agg(idx) INTO home_lineup FROM (
          SELECT idx FROM generate_series(1, home_count) idx
          ORDER BY (stats[idx][14] >= 6), (idx > 10),
            stats[idx][1] / (0.5 + (attrs[idx]->>'stamina')::NUMERIC / 198
              + ((attrs[idx]->>'closeShot')::NUMERIC + (attrs[idx]->>'threePointShot')::NUMERIC
                + (attrs[idx]->>'interiorDefense')::NUMERIC) / 594), idx LIMIT 5
        ) selected;
        SELECT array_agg(idx) INTO away_lineup FROM (
          SELECT idx FROM generate_series(home_count + 1, player_count) idx
          ORDER BY (stats[idx][14] >= 6), (idx > home_count + 10),
            stats[idx][1] / (0.5 + (attrs[idx]->>'stamina')::NUMERIC / 198
              + ((attrs[idx]->>'closeShot')::NUMERIC + (attrs[idx]->>'threePointShot')::NUMERIC
                + (attrs[idx]->>'interiorDefense')::NUMERIC) / 594), idx LIMIT 5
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
          shot_value := CASE WHEN public.possession_random(draw_seed, 5)
            < 0.15 + (attrs[shooter]->>'threePointShot')::INTEGER * 0.004 THEN 3 ELSE 2 END;
          shot_attribute := CASE WHEN shot_value = 3 THEN 'threePointShot'
            WHEN public.possession_random(draw_seed, 6) < 0.7 THEN 'closeShot' ELSE 'midRangeShot' END;
          foul := public.possession_random(draw_seed, 7) < 0.04 + (attrs[shooter]->>'drawFoul')::INTEGER * 0.001;
          blocked := NOT foul AND public.possession_random(draw_seed, 8)
            < 0.005 + (attrs[defender]->>'block')::INTEGER * CASE WHEN shot_value = 3 THEN 0.0003 ELSE 0.0007 END;
          probability := CASE shot_attribute WHEN 'closeShot' THEN 0.35 WHEN 'midRangeShot' THEN 0.24 ELSE 0.19 END
            + (attrs[shooter]->>shot_attribute)::INTEGER * 0.004
            - (attrs[defender]->>CASE WHEN shot_value = 3 THEN 'perimeterDefense' ELSE 'interiorDefense' END)::INTEGER * 0.0015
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
              ELSE 40 + (attrs[i]->>'defensiveRebound')::INTEGER * 2 END;
          END LOOP;
          target := public.possession_random(draw_seed, 15) * total_weight;
          rebounder := defense[1];
          FOREACH i IN ARRAY offense || defense LOOP
            weight := CASE WHEN i = ANY(offense) THEN 10 + (attrs[i]->>'offensiveRebound')::INTEGER
              ELSE 40 + (attrs[i]->>'defensiveRebound')::INTEGER * 2 END;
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
  RETURN jsonb_build_object('engineVersion', 'possessions-v1', 'overtimes', period - 4,
    'homeScore', home_score, 'awayScore', away_score, 'players', rows);
END;
$$;
REVOKE ALL ON FUNCTION public.simulate_possession_game(JSONB, JSONB, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 044.

-- Canonical schema mirror for migration 045. Keep byte-identical below.
BEGIN;

CREATE FUNCTION public.is_valid_game_box_score(p_result JSONB)
RETURNS BOOLEAN LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  row JSONB;
  field TEXT;
  side TEXT;
  elapsed INTEGER;
BEGIN
  IF p_result->>'engineVersion' IS DISTINCT FROM 'possessions-v1'
     OR jsonb_typeof(p_result->'overtimes') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_result->'homeScore') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_result->'awayScore') IS DISTINCT FROM 'number'
     OR (p_result->>'overtimes') !~ '^[0-9]+$'
     OR (p_result->>'homeScore') !~ '^[0-9]+$'
     OR (p_result->>'awayScore') !~ '^[0-9]+$'
     OR jsonb_typeof(p_result->'players') IS DISTINCT FROM 'array'
     OR NOT (p_result ?& ARRAY['overtimes','homeScore','awayScore','players']) THEN RETURN false; END IF;
  elapsed := 2880 + 300 * (p_result->>'overtimes')::INTEGER;
  IF (p_result->>'overtimes')::INTEGER NOT BETWEEN 0 AND 20
     OR (p_result->>'homeScore')::INTEGER = (p_result->>'awayScore')::INTEGER THEN RETURN false; END IF;
  FOR row IN SELECT * FROM jsonb_array_elements(p_result->'players') LOOP
    PERFORM (row->>'playerId')::UUID;
    IF nullif(row->>'playerId','') IS NULL OR nullif(row->>'playerName','') IS NULL
       OR row->>'side' IS NULL OR row->>'side' NOT IN ('home','away') THEN RETURN false; END IF;
    FOREACH field IN ARRAY ARRAY['seconds','fieldGoalsMade','fieldGoalsAttempted',
      'threePointersMade','threePointersAttempted','freeThrowsMade','freeThrowsAttempted',
      'offensiveRebounds','defensiveRebounds','assists','steals','blocks','turnovers','personalFouls','points'] LOOP
      IF NOT (row ? field) OR jsonb_typeof(row->field) IS DISTINCT FROM 'number'
        OR row->>field !~ '^[0-9]+$' THEN RETURN false; END IF;
    END LOOP;
    IF (row->>'seconds')::INTEGER > elapsed
      OR (row->>'fieldGoalsMade')::INTEGER > (row->>'fieldGoalsAttempted')::INTEGER
      OR (row->>'threePointersMade')::INTEGER > (row->>'threePointersAttempted')::INTEGER
      OR (row->>'threePointersMade')::INTEGER > (row->>'fieldGoalsMade')::INTEGER
      OR (row->>'threePointersAttempted')::INTEGER > (row->>'fieldGoalsAttempted')::INTEGER
      OR (row->>'fieldGoalsMade')::INTEGER - (row->>'threePointersMade')::INTEGER
        > (row->>'fieldGoalsAttempted')::INTEGER - (row->>'threePointersAttempted')::INTEGER
      OR (row->>'freeThrowsMade')::INTEGER > (row->>'freeThrowsAttempted')::INTEGER
      OR (row->>'points')::INTEGER <> 2*(row->>'fieldGoalsMade')::INTEGER
        + (row->>'threePointersMade')::INTEGER + (row->>'freeThrowsMade')::INTEGER THEN RETURN false; END IF;
  END LOOP;
  IF (SELECT count(DISTINCT r->>'playerId') <> count(*) FROM jsonb_array_elements(p_result->'players') r)
    THEN RETURN false; END IF;
  FOREACH side IN ARRAY ARRAY['home','away'] LOOP
    IF (SELECT count(*) NOT BETWEEN 5 AND 15 OR sum((r->>'seconds')::INTEGER) <> elapsed * 5
      OR sum((r->>'points')::INTEGER) <> (p_result->>(side || 'Score'))::INTEGER
      OR sum((r->>'assists')::INTEGER) > sum((r->>'fieldGoalsMade')::INTEGER)
      FROM jsonb_array_elements(p_result->'players') r WHERE r->>'side' = side) THEN RETURN false; END IF;
  END LOOP;
  RETURN true;
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN RETURN false;
END;
$$;
REVOKE ALL ON FUNCTION public.is_valid_game_box_score(JSONB)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE UNIQUE INDEX scheduled_games_game_id_id_key ON public.scheduled_games(game_id, id);
CREATE TABLE public.game_box_scores (
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  scheduled_game_id UUID PRIMARY KEY,
  payload JSONB NOT NULL CHECK (public.is_valid_game_box_score(payload)),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (game_id, scheduled_game_id) REFERENCES public.scheduled_games(game_id, id) ON DELETE CASCADE
);
CREATE INDEX game_box_scores_game_id_idx ON public.game_box_scores(game_id);
ALTER TABLE public.game_box_scores ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.game_box_scores FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_box_scores TO authenticated, service_role;
CREATE POLICY game_box_scores_owner_read ON public.game_box_scores
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
      AND g.deleted_at IS NULL
  ));

CREATE FUNCTION public.simulate_fixture_box_score(p_fixture_id UUID)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE
  fixture public.scheduled_games%ROWTYPE;
  career public.games%ROWTYPE;
  home JSONB;
  away JSONB;
  available INTEGER;
  result JSONB;
BEGIN
  SELECT * INTO fixture FROM public.scheduled_games WHERE id = p_fixture_id FOR UPDATE;
  SELECT * INTO career FROM public.games WHERE id = fixture.game_id AND user_id = auth.uid()
    AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF fixture.status <> 'scheduled' THEN RAISE EXCEPTION 'Fixture already completed'; END IF;
  -- Legacy careers keep their established score-only simulation; never backfill past results.
  IF career.season_era_id <> 'modern' OR NOT EXISTS (
    SELECT 1 FROM public.game_attribute_materializations
      WHERE game_id = career.id AND season_year = career.season_year
  ) THEN RETURN NULL; END IF;
  SELECT count(*) INTO available FROM public.game_player_states s
    WHERE s.game_id = career.id AND s.team_id IN (fixture.home_team_id, fixture.away_team_id)
      AND s.is_active AND NOT s.is_injured;
  SELECT jsonb_agg(jsonb_build_object('playerId', s.player_id, 'playerName', p.full_name,
    'attributes', a.attributes) ORDER BY
    ((a.attributes->>'closeShot')::INTEGER + (a.attributes->>'threePointShot')::INTEGER
      + (a.attributes->>'interiorDefense')::INTEGER) DESC, s.player_id)
    FILTER (WHERE s.team_id = fixture.home_team_id),
    jsonb_agg(jsonb_build_object('playerId', s.player_id, 'playerName', p.full_name,
    'attributes', a.attributes) ORDER BY
    ((a.attributes->>'closeShot')::INTEGER + (a.attributes->>'threePointShot')::INTEGER
      + (a.attributes->>'interiorDefense')::INTEGER) DESC, s.player_id)
    FILTER (WHERE s.team_id = fixture.away_team_id)
  INTO home, away FROM public.game_player_states s
    JOIN public.players p ON p.id = s.player_id
    JOIN public.game_player_attributes a ON a.game_id = s.game_id AND a.player_id = s.player_id
      AND a.season_year = career.season_year
    WHERE s.game_id = career.id AND s.team_id IN (fixture.home_team_id, fixture.away_team_id)
      AND s.is_active AND NOT s.is_injured;
  IF coalesce(jsonb_array_length(home),0) + coalesce(jsonb_array_length(away),0) <> available
    THEN RAISE EXCEPTION 'Player attribute coverage is incomplete'; END IF;
  IF coalesce(jsonb_array_length(home),0) < 5 OR coalesce(jsonb_array_length(away),0) < 5
    THEN RAISE EXCEPTION 'At least five available players per team are required'; END IF;
  -- A career roster can include extra two-way players; dress at most fifteen per fixture.
  SELECT jsonb_agg(r ORDER BY n) INTO home
    FROM jsonb_array_elements(home) WITH ORDINALITY AS r(r,n) WHERE n <= 15;
  SELECT jsonb_agg(r ORDER BY n) INTO away
    FROM jsonb_array_elements(away) WITH ORDINALITY AS r(r,n) WHERE n <= 15;
  result := public.simulate_possession_game(home, away,
    career.id::TEXT || ':' || fixture.game_date::TEXT || ':' || fixture.home_team_id::TEXT || ':' || fixture.away_team_id::TEXT);
  INSERT INTO public.game_box_scores(game_id, scheduled_game_id, payload)
    VALUES (career.id, fixture.id, result);
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.simulate_fixture_box_score(UUID)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 045.

-- Canonical schema mirror for migration 046. Keep byte-identical below.
BEGIN;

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
  FOR v_match IN SELECT * FROM public.scheduled_games
    WHERE game_id = p_game_id AND game_date = v_new_date AND status = 'scheduled' ORDER BY id FOR UPDATE
  LOOP
    v_box_score := public.simulate_fixture_box_score(v_match.id);
    IF v_box_score IS NOT NULL THEN
      v_home_score := (v_box_score->>'homeScore')::SMALLINT;
      v_away_score := (v_box_score->>'awayScore')::SMALLINT;
    ELSE
      v_home_rating := public.get_simulation_team_rating(p_game_id, v_match.home_team_id);
      v_away_rating := public.get_simulation_team_rating(p_game_id, v_match.away_team_id);
      v_seed := ('x' || substr(md5(p_game_id::TEXT || ':' || v_new_date::TEXT || ':' ||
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
  IF v_count = 0 THEN new_date := v_new_date; season_complete := false; RETURN NEXT; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day_core(UUID, DATE)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 046.

-- Canonical schema mirror for migration 047. Keep byte-identical below.
BEGIN;

-- Keep the established validation rules and accept both stored engine versions.
ALTER FUNCTION public.is_valid_game_box_score(JSONB) RENAME TO is_valid_game_box_score_v1;
CREATE FUNCTION public.is_valid_game_box_score(p_result JSONB)
RETURNS BOOLEAN LANGUAGE sql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp AS $$
  SELECT CASE WHEN p_result->>'engineVersion' IN ('possessions-v1', 'possessions-v2')
    THEN public.is_valid_game_box_score_v1(jsonb_set(p_result, '{engineVersion}', '"possessions-v1"'))
    ELSE false END
$$;
REVOKE ALL ON FUNCTION public.is_valid_game_box_score(JSONB)
  FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE public.game_box_scores DROP CONSTRAINT game_box_scores_payload_check;
ALTER TABLE public.game_box_scores ADD CONSTRAINT game_box_scores_payload_check
  CHECK (public.is_valid_game_box_score(payload));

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
            weight := CASE WHEN i = ANY(offense) THEN 10 + (attrs[i]->>'offensiveRebound')::INTEGER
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
    'homeScore', home_score, 'awayScore', away_score, 'players', rows);
END;
$$;
REVOKE ALL ON FUNCTION public.simulate_possession_game(JSONB, JSONB, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
-- End canonical schema mirror for migration 047.

-- Canonical schema mirror for migration 048.
BEGIN;
-- Existing careers only have a single regular season; preserve all results and payloads.
ALTER TABLE public.scheduled_games ADD COLUMN season_year INTEGER;
ALTER TABLE public.scheduled_games ADD COLUMN competition_phase TEXT NOT NULL DEFAULT 'regular_season'
  CHECK (competition_phase IN ('regular_season', 'play_in', 'playoffs'));
UPDATE public.scheduled_games f SET season_year = g.season_year
  FROM public.games g WHERE g.id = f.game_id;
ALTER TABLE public.scheduled_games ALTER COLUMN season_year SET NOT NULL;
CREATE FUNCTION public.assign_fixture_season() RETURNS TRIGGER
LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
  IF NEW.season_year IS NULL THEN
    SELECT season_year INTO NEW.season_year FROM public.games WHERE id = NEW.game_id;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.assign_fixture_season() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER scheduled_games_assign_season BEFORE INSERT ON public.scheduled_games
  FOR EACH ROW EXECUTE FUNCTION public.assign_fixture_season();
CREATE INDEX scheduled_games_season_phase_idx
  ON public.scheduled_games(game_id, season_year, competition_phase);
CREATE FUNCTION public.get_player_season_statistics(p_game_id UUID, p_season_year INTEGER,
  p_phase TEXT DEFAULT 'regular_season') RETURNS JSONB
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp AS $$
  WITH fixtures AS (
    SELECT f.id, b.payload FROM public.scheduled_games f
    LEFT JOIN public.game_box_scores b ON b.game_id = f.game_id AND b.scheduled_game_id = f.id
    WHERE f.game_id = p_game_id AND f.season_year = p_season_year
      AND f.competition_phase = p_phase AND f.status = 'completed'
      AND EXISTS (SELECT 1 FROM public.games g WHERE g.id = f.game_id
        AND g.user_id = auth.uid() AND g.deleted_at IS NULL)
  ), appearances AS (
    SELECT f.id, p FROM fixtures f CROSS JOIN LATERAL jsonb_array_elements(f.payload->'players') p
    WHERE (p->>'seconds')::INTEGER > 0
  ), players AS (
    SELECT p->>'playerId' AS player_id, max(p->>'playerName') AS player_name,
      count(*) AS games_played FROM appearances GROUP BY p->>'playerId'
  ), totals AS (
    SELECT a.p->>'playerId' AS player_id, v.key, sum(v.value::BIGINT) AS total
    FROM appearances a CROSS JOIN LATERAL jsonb_each_text(a.p) v
    WHERE v.key IN ('seconds','fieldGoalsMade','fieldGoalsAttempted','threePointersMade',
      'threePointersAttempted','freeThrowsMade','freeThrowsAttempted','offensiveRebounds',
      'defensiveRebounds','assists','steals','blocks','turnovers','personalFouls','points')
    GROUP BY a.p->>'playerId', v.key
  ), rows AS (
    SELECT jsonb_build_object('playerId', p.player_id, 'playerName', p.player_name,
      'gamesPlayed', p.games_played, 'totals', jsonb_object_agg(t.key, t.total)) AS row
    FROM players p JOIN totals t USING (player_id)
    GROUP BY p.player_id, p.player_name, p.games_played
  )
  SELECT jsonb_build_object('completedGames', (SELECT count(*) FROM fixtures),
    'coveredGames', (SELECT count(payload) FROM fixtures),
    'players', coalesce((SELECT jsonb_agg(row ORDER BY row->>'playerId') FROM rows), '[]'::JSONB));
$$;
REVOKE ALL ON FUNCTION public.get_player_season_statistics(UUID, INTEGER, TEXT)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_player_season_statistics(UUID, INTEGER, TEXT) TO authenticated;
GRANT SELECT ON public.scheduled_games TO authenticated;
COMMIT;
-- End canonical schema mirror for migration 048.

-- Canonical schema mirror for migration 049.
BEGIN;

CREATE TABLE public.postseason_qualifications (
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  season_year INTEGER NOT NULL,
  team_id UUID NOT NULL REFERENCES public.teams(id),
  conference TEXT NOT NULL CHECK (conference IN ('East', 'West')),
  seed INTEGER NOT NULL CHECK (seed BETWEEN 1 AND 15),
  wins INTEGER NOT NULL CHECK (wins >= 0),
  losses INTEGER NOT NULL CHECK (losses >= 0),
  draw_order INTEGER NOT NULL CHECK (draw_order BETWEEN 1 AND 30),
  PRIMARY KEY (game_id, season_year, team_id),
  UNIQUE (game_id, season_year, conference, seed),
  UNIQUE (game_id, season_year, draw_order)
);
ALTER TABLE public.postseason_qualifications ENABLE ROW LEVEL SECURITY;
CREATE POLICY postseason_qualifications_owner ON public.postseason_qualifications
  FOR SELECT TO authenticated USING (EXISTS (
    SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid()
      AND g.deleted_at IS NULL
  ));
REVOKE ALL ON public.postseason_qualifications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.postseason_qualifications TO authenticated;

-- SQL counterpart of qualifyPostseason; parity is tested against the domain service.
CREATE FUNCTION public.rank_postseason_group(p_group JSONB, p_results JSONB, p_criterion INTEGER DEFAULT 0)
RETURNS JSONB LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE partitions JSONB; part JSONB; ranked JSONB := '[]';
BEGIN
  IF jsonb_array_length(p_group) < 2 THEN RETURN p_group; END IF;
  IF p_criterion > 4 THEN RAISE EXCEPTION 'Qualification lottery must be unique'; END IF;
  WITH metrics AS (
    SELECT t, CASE p_criterion
      WHEN 0 THEN (t->>'wins')::BIGINT
      WHEN 1 THEN (SELECT count(*) FROM jsonb_array_elements(p_results) r
        WHERE r->>'teamId' = t->>'teamId' AND (r->>'won')::BOOLEAN
          AND EXISTS (SELECT 1 FROM jsonb_array_elements(p_group) o WHERE o->>'teamId' = r->>'opponentId'))
      WHEN 2 THEN (t->>'conferenceWins')::BIGINT
      WHEN 3 THEN (t->>'differential')::BIGINT
      ELSE -(t->>'drawOrder')::BIGINT END AS n,
      greatest(1, CASE p_criterion
        WHEN 0 THEN (t->>'wins')::BIGINT + (t->>'losses')::BIGINT
        WHEN 1 THEN (SELECT count(*) FROM jsonb_array_elements(p_results) r
          WHERE r->>'teamId' = t->>'teamId'
            AND EXISTS (SELECT 1 FROM jsonb_array_elements(p_group) o WHERE o->>'teamId' = r->>'opponentId'))
        WHEN 2 THEN (t->>'conferenceGames')::BIGINT ELSE 1 END) AS d
    FROM jsonb_array_elements(p_group) t
  ), ordered AS (
    SELECT a.t, (SELECT count(*) FROM metrics b WHERE b.n * a.d > a.n * b.d) AS position
    FROM metrics a
  ), groups AS (
    SELECT position, jsonb_agg(t ORDER BY t->>'teamId') AS members FROM ordered GROUP BY position
  ) SELECT jsonb_agg(members ORDER BY position) INTO partitions FROM groups;
  IF jsonb_array_length(partitions) = 1 THEN
    RETURN public.rank_postseason_group(p_group, p_results, p_criterion + 1);
  END IF;
  FOR part IN SELECT value FROM jsonb_array_elements(partitions) LOOP
    ranked := ranked || public.rank_postseason_group(part, p_results, 1);
  END LOOP;
  RETURN ranked;
END;
$$;
REVOKE ALL ON FUNCTION public.rank_postseason_group(JSONB, JSONB, INTEGER)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.freeze_postseason_qualification(p_game_id UUID) RETURNS BOOLEAN
LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; participants JSONB; results JSONB; conf TEXT; ranked JSONB;
BEGIN
  SELECT * INTO STRICT g FROM public.games WHERE id = p_game_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.postseason_qualifications q
    WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN RETURN true; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.scheduled_games f WHERE f.game_id = g.id
      AND f.season_year = g.season_year AND f.competition_phase = 'regular_season')
    OR EXISTS (SELECT 1 FROM public.scheduled_games f WHERE f.game_id = g.id
      AND f.season_year = g.season_year AND f.competition_phase = 'regular_season'
      AND f.status <> 'completed') THEN RETURN false; END IF;
  IF EXISTS (SELECT 1 FROM public.scheduled_games f WHERE f.game_id = g.id
    AND f.season_year = g.season_year AND f.competition_phase = 'regular_season'
    AND (f.game_date > g.simulation_date OR f.home_score IS NULL OR f.away_score IS NULL
      OR f.home_score = f.away_score OR f.winner_team_id IS DISTINCT FROM
        CASE WHEN f.home_score > f.away_score THEN f.home_team_id ELSE f.away_team_id END))
  THEN RAISE EXCEPTION 'Regular-season results are incomplete or inconsistent'; END IF;
  IF (SELECT count(*) FROM public.league_standings s JOIN public.teams t ON t.id = s.team_id
    WHERE s.game_id = g.id) <> 30
    OR EXISTS (SELECT 1 FROM public.league_standings s JOIN public.teams t ON t.id = s.team_id
      WHERE s.game_id = g.id AND (t.conference IS NULL OR t.conference NOT IN ('East', 'West')))
    OR (SELECT count(*) FROM public.league_standings s JOIN public.teams t ON t.id = s.team_id
      WHERE s.game_id = g.id AND t.conference = 'East') <> 15
  THEN RAISE EXCEPTION 'Qualification requires 15 teams in each conference'; END IF;

  WITH appearances AS (
    SELECT f.home_team_id AS team_id, f.away_team_id AS opponent_id,
      f.home_score > f.away_score AS won, f.home_score - f.away_score AS differential
    FROM public.scheduled_games f WHERE f.game_id = g.id AND f.season_year = g.season_year
      AND f.competition_phase = 'regular_season'
    UNION ALL
    SELECT f.away_team_id, f.home_team_id, f.away_score > f.home_score, f.away_score - f.home_score
    FROM public.scheduled_games f WHERE f.game_id = g.id AND f.season_year = g.season_year
      AND f.competition_phase = 'regular_season'
  ), records AS (
    SELECT s.team_id, t.conference, s.wins, s.losses,
      row_number() OVER (ORDER BY md5(g.id::TEXT || ':' || g.season_year || ':' || s.team_id), s.team_id) AS draw_order,
      count(a.team_id) AS games, count(*) FILTER (WHERE a.won) AS actual_wins,
      count(*) FILTER (WHERE a.won AND opponent.conference = t.conference) AS conference_wins,
      count(*) FILTER (WHERE opponent.conference = t.conference) AS conference_games,
      coalesce(sum(a.differential), 0) AS differential
    FROM public.league_standings s JOIN public.teams t ON t.id = s.team_id
    LEFT JOIN appearances a ON a.team_id = s.team_id
    LEFT JOIN public.teams opponent ON opponent.id = a.opponent_id
    WHERE s.game_id = g.id GROUP BY s.team_id, t.conference, s.wins, s.losses
  ) SELECT (SELECT coalesce(jsonb_agg(jsonb_build_object('teamId', team_id,
      'opponentId', opponent_id, 'won', won)), '[]') FROM appearances),
    jsonb_agg(jsonb_build_object('teamId', team_id, 'conference', conference,
      'wins', wins, 'losses', losses, 'drawOrder', draw_order,
      'conferenceWins', conference_wins, 'conferenceGames', conference_games,
      'differential', differential, 'games', games, 'actualWins', actual_wins))
    INTO results, participants FROM records;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(participants) t
    WHERE (t->>'wins')::INTEGER <> (t->>'actualWins')::INTEGER
      OR (t->>'wins')::INTEGER + (t->>'losses')::INTEGER <> (t->>'games')::INTEGER)
  THEN RAISE EXCEPTION 'Standings do not match stored regular-season results'; END IF;

  FOREACH conf IN ARRAY ARRAY['East', 'West'] LOOP
    SELECT public.rank_postseason_group(jsonb_agg(t), results) INTO ranked
      FROM jsonb_array_elements(participants) t WHERE t->>'conference' = conf;
    INSERT INTO public.postseason_qualifications(game_id, season_year, team_id, conference, seed, wins, losses, draw_order)
    SELECT g.id, g.season_year, (t->>'teamId')::UUID, conf, position,
      (t->>'wins')::INTEGER, (t->>'losses')::INTEGER, (t->>'drawOrder')::INTEGER
    FROM jsonb_array_elements(ranked) WITH ORDINALITY AS ranked_teams(t, position);
  END LOOP;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.freeze_postseason_qualification(UUID)
  FROM PUBLIC, anon, authenticated, service_role;

-- Keep the existing sports/market transaction; freeze only after its complete result.
ALTER FUNCTION public.advance_simulation_day(UUID, DATE) RENAME TO advance_regular_season_day;
REVOKE ALL ON FUNCTION public.advance_regular_season_day(UUID, DATE)
  FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION public.advance_simulation_day(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (
  new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID,
  away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID,
  standing_team_id UUID, wins INTEGER, losses INTEGER
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; r RECORD; closed BOOLEAN; checked BOOLEAN := false;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF g.simulation_date IS DISTINCT FROM p_expected_date THEN
    new_date := g.simulation_date;
    season_complete := EXISTS (SELECT 1 FROM public.postseason_qualifications q
      WHERE q.game_id = g.id AND q.season_year = g.season_year);
    RETURN NEXT; RETURN;
  END IF;
  IF public.freeze_postseason_qualification(g.id) THEN
    new_date := g.simulation_date; season_complete := true; RETURN NEXT; RETURN;
  END IF;
  IF g.simulation_date >= make_date(g.season_year + 1, 4, 15) THEN
    RAISE EXCEPTION 'Regular-season schedule is incomplete at the simulation boundary';
  END IF;
  FOR r IN SELECT * FROM public.advance_regular_season_day(p_game_id, p_expected_date) LOOP
    IF NOT checked THEN
      closed := public.freeze_postseason_qualification(g.id);
      checked := true;
    END IF;
    RETURN QUERY SELECT r.new_date, closed, r.result_id, r.home_team_id, r.away_team_id,
      r.home_score, r.away_score, r.winner_team_id, r.standing_team_id, r.wins, r.losses;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day(UUID, DATE) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.advance_simulation_day(UUID, DATE) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 049.

-- Canonical schema mirror for migration 050.
BEGIN;

CREATE TABLE public.postseason_play_in_games (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  conference TEXT NOT NULL CHECK (conference IN ('East', 'West')),
  stage TEXT NOT NULL CHECK (stage IN ('seven_eight', 'nine_ten', 'eighth_seed')),
  scheduled_game_id UUID NOT NULL UNIQUE,
  PRIMARY KEY (game_id, season_year, conference, stage),
  FOREIGN KEY (game_id, scheduled_game_id) REFERENCES public.scheduled_games(game_id, id) ON DELETE CASCADE
);
CREATE TABLE public.postseason_playoff_seeds (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  team_id UUID NOT NULL,
  conference TEXT NOT NULL CHECK (conference IN ('East', 'West')),
  seed INTEGER NOT NULL CHECK (seed BETWEEN 1 AND 8),
  PRIMARY KEY (game_id, season_year, conference, seed),
  UNIQUE (game_id, season_year, team_id),
  FOREIGN KEY (game_id, season_year, team_id)
    REFERENCES public.postseason_qualifications(game_id, season_year, team_id) ON DELETE CASCADE
);
ALTER TABLE public.postseason_play_in_games ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.postseason_playoff_seeds ENABLE ROW LEVEL SECURITY;
CREATE POLICY play_in_owner ON public.postseason_play_in_games FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
CREATE POLICY playoff_seeds_owner ON public.postseason_playoff_seeds FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
REVOKE ALL ON public.postseason_play_in_games, public.postseason_playoff_seeds FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.postseason_play_in_games, public.postseason_playoff_seeds TO authenticated;

CREATE FUNCTION public.prepare_play_in(p_game_id UUID) RETURNS VOID
LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; conf TEXT; pairing INTEGER; home_id UUID; away_id UUID;
  fixture_id UUID; first_game public.scheduled_games%ROWTYPE; second_game public.scheduled_games%ROWTYPE;
  last_game public.scheduled_games%ROWTYPE;
BEGIN
  SELECT * INTO STRICT g FROM public.games WHERE id = p_game_id FOR UPDATE;
  IF (SELECT count(*) FROM public.postseason_qualifications q
    WHERE q.game_id = g.id AND q.season_year = g.season_year) <> 30
  THEN RAISE EXCEPTION 'Frozen regular-season qualification required'; END IF;
  INSERT INTO public.postseason_playoff_seeds(game_id, season_year, team_id, conference, seed)
    SELECT q.game_id, q.season_year, q.team_id, q.conference, q.seed
    FROM public.postseason_qualifications q WHERE q.game_id = g.id AND q.season_year = g.season_year AND q.seed <= 6
    ON CONFLICT DO NOTHING;
  FOREACH conf IN ARRAY ARRAY['East', 'West'] LOOP
    FOREACH pairing IN ARRAY ARRAY[7, 9] LOOP
      IF NOT EXISTS (SELECT 1 FROM public.postseason_play_in_games p WHERE p.game_id = g.id
        AND p.season_year = g.season_year AND p.conference = conf
        AND p.stage = CASE WHEN pairing = 7 THEN 'seven_eight' ELSE 'nine_ten' END) THEN
        SELECT q.team_id INTO STRICT home_id FROM public.postseason_qualifications q
          WHERE q.game_id = g.id AND q.season_year = g.season_year AND q.conference = conf AND q.seed = pairing;
        SELECT q.team_id INTO STRICT away_id FROM public.postseason_qualifications q
          WHERE q.game_id = g.id AND q.season_year = g.season_year AND q.conference = conf AND q.seed = pairing + 1;
        INSERT INTO public.scheduled_games(game_id, season_year, competition_phase, game_date, home_team_id, away_team_id)
          VALUES (g.id, g.season_year, 'play_in', g.simulation_date + 2, home_id, away_id) RETURNING id INTO fixture_id;
        INSERT INTO public.postseason_play_in_games VALUES (g.id, g.season_year, conf,
          CASE WHEN pairing = 7 THEN 'seven_eight' ELSE 'nine_ten' END, fixture_id);
      END IF;
    END LOOP;
    SELECT f.* INTO STRICT first_game FROM public.scheduled_games f JOIN public.postseason_play_in_games p
      ON p.scheduled_game_id = f.id WHERE p.game_id = g.id AND p.season_year = g.season_year
        AND p.conference = conf AND p.stage = 'seven_eight';
    SELECT f.* INTO STRICT second_game FROM public.scheduled_games f JOIN public.postseason_play_in_games p
      ON p.scheduled_game_id = f.id WHERE p.game_id = g.id AND p.season_year = g.season_year
        AND p.conference = conf AND p.stage = 'nine_ten';
    IF first_game.status <> 'completed' OR second_game.status <> 'completed' THEN CONTINUE; END IF;
    INSERT INTO public.postseason_playoff_seeds VALUES (g.id, g.season_year, first_game.winner_team_id, conf, 7)
      ON CONFLICT DO NOTHING;
    IF NOT EXISTS (SELECT 1 FROM public.postseason_play_in_games p WHERE p.game_id = g.id
      AND p.season_year = g.season_year AND p.conference = conf AND p.stage = 'eighth_seed') THEN
      home_id := CASE WHEN first_game.winner_team_id = first_game.home_team_id
        THEN first_game.away_team_id ELSE first_game.home_team_id END;
      INSERT INTO public.scheduled_games(game_id, season_year, competition_phase, game_date, home_team_id, away_team_id)
        VALUES (g.id, g.season_year, 'play_in', greatest(first_game.game_date, second_game.game_date) + 2,
          home_id, second_game.winner_team_id) RETURNING id INTO fixture_id;
      INSERT INTO public.postseason_play_in_games VALUES (g.id, g.season_year, conf, 'eighth_seed', fixture_id);
    END IF;
    SELECT f.* INTO STRICT last_game FROM public.scheduled_games f JOIN public.postseason_play_in_games p
      ON p.scheduled_game_id = f.id WHERE p.game_id = g.id AND p.season_year = g.season_year
        AND p.conference = conf AND p.stage = 'eighth_seed';
    IF last_game.status = 'completed' THEN
      INSERT INTO public.postseason_playoff_seeds VALUES (g.id, g.season_year, last_game.winner_team_id, conf, 8)
        ON CONFLICT DO NOTHING;
    END IF;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.prepare_play_in(UUID) FROM PUBLIC, anon, authenticated, service_role;

ALTER FUNCTION public.advance_simulation_day(UUID, DATE) RENAME TO advance_qualification_day;
REVOKE ALL ON FUNCTION public.advance_qualification_day(UUID, DATE) FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION public.advance_simulation_day(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (
  new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID,
  away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID,
  standing_team_id UUID, wins INTEGER, losses INTEGER
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; r RECORD; f public.scheduled_games%ROWTYPE;
  matches public.scheduled_games[] := ARRAY[]::public.scheduled_games[];
  box_score JSONB; seed BIGINT; home_rating SMALLINT; away_rating SMALLINT; checked BOOLEAN := false;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  -- shortcut: stop at sixteen playoff seeds; replace when playoff-series progression is installed.
  season_complete := (SELECT count(*) = 16 FROM public.postseason_playoff_seeds s
    WHERE s.game_id = g.id AND s.season_year = g.season_year);
  IF g.simulation_date IS DISTINCT FROM p_expected_date OR season_complete THEN
    new_date := g.simulation_date; RETURN NEXT; RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.postseason_qualifications q
    WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN
    FOR r IN SELECT * FROM public.advance_qualification_day(p_game_id, p_expected_date) LOOP
      IF NOT checked AND EXISTS (SELECT 1 FROM public.postseason_qualifications q
        WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN
        PERFORM public.prepare_play_in(g.id); checked := true;
      END IF;
      RETURN QUERY SELECT r.new_date, false, r.result_id, r.home_team_id, r.away_team_id,
        r.home_score, r.away_score, r.winner_team_id, r.standing_team_id, r.wins, r.losses;
    END LOOP;
    RETURN;
  END IF;
  PERFORM public.prepare_play_in(g.id);
  new_date := g.simulation_date + 1;
  IF EXISTS (SELECT 1 FROM public.scheduled_games fixture JOIN public.postseason_play_in_games p
    ON p.scheduled_game_id = fixture.id WHERE p.game_id = g.id AND p.season_year = g.season_year
    AND fixture.status = 'scheduled' AND fixture.game_date < new_date)
  THEN RAISE EXCEPTION 'Play-in schedule is behind the simulation clock'; END IF;
  FOR f IN SELECT fixture.* FROM public.scheduled_games fixture JOIN public.postseason_play_in_games p
    ON p.scheduled_game_id = fixture.id WHERE p.game_id = g.id AND p.season_year = g.season_year
    AND fixture.game_date = new_date AND fixture.status = 'scheduled' ORDER BY fixture.id FOR UPDATE OF fixture
  LOOP
    box_score := public.simulate_fixture_box_score(f.id);
    IF box_score IS NOT NULL THEN
      f.home_score := (box_score->>'homeScore')::SMALLINT;
      f.away_score := (box_score->>'awayScore')::SMALLINT;
    ELSE
      home_rating := public.get_simulation_team_rating(g.id, f.home_team_id);
      away_rating := public.get_simulation_team_rating(g.id, f.away_team_id);
      seed := ('x' || substr(md5(g.id::TEXT || ':' || new_date::TEXT || ':' || f.home_team_id::TEXT || ':' || f.away_team_id::TEXT), 1, 8))::bit(32)::BIGINT;
      f.home_score := greatest(70, round(105 + (home_rating + 3 - 75) * 0.55 + (mod(abs(seed), 2400) / 100.0 - 12)));
      f.away_score := greatest(70, round(105 + (away_rating - 75) * 0.55 + (mod(abs(seed / 2400), 2400) / 100.0 - 12)));
      IF f.home_score = f.away_score THEN f.away_score := f.away_score - 1; END IF;
    END IF;
    f.winner_team_id := CASE WHEN f.home_score > f.away_score THEN f.home_team_id ELSE f.away_team_id END;
    UPDATE public.scheduled_games SET status = 'completed', home_score = f.home_score,
      away_score = f.away_score, winner_team_id = f.winner_team_id WHERE id = f.id;
    matches := array_append(matches, f);
  END LOOP;
  UPDATE public.games SET simulation_date = new_date, updated_at = now() WHERE id = g.id;
  PERFORM public.prepare_play_in(g.id);
  season_complete := (SELECT count(*) = 16 FROM public.postseason_playoff_seeds s
    WHERE s.game_id = g.id AND s.season_year = g.season_year);
  FOREACH f IN ARRAY matches LOOP
    result_id := f.id; home_team_id := f.home_team_id; away_team_id := f.away_team_id;
    home_score := f.home_score; away_score := f.away_score; winner_team_id := f.winner_team_id;
    RETURN NEXT;
  END LOOP;
  IF cardinality(matches) = 0 THEN RETURN NEXT; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.advance_simulation_day(UUID, DATE) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.advance_simulation_day(UUID, DATE) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 050.

-- Canonical schema mirror for migration 051.
BEGIN;

-- Legacy imports left these NULL; the UI fallback never persisted its conference map.
UPDATE public.teams AS team
SET conference = canonical.conference
FROM (VALUES
  ('East', ARRAY['ATL','BOS','BKN','CHA','CHI','CLE','DET','IND','MIA','MIL','NYK','ORL','PHI','TOR','WAS']),
  ('West', ARRAY['DAL','DEN','GSW','HOU','LAC','LAL','MEM','MIN','NOP','OKC','PHX','POR','SAC','SAS','UTA'])
) AS canonical(conference, abbreviations)
WHERE team.abbreviation = ANY(canonical.abbreviations)
  AND nullif(btrim(team.conference), '') IS NULL;

COMMIT;
-- End canonical schema mirror for migration 051.

-- Canonical schema mirror for migration 052.
BEGIN;

CREATE TABLE public.postseason_series (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  season_year INTEGER NOT NULL,
  round INTEGER NOT NULL CHECK (round BETWEEN 1 AND 4),
  conference TEXT NOT NULL CHECK (conference IN ('East', 'West', 'Finals')),
  bracket_slot INTEGER NOT NULL CHECK (bracket_slot BETWEEN 1 AND 4),
  home_team_id UUID NOT NULL,
  away_team_id UUID NOT NULL,
  home_wins INTEGER NOT NULL DEFAULT 0 CHECK (home_wins BETWEEN 0 AND 4),
  away_wins INTEGER NOT NULL DEFAULT 0 CHECK (away_wins BETWEEN 0 AND 4),
  winner_team_id UUID,
  UNIQUE (game_id, id),
  UNIQUE (game_id, season_year, round, conference, bracket_slot),
  FOREIGN KEY (game_id, season_year, home_team_id)
    REFERENCES public.postseason_playoff_seeds(game_id, season_year, team_id),
  FOREIGN KEY (game_id, season_year, away_team_id)
    REFERENCES public.postseason_playoff_seeds(game_id, season_year, team_id),
  CHECK (home_team_id <> away_team_id),
  CHECK ((round = 4 AND conference = 'Finals' AND bracket_slot = 1)
    OR (round < 4 AND conference <> 'Finals' AND bracket_slot <= power(2, 3 - round))),
  CHECK ((winner_team_id IS NULL AND home_wins < 4 AND away_wins < 4)
    OR (winner_team_id IS NOT NULL AND winner_team_id = home_team_id AND home_wins = 4 AND away_wins < 4)
    OR (winner_team_id IS NOT NULL AND winner_team_id = away_team_id AND away_wins = 4 AND home_wins < 4))
);
CREATE TABLE public.postseason_series_games (
  game_id UUID NOT NULL,
  series_id UUID NOT NULL,
  game_number INTEGER NOT NULL CHECK (game_number BETWEEN 1 AND 7),
  scheduled_game_id UUID NOT NULL UNIQUE,
  PRIMARY KEY (series_id, game_number),
  FOREIGN KEY (game_id, series_id) REFERENCES public.postseason_series(game_id, id) ON DELETE CASCADE,
  FOREIGN KEY (game_id, scheduled_game_id) REFERENCES public.scheduled_games(game_id, id) ON DELETE CASCADE
);
CREATE TABLE public.postseason_results (
  game_id UUID NOT NULL REFERENCES public.games(id) ON DELETE CASCADE,
  season_year INTEGER NOT NULL,
  finals_series_id UUID NOT NULL,
  champion_team_id UUID NOT NULL,
  runner_up_team_id UUID NOT NULL,
  completed_on DATE NOT NULL,
  PRIMARY KEY (game_id, season_year),
  FOREIGN KEY (game_id, finals_series_id) REFERENCES public.postseason_series(game_id, id),
  FOREIGN KEY (game_id, season_year, champion_team_id)
    REFERENCES public.postseason_playoff_seeds(game_id, season_year, team_id),
  FOREIGN KEY (game_id, season_year, runner_up_team_id)
    REFERENCES public.postseason_playoff_seeds(game_id, season_year, team_id),
  CHECK (champion_team_id <> runner_up_team_id)
);
ALTER TABLE public.postseason_series ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.postseason_series_games ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.postseason_results ENABLE ROW LEVEL SECURITY;
CREATE POLICY series_owner ON public.postseason_series FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
CREATE POLICY series_games_owner ON public.postseason_series_games FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
CREATE POLICY postseason_results_owner ON public.postseason_results FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
REVOKE ALL ON public.postseason_series, public.postseason_series_games, public.postseason_results
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.postseason_series, public.postseason_series_games, public.postseason_results TO authenticated;

CREATE FUNCTION public.prepare_playoffs(p_game_id UUID) RETURNS VOID
LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; s public.postseason_series%ROWTYPE;
  r INTEGER; conf TEXT; slot INTEGER; home_id UUID; away_id UUID; candidate UUID[];
  seed_a INTEGER; seed_b INTEGER; hw INTEGER; aw INTEGER; n INTEGER;
  fixture_id UUID; last_date DATE; round_end DATE;
BEGIN
  SELECT * INTO STRICT g FROM public.games WHERE id = p_game_id FOR UPDATE;
  IF (SELECT count(*) FROM public.postseason_playoff_seeds p
    WHERE p.game_id = g.id AND p.season_year = g.season_year) <> 16 THEN RETURN; END IF;

  FOR s IN SELECT * FROM public.postseason_series p
    WHERE p.game_id = g.id AND p.season_year = g.season_year AND p.winner_team_id IS NULL
  LOOP
    SELECT count(*) FILTER (WHERE f.winner_team_id = s.home_team_id),
      count(*) FILTER (WHERE f.winner_team_id = s.away_team_id) INTO hw, aw
      FROM public.postseason_series_games link JOIN public.scheduled_games f ON f.id = link.scheduled_game_id
      WHERE link.series_id = s.id AND f.status = 'completed';
    UPDATE public.postseason_series SET home_wins = hw, away_wins = aw,
      winner_team_id = CASE WHEN hw = 4 THEN s.home_team_id WHEN aw = 4 THEN s.away_team_id END
      WHERE id = s.id;
  END LOOP;

  FOR r IN 1..4 LOOP
    IF r > 1 AND (SELECT count(*) FROM public.postseason_series p WHERE p.game_id = g.id
      AND p.season_year = g.season_year AND p.round = r - 1 AND p.winner_team_id IS NOT NULL)
      <> power(2, 5 - r) THEN EXIT; END IF;
    FOREACH conf IN ARRAY CASE WHEN r = 4 THEN ARRAY['Finals'] ELSE ARRAY['East', 'West'] END LOOP
      FOR slot IN 1..CASE WHEN r = 4 THEN 1 ELSE power(2, 3 - r)::INTEGER END LOOP
        IF EXISTS (SELECT 1 FROM public.postseason_series p WHERE p.game_id = g.id
          AND p.season_year = g.season_year AND p.round = r AND p.conference = conf AND p.bracket_slot = slot)
          THEN CONTINUE; END IF;
        IF r = 1 THEN
          seed_a := (ARRAY[1,4,2,3])[slot]; seed_b := 9 - seed_a;
          SELECT p.team_id INTO STRICT home_id FROM public.postseason_playoff_seeds p
            WHERE p.game_id = g.id AND p.season_year = g.season_year AND p.conference = conf AND p.seed = seed_a;
          SELECT p.team_id INTO STRICT away_id FROM public.postseason_playoff_seeds p
            WHERE p.game_id = g.id AND p.season_year = g.season_year AND p.conference = conf AND p.seed = seed_b;
        ELSE
          SELECT array_agg(p.winner_team_id ORDER BY p.conference, p.bracket_slot) INTO candidate
            FROM public.postseason_series p WHERE p.game_id = g.id AND p.season_year = g.season_year
            AND p.round = r - 1 AND (r = 4 OR (p.conference = conf AND p.bracket_slot IN (slot * 2 - 1, slot * 2)));
          IF r < 4 THEN
            SELECT array_agg(p.team_id ORDER BY p.seed) INTO candidate FROM public.postseason_playoff_seeds p
              WHERE p.game_id = g.id AND p.season_year = g.season_year AND p.team_id = ANY(candidate);
          ELSE
            -- Finals use regular-season record, head-to-head, differential, then frozen lottery order.
            SELECT array_agg(q.team_id ORDER BY
              coalesce(q.wins::NUMERIC / nullif(q.wins + q.losses, 0), 0) DESC,
              (SELECT count(*) FROM public.scheduled_games f WHERE f.game_id = g.id AND f.season_year = g.season_year
                AND f.competition_phase = 'regular_season' AND f.status = 'completed' AND f.winner_team_id = q.team_id
                AND f.home_team_id = ANY(candidate) AND f.away_team_id = ANY(candidate)) DESC,
              (SELECT coalesce(sum(CASE WHEN f.home_team_id = q.team_id THEN f.home_score - f.away_score
                ELSE f.away_score - f.home_score END), 0) FROM public.scheduled_games f
                WHERE f.game_id = g.id AND f.season_year = g.season_year AND f.competition_phase = 'regular_season'
                AND f.status = 'completed' AND q.team_id IN (f.home_team_id, f.away_team_id)) DESC,
              q.draw_order) INTO candidate FROM public.postseason_qualifications q
              WHERE q.game_id = g.id AND q.season_year = g.season_year AND q.team_id = ANY(candidate);
          END IF;
          home_id := candidate[1]; away_id := candidate[2];
        END IF;
        INSERT INTO public.postseason_series(game_id, season_year, round, conference, bracket_slot, home_team_id, away_team_id)
          VALUES (g.id, g.season_year, r, conf, slot, home_id, away_id);
      END LOOP;
    END LOOP;
  END LOOP;

  FOR s IN SELECT * FROM public.postseason_series p WHERE p.game_id = g.id
    AND p.season_year = g.season_year AND p.winner_team_id IS NULL
  LOOP
    IF EXISTS (SELECT 1 FROM public.postseason_series_games link JOIN public.scheduled_games f
      ON f.id = link.scheduled_game_id WHERE link.series_id = s.id AND f.status = 'scheduled') THEN CONTINUE; END IF;
    SELECT count(*) + 1, max(f.game_date) INTO n, last_date FROM public.postseason_series_games link
      JOIN public.scheduled_games f ON f.id = link.scheduled_game_id WHERE link.series_id = s.id;
    IF n = 1 THEN
      SELECT max(f.game_date) INTO round_end FROM public.scheduled_games f WHERE f.game_id = g.id
        AND f.season_year = g.season_year AND (CASE WHEN s.round = 1 THEN f.competition_phase = 'play_in'
          ELSE EXISTS (SELECT 1 FROM public.postseason_series_games link JOIN public.postseason_series prev
            ON prev.id = link.series_id WHERE link.scheduled_game_id = f.id AND prev.round = s.round - 1) END);
      last_date := greatest(g.simulation_date, round_end);
    END IF;
    home_id := CASE WHEN n IN (1,2,5,7) THEN s.home_team_id ELSE s.away_team_id END;
    away_id := CASE WHEN n IN (1,2,5,7) THEN s.away_team_id ELSE s.home_team_id END;
    INSERT INTO public.scheduled_games(game_id, season_year, competition_phase, game_date, home_team_id, away_team_id)
      VALUES (g.id, g.season_year, 'playoffs', last_date + 2, home_id, away_id) RETURNING id INTO fixture_id;
    INSERT INTO public.postseason_series_games VALUES (g.id, s.id, n, fixture_id);
  END LOOP;

  INSERT INTO public.postseason_results(game_id, season_year, finals_series_id, champion_team_id, runner_up_team_id, completed_on)
    SELECT g.id, g.season_year, p.id, p.winner_team_id,
      CASE WHEN p.winner_team_id = p.home_team_id THEN p.away_team_id ELSE p.home_team_id END, g.simulation_date
    FROM public.postseason_series p WHERE p.game_id = g.id AND p.season_year = g.season_year
      AND p.round = 4 AND p.winner_team_id IS NOT NULL ON CONFLICT DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION public.prepare_playoffs(UUID) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.advance_simulation_day(p_game_id UUID, p_expected_date DATE)
RETURNS TABLE (
  new_date DATE, season_complete BOOLEAN, result_id UUID, home_team_id UUID,
  away_team_id UUID, home_score SMALLINT, away_score SMALLINT, winner_team_id UUID,
  standing_team_id UUID, wins INTEGER, losses INTEGER
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; r RECORD; f public.scheduled_games%ROWTYPE;
  matches public.scheduled_games[] := ARRAY[]::public.scheduled_games[];
  box_score JSONB; seed BIGINT; home_rating SMALLINT; away_rating SMALLINT; checked BOOLEAN := false;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  season_complete := EXISTS (SELECT 1 FROM public.postseason_results p WHERE p.game_id = g.id AND p.season_year = g.season_year);
  IF g.simulation_date IS DISTINCT FROM p_expected_date OR season_complete THEN
    new_date := g.simulation_date; RETURN NEXT; RETURN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.postseason_qualifications q
    WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN
    FOR r IN SELECT * FROM public.advance_qualification_day(p_game_id, p_expected_date) LOOP
      IF NOT checked AND EXISTS (SELECT 1 FROM public.postseason_qualifications q
        WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN
        PERFORM public.prepare_play_in(g.id); checked := true;
      END IF;
      RETURN QUERY SELECT r.new_date, false, r.result_id, r.home_team_id, r.away_team_id,
        r.home_score, r.away_score, r.winner_team_id, r.standing_team_id, r.wins, r.losses;
    END LOOP;
    RETURN;
  END IF;
  PERFORM public.prepare_play_in(g.id);
  PERFORM public.prepare_playoffs(g.id);
  new_date := g.simulation_date + 1;
  IF EXISTS (SELECT 1 FROM public.scheduled_games fixture WHERE fixture.game_id = g.id
    AND fixture.season_year = g.season_year AND fixture.competition_phase IN ('play_in', 'playoffs')
    AND fixture.status = 'scheduled' AND fixture.game_date < new_date)
  THEN RAISE EXCEPTION 'Postseason schedule is behind the simulation clock'; END IF;
  FOR f IN SELECT fixture.* FROM public.scheduled_games fixture WHERE fixture.game_id = g.id
    AND fixture.season_year = g.season_year AND fixture.competition_phase IN ('play_in', 'playoffs')
    AND fixture.game_date = new_date AND fixture.status = 'scheduled' ORDER BY fixture.id FOR UPDATE
  LOOP
    box_score := public.simulate_fixture_box_score(f.id);
    IF box_score IS NOT NULL THEN
      f.home_score := (box_score->>'homeScore')::SMALLINT;
      f.away_score := (box_score->>'awayScore')::SMALLINT;
    ELSE
      home_rating := public.get_simulation_team_rating(g.id, f.home_team_id);
      away_rating := public.get_simulation_team_rating(g.id, f.away_team_id);
      seed := ('x' || substr(md5(g.id::TEXT || ':' || new_date::TEXT || ':' || f.home_team_id::TEXT || ':' || f.away_team_id::TEXT), 1, 8))::bit(32)::BIGINT;
      f.home_score := greatest(70, round(105 + (home_rating + 3 - 75) * 0.55 + (mod(abs(seed), 2400) / 100.0 - 12)));
      f.away_score := greatest(70, round(105 + (away_rating - 75) * 0.55 + (mod(abs(seed / 2400), 2400) / 100.0 - 12)));
      IF f.home_score = f.away_score THEN f.away_score := f.away_score - 1; END IF;
    END IF;
    f.winner_team_id := CASE WHEN f.home_score > f.away_score THEN f.home_team_id ELSE f.away_team_id END;
    UPDATE public.scheduled_games SET status = 'completed', home_score = f.home_score,
      away_score = f.away_score, winner_team_id = f.winner_team_id WHERE id = f.id;
    matches := array_append(matches, f);
  END LOOP;
  UPDATE public.games SET simulation_date = new_date, updated_at = now() WHERE id = g.id;
  PERFORM public.prepare_play_in(g.id);
  PERFORM public.prepare_playoffs(g.id);
  season_complete := EXISTS (SELECT 1 FROM public.postseason_results p WHERE p.game_id = g.id AND p.season_year = g.season_year);
  FOREACH f IN ARRAY matches LOOP
    result_id := f.id; home_team_id := f.home_team_id; away_team_id := f.away_team_id;
    home_score := f.home_score; away_score := f.away_score; winner_team_id := f.winner_team_id;
    RETURN NEXT;
  END LOOP;
  IF cardinality(matches) = 0 THEN RETURN NEXT; END IF;
END;
$$;

CREATE FUNCTION public.get_postseason_state(p_game_id UUID) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; result JSONB;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid() AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  SELECT jsonb_build_object(
    'phase', CASE WHEN EXISTS (SELECT 1 FROM public.postseason_results p WHERE p.game_id = g.id AND p.season_year = g.season_year) THEN 'complete'
      WHEN (SELECT count(*) FROM public.postseason_playoff_seeds p WHERE p.game_id = g.id AND p.season_year = g.season_year) = 16 THEN 'playoffs'
      WHEN EXISTS (SELECT 1 FROM public.postseason_qualifications q WHERE q.game_id = g.id AND q.season_year = g.season_year) THEN 'play_in'
      ELSE 'regular_season' END,
    'championTeamId', (SELECT p.champion_team_id FROM public.postseason_results p WHERE p.game_id = g.id AND p.season_year = g.season_year),
    'runnerUpTeamId', (SELECT p.runner_up_team_id FROM public.postseason_results p WHERE p.game_id = g.id AND p.season_year = g.season_year),
    'qualification', coalesce((SELECT jsonb_agg(jsonb_build_object('teamId',q.team_id,'conference',q.conference,'seed',q.seed) ORDER BY q.conference,q.seed)
      FROM public.postseason_qualifications q WHERE q.game_id = g.id AND q.season_year = g.season_year),'[]'::JSONB),
    'playoffSeeds', coalesce((SELECT jsonb_agg(jsonb_build_object('teamId',p.team_id,'conference',p.conference,'seed',p.seed) ORDER BY p.conference,p.seed)
      FROM public.postseason_playoff_seeds p WHERE p.game_id = g.id AND p.season_year = g.season_year),'[]'::JSONB),
    'series', coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'round',p.round,'conference',p.conference,'bracketSlot',p.bracket_slot,
      'homeTeamId',p.home_team_id,'awayTeamId',p.away_team_id,'homeWins',p.home_wins,'awayWins',p.away_wins,'winnerTeamId',p.winner_team_id)
      ORDER BY p.round,p.conference,p.bracket_slot) FROM public.postseason_series p WHERE p.game_id = g.id AND p.season_year = g.season_year),'[]'::JSONB),
    'games', coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'seriesId',link.series_id,'stage',pi.stage,
      'conference',coalesce(p.conference,pi.conference),'gameNumber',link.game_number,'gameDate',f.game_date,
      'homeTeamId',f.home_team_id,'awayTeamId',f.away_team_id,'homeScore',f.home_score,'awayScore',f.away_score,
      'winnerTeamId',f.winner_team_id,'status',f.status) ORDER BY f.game_date,f.id)
      FROM public.scheduled_games f LEFT JOIN public.postseason_series_games link ON link.scheduled_game_id = f.id
      LEFT JOIN public.postseason_series p ON p.id = link.series_id
      LEFT JOIN public.postseason_play_in_games pi ON pi.scheduled_game_id = f.id
      WHERE f.game_id = g.id AND f.season_year = g.season_year AND (p.id IS NOT NULL OR pi.scheduled_game_id IS NOT NULL)),'[]'::JSONB)
  ) INTO result;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_postseason_state(UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_postseason_state(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 052.

-- Canonical schema mirror for migration 053. Keep byte-identical below.
BEGIN;

CREATE TABLE public.game_offseasons (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  entered_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (game_id, season_year),
  FOREIGN KEY (game_id, season_year)
    REFERENCES public.postseason_results(game_id, season_year) ON DELETE CASCADE
);
ALTER TABLE public.game_offseasons ENABLE ROW LEVEL SECURITY;
CREATE POLICY game_offseasons_owner ON public.game_offseasons FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g
    WHERE g.id = game_id AND g.user_id = auth.uid() AND g.deleted_at IS NULL));
REVOKE ALL ON public.game_offseasons FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_offseasons TO authenticated;

CREATE FUNCTION public.enter_offseason(p_game_id UUID, p_season_year INTEGER) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; entry public.game_offseasons%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid()
    AND status = 'active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF p_season_year IS NULL OR g.season_year IS DISTINCT FROM p_season_year THEN
    RAISE EXCEPTION 'Season year does not match the current season';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.postseason_results p
    WHERE p.game_id = g.id AND p.season_year = g.season_year) THEN
    RAISE EXCEPTION 'Completed championship required';
  END IF;
  INSERT INTO public.game_offseasons(game_id, season_year) VALUES (g.id, g.season_year)
    ON CONFLICT (game_id, season_year) DO NOTHING;
  SELECT * INTO STRICT entry FROM public.game_offseasons
    WHERE game_id = g.id AND season_year = g.season_year;
  RETURN jsonb_build_object('seasonYear', entry.season_year, 'enteredAt', entry.entered_at);
END;
$$;
REVOKE ALL ON FUNCTION public.enter_offseason(UUID, INTEGER) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.enter_offseason(UUID, INTEGER) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 053.

-- Canonical schema mirror for migration 054. Keep byte-identical below.
BEGIN;

CREATE TABLE public.game_offseason_contracts (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  player_id UUID NOT NULL REFERENCES public.players(id) ON DELETE RESTRICT,
  team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE RESTRICT,
  classification TEXT NOT NULL CHECK (classification IN ('expiring','team_option','player_option')),
  next_salary BIGINT,
  evidence JSONB NOT NULL,
  prepared_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  decision TEXT CHECK (decision IN ('exercise','decline')),
  decided_at TIMESTAMPTZ,
  PRIMARY KEY (game_id,season_year,player_id),
  FOREIGN KEY (game_id,season_year) REFERENCES public.game_offseasons ON DELETE CASCADE,
  CHECK ((decision IS NULL) = (decided_at IS NULL)),
  CHECK (decision IS NULL OR classification='team_option')
);
ALTER TABLE public.game_offseason_contracts ENABLE ROW LEVEL SECURITY;
CREATE POLICY game_offseason_contracts_owner ON public.game_offseason_contracts FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id=game_id
    AND g.user_id=auth.uid() AND g.deleted_at IS NULL));
REVOKE ALL ON public.game_offseason_contracts FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.game_offseason_contracts TO authenticated;

-- Private classifier: simulated agreements override canonical identities, which override legacy rows.
CREATE FUNCTION public.offseason_contract_evidence(p_game_id UUID,p_season_year INTEGER)
RETURNS TABLE(player_id UUID,team_id UUID,classification TEXT,next_salary BIGINT,evidence JSONB)
LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
WITH source AS (
  SELECT s.player_id,s.team_id,to_jsonb(r) runtime,to_jsonb(i) identity,
    to_jsonb(a) agreement,to_jsonb(c) legacy,
    (SELECT coalesce(jsonb_agg(to_jsonb(cs) ORDER BY cs.start_year,cs.id),'[]')
      FROM public.game_contract_seasons cs WHERE cs.agreement_id=a.id) seasons,
    n.option_kind,n.salary_amount,n.matches
  FROM public.games g JOIN public.game_player_states s ON s.game_id=g.id AND s.team_id=g.selected_team_id
  LEFT JOIN public.game_active_runtime_contracts r ON r.game_id=g.id AND r.player_id=s.player_id
  LEFT JOIN public.game_contract_identities i ON i.game_id=g.id AND i.player_id=s.player_id
  LEFT JOIN public.game_contract_agreements a ON a.game_id=g.id AND a.player_id=s.player_id
  LEFT JOIN public.contracts c ON c.game_id=g.id AND c.player_id=s.player_id
  LEFT JOIN LATERAL (SELECT min(cs.option_kind) option_kind,min(cs.salary_amount) salary_amount,count(*) matches
    FROM public.game_contract_seasons cs WHERE cs.agreement_id=a.id AND cs.start_year=p_season_year+1
      AND (cs.salary_amount IS NOT NULL OR cs.option_kind IN ('player','team'))) n ON true
  WHERE g.id=p_game_id
), terms AS (
 SELECT *,coalesce(runtime,CASE WHEN identity IS NULL AND agreement IS NULL THEN legacy END) term
 FROM source
), classified AS (
 SELECT *,CASE
 WHEN runtime IS NULL AND (identity IS NOT NULL OR agreement IS NOT NULL) THEN CASE
   WHEN identity IS NULL OR agreement IS NULL OR (identity->>'estimated')::BOOLEAN
     OR identity->>'resolution_status' NOT IN ('observed-standard','official-two-way')
     OR identity->>'provenance_quality'='estimated' OR agreement->>'provenance_quality'='estimated'
     OR (agreement->>'estimated')::BOOLEAN OR matches>1 THEN NULL
   WHEN left(agreement->>'end_season_label',4)::INTEGER<p_season_year
     OR (left(agreement->>'end_season_label',4)::INTEGER=p_season_year AND matches>0) THEN NULL
   WHEN matches=0 AND left(agreement->>'end_season_label',4)::INTEGER=p_season_year THEN 'expiring'
   WHEN option_kind='team' THEN 'team_option'
   WHEN option_kind='player' THEN 'player_option' END
 ELSE CASE
   WHEN term IS NULL OR (term->>'start_year')::INTEGER>p_season_year
     OR (runtime IS NULL AND legacy->>'team_id' IS DISTINCT FROM team_id::TEXT)
     OR (term->>'end_year')::INTEGER<p_season_year
     OR ((term->>'is_team_option')::BOOLEAN AND (term->>'is_player_option')::BOOLEAN) THEN NULL
   WHEN (term->>'end_year')::INTEGER=p_season_year THEN 'expiring'
   WHEN (term->>'end_year')::INTEGER=p_season_year+1 THEN CASE
     WHEN (term->>'is_team_option')::BOOLEAN THEN 'team_option'
     WHEN (term->>'is_player_option')::BOOLEAN THEN 'player_option' END END END kind
 FROM terms
)
SELECT player_id,team_id,kind,
 CASE WHEN kind='expiring' THEN NULL WHEN runtime IS NOT NULL THEN (runtime->>'annual_salary')::BIGINT
 WHEN identity IS NOT NULL OR agreement IS NOT NULL THEN salary_amount
 ELSE (legacy->>('salary_y'||(p_season_year+2-(legacy->>'start_year')::INTEGER)))::BIGINT END,
 jsonb_build_object('runtime',runtime,'identity',identity,'agreement',agreement,'legacy',legacy,'seasons',seasons)
FROM classified WHERE kind IS NOT NULL;
$$;
REVOKE ALL ON FUNCTION public.offseason_contract_evidence(UUID,INTEGER) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.prepare_offseason_contracts(p_game_id UUID,p_season_year INTEGER)
RETURNS SETOF public.game_offseason_contracts
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE g public.games%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id=p_game_id AND user_id=auth.uid()
    AND status='active' AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Game not found or access denied'; END IF;
  IF p_season_year IS NULL OR g.season_year IS DISTINCT FROM p_season_year THEN RAISE EXCEPTION 'Season year does not match the current season'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.game_offseasons WHERE game_id=g.id AND season_year=p_season_year) THEN RAISE EXCEPTION 'Offseason entry required'; END IF;
  IF EXISTS (SELECT 1 FROM public.game_offseason_contracts l
    LEFT JOIN public.offseason_contract_evidence(g.id,p_season_year) e USING(player_id)
    WHERE l.game_id=g.id AND l.season_year=p_season_year
      AND (e.player_id IS NULL OR l.team_id IS DISTINCT FROM e.team_id OR l.evidence IS DISTINCT FROM e.evidence)) THEN
    RAISE EXCEPTION 'Offseason contract evidence changed';
  END IF;
  INSERT INTO public.game_offseason_contracts(game_id,season_year,player_id,team_id,classification,next_salary,evidence)
    SELECT g.id,p_season_year,e.* FROM public.offseason_contract_evidence(g.id,p_season_year) e
    ON CONFLICT (game_id,season_year,player_id) DO NOTHING;
  RETURN QUERY SELECT * FROM public.game_offseason_contracts WHERE game_id=g.id AND season_year=p_season_year ORDER BY player_id;
END $$;

CREATE FUNCTION public.decide_offseason_team_option(p_game_id UUID,p_season_year INTEGER,p_player_id UUID,p_decision TEXT)
RETURNS public.game_offseason_contracts
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE entry public.game_offseason_contracts%ROWTYPE;
BEGIN
  IF p_decision IS NULL OR p_decision NOT IN ('exercise','decline') THEN RAISE EXCEPTION 'Invalid team option decision'; END IF;
  -- Preparation also revalidates the complete immutable snapshot under the game lock.
  PERFORM public.prepare_offseason_contracts(p_game_id,p_season_year);
  SELECT * INTO entry FROM public.game_offseason_contracts WHERE game_id=p_game_id
    AND season_year=p_season_year AND player_id=p_player_id;
  IF NOT FOUND OR entry.classification<>'team_option' OR entry.next_salary IS NULL THEN RAISE EXCEPTION 'Known controlled-team option required'; END IF;
  IF entry.decision IS NOT NULL AND entry.decision<>p_decision THEN RAISE EXCEPTION 'Team option decision is immutable'; END IF;
  IF entry.decision IS NULL THEN
    UPDATE public.game_offseason_contracts SET decision=p_decision,decided_at=now()
      WHERE game_id=p_game_id AND season_year=p_season_year AND player_id=p_player_id RETURNING * INTO entry;
  END IF;
  RETURN entry;
END $$;
REVOKE ALL ON FUNCTION public.prepare_offseason_contracts(UUID,INTEGER) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.decide_offseason_team_option(UUID,INTEGER,UUID,TEXT) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.prepare_offseason_contracts(UUID,INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decide_offseason_team_option(UUID,INTEGER,UUID,TEXT) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 054.

-- Canonical schema mirror for migration 055. Keep byte-identical below.
BEGIN;

CREATE TABLE public.game_offseason_player_options (
  game_id UUID NOT NULL,
  season_year INTEGER NOT NULL,
  player_id UUID NOT NULL,
  team_id UUID NOT NULL REFERENCES public.teams(id) ON DELETE RESTRICT,
  current_salary BIGINT NOT NULL CHECK (current_salary >= 0),
  next_salary BIGINT NOT NULL CHECK (next_salary >= 0),
  decision TEXT NOT NULL CHECK (decision IN ('exercise','decline')),
  reason TEXT NOT NULL CHECK (reason IN ('salary_not_lower','salary_lower')),
  policy_version TEXT NOT NULL DEFAULT 'salary-comparison-v1' CHECK (policy_version='salary-comparison-v1'),
  resolved_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  evidence JSONB NOT NULL,
  PRIMARY KEY (game_id,season_year,player_id),
  FOREIGN KEY (game_id,season_year,player_id) REFERENCES public.game_offseason_contracts ON DELETE CASCADE,
  CHECK ((next_salary >= current_salary AND decision='exercise' AND reason='salary_not_lower')
    OR (next_salary < current_salary AND decision='decline' AND reason='salary_lower'))
);
ALTER TABLE public.game_offseason_player_options ENABLE ROW LEVEL SECURITY;
CREATE POLICY game_offseason_player_options_owner ON public.game_offseason_player_options FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.games g WHERE g.id=game_id
    AND g.user_id=auth.uid() AND g.deleted_at IS NULL));
REVOKE ALL ON public.game_offseason_player_options FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.game_offseason_player_options TO authenticated;

CREATE FUNCTION public.resolve_offseason_player_options(p_game_id UUID,p_season_year INTEGER)
RETURNS SETOF public.game_offseason_player_options
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
  -- Reuse authentication, game lock, entry checks and strict snapshot revalidation.
  -- Explicit resolution may prepare missing 054 rows, but never changes existing rows or team decisions.
  PERFORM public.prepare_offseason_contracts(p_game_id,p_season_year);
  WITH salaries AS (
    SELECT l.*,CASE
      WHEN l.evidence->'runtime'<>'null'::JSONB THEN (l.evidence->'runtime'->>'annual_salary')::BIGINT
      WHEN l.evidence->'identity'<>'null'::JSONB OR l.evidence->'agreement'<>'null'::JSONB THEN
        CASE WHEN c.matches=1 THEN c.salary END
      ELSE (l.evidence->'legacy'->>('salary_y'||(p_season_year+1-(l.evidence->'legacy'->>'start_year')::INTEGER)))::BIGINT
      END current_salary
    FROM public.game_offseason_contracts l
    CROSS JOIN LATERAL (
      SELECT count(*) matches,min((s->>'salary_amount')::BIGINT) salary
      FROM jsonb_array_elements(l.evidence->'seasons') s
      WHERE (s->>'start_year')::INTEGER=p_season_year
    ) c
    WHERE l.game_id=p_game_id AND l.season_year=p_season_year AND l.classification='player_option'
  )
  INSERT INTO public.game_offseason_player_options
    (game_id,season_year,player_id,team_id,current_salary,next_salary,decision,reason,evidence)
    SELECT game_id,season_year,player_id,team_id,current_salary,next_salary,
      CASE WHEN next_salary>=current_salary THEN 'exercise' ELSE 'decline' END,
      CASE WHEN next_salary>=current_salary THEN 'salary_not_lower' ELSE 'salary_lower' END,evidence
    FROM salaries WHERE current_salary>=0 AND next_salary>=0
    ON CONFLICT (game_id,season_year,player_id) DO NOTHING;
  RETURN QUERY SELECT * FROM public.game_offseason_player_options
    WHERE game_id=p_game_id AND season_year=p_season_year ORDER BY player_id;
END $$;
REVOKE ALL ON FUNCTION public.resolve_offseason_player_options(UUID,INTEGER) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.resolve_offseason_player_options(UUID,INTEGER) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 055.

-- Canonical schema mirror for migration 056. Keep byte-identical below.
BEGIN;

CREATE OR REPLACE FUNCTION public.get_free_agency_market(p_game_id UUID) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE g public.games%ROWTYPE; ready BOOLEAN; finance RECORD; result JSONB; candidates JSONB;
BEGIN
  IF auth.uid() IS NULL OR auth.role() IS DISTINCT FROM 'authenticated' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO g FROM public.games WHERE id = p_game_id AND user_id = auth.uid() AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Owned game not found'; END IF;
  ready := g.status = 'active' AND g.season_era_id = 'modern' AND g.season_year = 2026
    AND EXISTS (SELECT 1 FROM public.game_contract_materializations m WHERE m.game_id = p_game_id);
  result := jsonb_build_object('game_id', g.id, 'supported', ready, 'context', NULL, 'candidates', '[]'::jsonb,
    'offers', COALESCE((SELECT jsonb_agg(to_jsonb(o) || jsonb_build_object(
      'player_name', concat_ws(' ', p.first_name, p.last_name), 'team_name', t.name) ORDER BY o.created_at DESC, o.id DESC)
      FROM public.free_agency_pending_offers o LEFT JOIN public.players p ON p.id = o.player_id
      LEFT JOIN public.teams t ON t.id = o.team_id WHERE o.game_id = p_game_id AND o.owner_id = auth.uid()), '[]'::jsonb));
  IF NOT ready THEN RETURN result; END IF;
  SELECT f.* INTO finance FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
    AND p.is_active AND p.years_of_experience BETWEEN 0 AND 99
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE s.game_id = p_game_id ORDER BY s.player_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active player with known years of service required for market context'; END IF;
  result := jsonb_set(result, '{context}', jsonb_build_object('team_id', finance.selected_team_id,
    'season', format('%s-%s', finance.season_year, right((finance.season_year + 1)::TEXT, 2)),
    'simulation_date', finance.simulation_date, 'salary_cap', finance.salary_cap,
    'payroll', finance.payroll, 'cap_room', finance.cap_room, 'roster_count', finance.roster_count));
  IF EXISTS (SELECT 1 FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
    WHERE s.game_id = p_game_id AND public.is_available_free_agent(p_game_id, p.id)
      AND (p.years_of_experience IS NULL OR p.years_of_experience NOT BETWEEN 0 AND 99)) THEN
    RAISE EXCEPTION 'Active player with known years of service required';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('player_id', p.id, 'first_name', p.first_name,
    'last_name', p.last_name, 'position', p.position, 'nba_id', p.nba_id, 'espn_id', p.espn_id,
    'minimum_salary', f.minimum_salary, 'maximum_salary', f.maximum_salary)
    ORDER BY p.id), '[]'::jsonb) INTO candidates
  FROM public.game_player_states s JOIN public.players p ON p.id = s.player_id
  CROSS JOIN LATERAL public.get_free_agency_financial_context(p_game_id, p.id, g.selected_team_id) f
  WHERE s.game_id = p_game_id AND public.is_available_free_agent(p_game_id, p.id)
    AND p.years_of_experience BETWEEN 0 AND 99;
  RETURN jsonb_set(result, '{candidates}', candidates);
END;
$$;
REVOKE ALL ON FUNCTION public.get_free_agency_market(UUID) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_free_agency_market(UUID) TO authenticated;

COMMIT;
-- End canonical schema mirror for migration 056.

-- New work uses the active Supabase migration chain. For the 2026–27 NBA Cup
-- fixture provenance columns, internal loader and advance hook, apply
-- supabase/migrations/20261119160000_nba_cup_2026_calendar.sql after this baseline.
-- For private NBA Today pilot initialization and per-save cutoff evidence, then apply
-- supabase/migrations/20261125140000_nba_today_pilot_initialization.sql.
-- Then apply supabase/migrations/20261125150000_nba_today_cup_championship.sql
-- for the pilot's separate Championship fixture and standings exclusion.
-- supabase/migrations/20261125160000_nba_today_start.sql adds authenticated
-- Today creation, the private empty-by-default admission catalog, and guards
-- against applying synthetic schedules and live financial ledgers to dated saves.
-- Its owner-only is_nba_today_game RPC exposes the marker, not ledger rows.

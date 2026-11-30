import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { setTimeout } from "node:timers/promises";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";
import { prepareTodayGameInitialization } from "@/infrastructure/schedule/todayGameInitialization";

const dockerHost = ["--host", "unix:///var/run/docker.sock"];
function docker(args: string[], input?: string) {
  const result = spawnSync("docker", [...dockerHost, ...args], {
    encoding: "utf8",
    input,
    timeout: 120_000,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(result.stderr || result.stdout);
  return result.stdout.trim();
}

const container = docker([
  "run",
  "--rm",
  "--pull=never",
  "--network",
  "none",
  "--tmpfs",
  "/var/lib/postgresql/data:rw,noexec,nosuid,size=256m",
  "-e",
  "POSTGRES_HOST_AUTH_METHOD=trust",
  "-d",
  "postgres:17-alpine",
]);
const sql = (text: string) =>
  docker(
    ["exec", "-i", container, "psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-U", "postgres"],
    text
  );

try {
  for (let attempt = 0; ; attempt++) {
    const probe = spawnSync("docker", [
      ...dockerHost,
      "exec",
      container,
      "sh",
      "-c",
      "grep -qx postgres /proc/1/comm && pg_isready -U postgres",
    ]);
    if (probe.status === 0) break;
    if (attempt === 49) throw new Error("Isolated PostgreSQL did not become ready");
    await setTimeout(100);
  }

  sql(
    readFileSync(
      "tests/infrastructure/supabase/freeAgencyWriteIntegrityPostgresBootstrap.sql",
      "utf8"
    )
  );
  const schema = readFileSync("scripts/schema.sql", "utf8");
  const migration = readFileSync(
    "supabase/migrations/20261119160000_nba_cup_2026_calendar.sql",
    "utf8"
  );
  const [before, after] = readFileSync(
    "tests/infrastructure/supabase/nbaCupRegulation.postgres.sql",
    "utf8"
  ).split("-- AFTER_NBA_CUP_MIGRATION\n");
  sql(`${schema}\n${before}\n${migration}\n${after}`);
  for (const name of [
    "20261125140000_nba_today_pilot_initialization.sql",
    "20261125150000_nba_today_cup_championship.sql",
    "20261125160000_nba_today_start.sql",
  ]) {
    sql(readFileSync(`supabase/migrations/${name}`, "utf8"));
  }
  const { games } = parseNbaScheduleCapture(
    JSON.parse(readFileSync("data/real-scenarios/2026-27/2026-11-17/stats-schedule.json", "utf8")),
    "2026-27"
  );
  const fixtures = games.map(
    ({ sourceGameId, competitionPhase, cupStage, scheduledAt, homeNbaTeamId, awayNbaTeamId }) => ({
      sourceGameId,
      competitionPhase,
      cupStage,
      scheduledAt,
      homeNbaTeamId,
      awayNbaTeamId,
    })
  );
  sql(
    `SET test.nba_inventory = '${JSON.stringify(fixtures).replaceAll("'", "''")}';\n` +
      readFileSync("tests/infrastructure/supabase/nbaCupSchedule.postgres.sql", "utf8")
  );
  console.log(
    "NBA Cup: real base, phase timing, replay, pairings, simulated tips and 82 games verified."
  );

  const literal = (value: string) => `'${value.replaceAll("'", "''")}'`;
  const roster = readFileSync(
    "data/real-scenarios/2026-27/2026-11-01/roster-candidate.json",
    "utf8"
  );
  const catalog = JSON.parse(
    sql(`
      SET test.today_roster = ${literal(roster)};
      INSERT INTO public.teams(nba_id,name,city,abbreviation,conference)
      SELECT t.nba_id,r.key,'Local fixture',r.key,t.conference
      FROM jsonb_each(current_setting('test.today_roster')::jsonb->'teamEvidence') r
      JOIN public.nba_cup_2026_teams t ON t.nba_id=(r.value->>'nbaTeamId')::integer;
      INSERT INTO public.players(nba_id,first_name,last_name,full_name)
      SELECT key::integer,'Local','Fixture',value->>'name'
      FROM jsonb_each(current_setting('test.today_roster')::jsonb->'playersByNbaPersonId');
      SELECT jsonb_build_object(
        'teams',(SELECT jsonb_agg(jsonb_build_object('id',id,'nba_id',nba_id,'abbreviation',abbreviation)) FROM public.teams),
        'players',(SELECT jsonb_agg(jsonb_build_object('id',id,'nba_id',nba_id)) FROM public.players)
      );`)
  );
  const snapshot = JSON.stringify(prepareTodayGameInitialization(readFileSync, catalog));
  sql(
    `SET test.today_snapshot = ${literal(snapshot)};\n` +
      readFileSync("tests/infrastructure/supabase/nbaTodayInitialization.postgres.sql", "utf8")
  );
  const championship = games.find((game) => game.cupStage === "championship");
  if (!championship?.scheduledAt) throw new Error("Missing pinned NBA Cup Championship tip");
  const tiebreakers = readFileSync(
    "data/real-scenarios/2026-27/2026-11-01/cup-tiebreakers.json",
    "utf8"
  );
  sql(
    `SET test.today_snapshot = ${literal(snapshot)};\n` +
      `SET test.cup_final_tip = ${literal(championship.scheduledAt)};\n` +
      `SET test.cup_tiebreakers = ${literal(tiebreakers)};\n` +
      readFileSync("tests/infrastructure/supabase/nbaTodayCupAdvance.postgres.sql", "utf8")
  );
  sql(
    `SET test.today_snapshot = ${literal(snapshot)};\n` +
      readFileSync("tests/infrastructure/supabase/nbaTodayStart.postgres.sql", "utf8")
  );
  console.log(
    "NBA Today: authenticated creation, exact cutoff, opening, advance and rollback verified."
  );

  const teamId = sql("SELECT id FROM public.teams WHERE abbreviation='BOS';");
  sql(`
    INSERT INTO auth.users(id) VALUES ('00000000-0000-4000-8000-000000000001');
    INSERT INTO nba_today_internal.admitted_starts(cutoff_at,payload)
    VALUES ('2026-11-01T04:00:00Z',${literal(snapshot)});
    CREATE OR REPLACE FUNCTION nba_today_internal.current_cutoff()
    RETURNS TIMESTAMPTZ LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $$
      SELECT '2026-11-01T04:00:00Z'::TIMESTAMPTZ
    $$;
  `);
  const ui = spawnSync(
    process.execPath,
    [
      "run",
      "--no-env-file",
      "test",
      "--",
      "tests/components/createGameStart.test.tsx",
      "-t",
      "plays the isolated Today pilot",
    ],
    {
      env: {
        NODE_ENV: "test",
        PATH: process.env.PATH,
        HOME: process.env.HOME,
        NBA_TODAY_TEST_CONTAINER: container,
        NBA_TODAY_TEST_TEAM: teamId,
      },
      stdio: "inherit",
      timeout: 120_000,
    }
  );
  if (ui.error) throw ui.error;
  if (ui.status !== 0) throw new Error("Isolated NBA Today UI check failed");
} finally {
  docker(["rm", "-f", container]);
}

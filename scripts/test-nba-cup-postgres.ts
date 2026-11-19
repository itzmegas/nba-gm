import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { setTimeout } from "node:timers/promises";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

function docker(args: string[], input?: string) {
  const result = spawnSync("docker", args, { encoding: "utf8", input, timeout: 120_000 });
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
} finally {
  docker(["rm", "-f", container]);
}

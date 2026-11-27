import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { prepareTodayGameInitialization } from "@/infrastructure/schedule/todayGameInitialization";

const args = process.argv.slice(2);
const [cutoffAt, catalogPath] = args;
const usage =
  "Usage: bun run --no-env-file scripts/build-nba-today-snapshot.ts <cutoff-utc> <catalog.json>\n" +
  "Writes exact snapshot bytes to stdout and a digest report to stderr. November pilot only; no database access.";

if (args.length === 1 && cutoffAt === "--help") {
  console.log(usage);
} else if (args.length !== 2 || !cutoffAt || !catalogPath) {
  console.error(usage);
  process.exitCode = 1;
} else if (cutoffAt !== "2026-11-01T04:00:00Z") {
  console.error(`No supported snapshot for cutoff ${cutoffAt}.`);
  process.exitCode = 1;
} else {
  try {
    const catalog: unknown = JSON.parse(readFileSync(catalogPath, "utf8"));
    const snapshot = prepareTodayGameInitialization(readFileSync, catalog);
    const payload = JSON.stringify(snapshot);
    const sha256 = createHash("sha256").update(payload).digest("hex");
    process.stdout.write(payload);
    console.error(JSON.stringify({ cutoffAt: snapshot.cutoffAt, sha256 }));
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error));
    process.exitCode = 1;
  }
}

import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import {
  buildDecemberTodaySnapshot,
  DECEMBER_TODAY_CUTOFF,
  decemberEvidenceSections,
} from "@/infrastructure/schedule/decemberTodaySnapshot";
import { prepareTodayGameInitialization } from "@/infrastructure/schedule/todayGameInitialization";

const args = process.argv.slice(2);
const [cutoffAt, catalogPath, evidencePath] = args;
const novemberUsage =
  "Usage: bun run --no-env-file scripts/build-nba-today-snapshot.ts <cutoff-utc> <catalog.json>\n" +
  "Writes exact snapshot bytes to stdout and a digest report to stderr. November pilot only; no database access.";
const usage =
  "Usage: bun run --no-env-file scripts/build-nba-today-snapshot.ts <cutoff-utc> <catalog.json> [december-evidence.json]\n" +
  "Writes exact snapshot bytes to stdout and a digest or blocker report to stderr. No database access.";

function sha256(bytes: string | Uint8Array) {
  return createHash("sha256").update(bytes).digest("hex");
}

function buildDecember(catalogPath: string, evidencePath: string) {
  const cutoffAt = DECEMBER_TODAY_CUTOFF;
  let evidenceSha256: string | undefined;
  try {
    let evidence: Uint8Array;
    try {
      evidence = readFileSync(evidencePath);
    } catch (error) {
      if (!(error instanceof Error && "code" in error && error.code === "ENOENT")) throw error;
      console.error(JSON.stringify({ cutoffAt, sha256: null, missing: decemberEvidenceSections }));
      return 1;
    }
    evidenceSha256 = sha256(evidence);
    const { snapshot, ...report } = buildDecemberTodaySnapshot(
      evidence,
      () => JSON.parse(readFileSync(catalogPath, "utf8")),
      readFileSync,
      (file) => readFileSync(join(dirname(evidencePath), file))
    );
    if (!snapshot) {
      console.error(JSON.stringify({ cutoffAt, sha256: null, evidenceSha256, ...report }));
      return 1;
    }
    const payload = JSON.stringify(snapshot);
    const payloadSha256 = sha256(payload);
    process.stdout.write(payload);
    console.error(JSON.stringify({ cutoffAt, sha256: payloadSha256, evidenceSha256, missing: [] }));
    return 0;
  } catch (error) {
    console.error(
      JSON.stringify({
        cutoffAt,
        sha256: null,
        evidenceSha256,
        missing: [],
        errors: [error instanceof Error ? error.message : String(error)],
      })
    );
    return 1;
  }
}

if (args.length === 1 && cutoffAt === "--help") {
  console.log(usage);
} else if (
  !cutoffAt ||
  !catalogPath ||
  (args.length !== 2 && !(cutoffAt === DECEMBER_TODAY_CUTOFF && args.length === 3 && evidencePath))
) {
  console.error(cutoffAt === DECEMBER_TODAY_CUTOFF ? usage : novemberUsage);
  process.exitCode = 1;
} else if (cutoffAt === DECEMBER_TODAY_CUTOFF) {
  process.exitCode = buildDecember(
    catalogPath,
    evidencePath ?? "data/real-scenarios/2026-27/2026-12-01/evidence.json"
  );
} else if (cutoffAt !== "2026-11-01T04:00:00Z") {
  console.error(`No supported snapshot for cutoff ${cutoffAt}.`);
  process.exitCode = 1;
} else {
  try {
    const catalog: unknown = JSON.parse(readFileSync(catalogPath, "utf8"));
    const snapshot = prepareTodayGameInitialization(readFileSync, catalog);
    const payload = JSON.stringify(snapshot);
    process.stdout.write(payload);
    console.error(JSON.stringify({ cutoffAt: snapshot.cutoffAt, sha256: sha256(payload) }));
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error));
    process.exitCode = 1;
  }
}

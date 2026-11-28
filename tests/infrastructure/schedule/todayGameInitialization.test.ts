import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import { prepareTodayGameInitialization } from "@/infrastructure/schedule/todayGameInitialization";

const pilot = "data/real-scenarios/2026-27/2026-11-01";
const read = (path: string) => readFileSync(path);
const roster = JSON.parse(read(`${pilot}/roster-candidate.json`).toString());
const evidence = JSON.parse(read(`${pilot}/result-evidence.json`).toString());
const localId = (nbaId: number) => `10000000-0000-4000-8000-${String(nbaId).padStart(12, "0")}`;
const catalog = {
  teams: Object.entries<{ nbaTeamId: number }>(roster.teamEvidence).map(
    ([abbreviation, { nbaTeamId }]) => ({ id: localId(nbaTeamId), nba_id: nbaTeamId, abbreviation })
  ),
  players: Object.keys(roster.playersByNbaPersonId).map((id) => ({
    id: localId(Number(id)),
    nba_id: Number(id),
  })),
};

it("admits only the pinned pilot with coherent rosters, working contract facts and real results", () => {
  const snapshot = prepareTodayGameInitialization(read, catalog);
  expect(snapshot).toMatchObject({
    version: "nba-today-2026-11-01",
    cutoffAt: "2026-11-01T04:00:00Z",
    finance: { status: "working-baseline" },
  });
  expect(snapshot.inventory).toHaveLength(1200);
  const completed = snapshot.inventory.filter((game) => game.status === "completed");
  expect(completed).toHaveLength(88);
  for (const result of evidence.games) {
    expect(completed.find((game) => game.sourceGameId === result.sourceGameId)).toMatchObject({
      homeScore: result.homeScore,
      awayScore: result.awayScore,
    });
  }
  for (const fixture of snapshot.inventory.filter((game) => game.status === "scheduled")) {
    expect(fixture).not.toHaveProperty("homeScore");
    expect(fixture).not.toHaveProperty("awayScore");
    expect(fixture).not.toHaveProperty("completedAt");
    expect(fixture).not.toHaveProperty("finalObservedAt");
  }
  expect(snapshot.standings).toEqual(
    evidence.latestBoxScoreRecords.map(
      ({ nbaTeamId, wins, losses }: { nbaTeamId: number; wins: number; losses: number }) => ({
        nbaTeamId,
        wins,
        losses,
      })
    )
  );
  expect(snapshot.activeContracts).toHaveLength(523);
  for (const contract of snapshot.activeContracts) {
    expect(contract).toMatchObject({
      team: roster.playersByNbaPersonId[contract.nbaPersonId].team,
      rosterClass: roster.playersByNbaPersonId[contract.nbaPersonId].rosterClass,
    });
  }
  expect(
    snapshot.activeContracts.find((contract) => contract.rosterClass === "two-way")
  ).toMatchObject({
    baseSalary: { status: "unknown", amountUsd: null },
    capCharge: { status: "supported", amountUsd: 0 },
  });
  expect(
    snapshot.activeContracts.find((contract) => contract.rosterClass === "hardship")
  ).toMatchObject({
    baseSalary: { status: "supported", amountUsd: 150898 },
    capCharge: { status: "supported", amountUsd: 140771 },
  });
  expect(snapshot.finance.retainedObligations).toHaveLength(12);
  expect(
    snapshot.finance.teams.every((team) => !team.completeLedger && team.availableRoomUsd === null)
  ).toBe(true);
});

it("rejects changed package bytes and unresolved identities before a write is possible", () => {
  const changedManifest = (path: string) =>
    path.endsWith("manifest.json") ? Buffer.concat([read(path), Buffer.from("\n")]) : read(path);
  expect(() => prepareTodayGameInitialization(changedManifest, catalog)).toThrow(/manifest digest/);
  const changedResults = (path: string) =>
    path.endsWith("result-evidence.json") ? Buffer.from("{}") : read(path);
  expect(() => prepareTodayGameInitialization(changedResults, catalog)).toThrow(
    /digest mismatch: results/
  );
  expect(() =>
    prepareTodayGameInitialization(read, { ...catalog, players: catalog.players.slice(1) })
  ).toThrow(/identity bindings/);
});

function runSnapshotBuilder(cutoff: string, evidenceBytes?: string | null) {
  const directory = mkdtempSync(join(tmpdir(), "nba-today-build-"));
  const catalogPath = join(directory, "catalog.json");
  const evidencePath = join(directory, "evidence.json");
  try {
    writeFileSync(catalogPath, JSON.stringify(catalog), { mode: 0o600 });
    if (typeof evidenceBytes === "string") writeFileSync(evidencePath, evidenceBytes);
    return spawnSync(
      "bun",
      [
        "--no-env-file",
        "run",
        "scripts/build-nba-today-snapshot.ts",
        cutoff,
        catalogPath,
        ...(evidenceBytes !== undefined ? [evidencePath] : []),
      ],
      { encoding: "utf8", timeout: 15_000 }
    );
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}

it("emits the exact November admission bytes and reports their digest separately", () => {
  const result = runSnapshotBuilder("2026-11-01T04:00:00Z");
  const pinned = "35eddf8cd96d1c8ef9de0e6540c7af88521caa66950d5ebadd5bf7bd6fe3b23f";

  expect(result.error).toBeUndefined();
  expect(result.status).toBe(0);
  expect(createHash("sha256").update(result.stdout).digest("hex")).toBe(pinned);
  expect(JSON.parse(result.stderr)).toEqual({
    cutoffAt: "2026-11-01T04:00:00Z",
    sha256: pinned,
  });
}, 20_000);

it("refuses to emit November bytes when the requested cutoff is December", () => {
  const result = runSnapshotBuilder("2026-12-01T05:00:00Z", null);

  expect(result.error).toBeUndefined();
  expect(result.status).toBe(1);
  expect(result.stdout).toBe("");
  expect(JSON.parse(result.stderr)).toMatchObject({
    cutoffAt: "2026-12-01T05:00:00Z",
    sha256: null,
    missing: ["roster", "movements", "finance", "schedule", "results", "standings", "cup"],
  });
});

it("does not accept November evidence as a December input", () => {
  const result = runSnapshotBuilder(
    "2026-12-01T05:00:00Z",
    read(`${pilot}/manifest.json`).toString()
  );

  expect(result.error).toBeUndefined();
  expect(result.status).toBe(1);
  expect(result.stdout).toBe("");
  expect(JSON.parse(result.stderr)).toMatchObject({
    cutoffAt: "2026-12-01T05:00:00Z",
    sha256: null,
    errors: expect.arrayContaining([expect.stringMatching(/cutoff/i)]),
  });
});

it("preserves the November error for an extra evidence argument", () => {
  const result = runSnapshotBuilder("2026-11-01T04:00:00Z", "{");

  expect(result.error).toBeUndefined();
  expect(result.status).toBe(1);
  expect(result.stdout).toBe("");
  expect(result.stderr).toBe(
    "Usage: bun run --no-env-file scripts/build-nba-today-snapshot.ts <cutoff-utc> <catalog.json>\n" +
      "Writes exact snapshot bytes to stdout and a digest report to stderr. November pilot only; no database access.\n"
  );
});

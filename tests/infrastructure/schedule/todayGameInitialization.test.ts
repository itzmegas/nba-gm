import { readFileSync } from "node:fs";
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

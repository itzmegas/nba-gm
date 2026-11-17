import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import { prepareRealSchedule } from "@/application/games/prepareRealSchedule";

const ids = [1, 2, 3].map((n) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`);
const cutoff = new Date("2026-11-17T05:00:00Z");
const finalError = "Invalid final result or completion evidence in real schedule";
const hash = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");
function fixture(patch: Record<string, unknown> = {}) {
  return {
    version: "evidence-test-v1",
    seasonYear: 2026,
    cutoffAt: cutoff.toISOString(),
    observedAt: "2026-11-17T12:00:00Z",
    sourceUrl: "https://example.com/snapshot",
    teamIds: ids,
    games: [
      {
        sourceGameId: "0022600211",
        competitionPhase: "regular_season",
        scheduledAt: "2026-11-17T01:00:00Z",
        homeTeamId: ids[0],
        awayTeamId: ids[1],
        completedAt: null as string | null,
        homeScore: 108,
        awayScore: 112,
        ...patch,
      },
    ],
  };
}
function project(input: ReturnType<typeof fixture>) {
  const before = hash(input);
  try {
    return prepareRealSchedule(input, 2026, cutoff);
  } finally {
    expect(hash(input)).toBe(before);
  }
}
function expectedGame(status: string, extra: Record<string, unknown> = {}) {
  return {
    sourceGameId: "0022600211",
    scheduledAt: "2026-11-17T01:00:00Z",
    homeTeamId: ids[0],
    awayTeamId: ids[1],
    status,
    ...extra,
  };
}
function expectedStandings(included: boolean) {
  return ids.map((teamId, n) => ({
    teamId,
    wins: included && n === 1 ? 1 : 0,
    losses: included && n === 0 ? 1 : 0,
  }));
}

describe("final-evidence regression probes", () => {
  it.each([
    "2026-11-17T04:59:59.999Z",
    "2026-11-16T23:59:59.999-05:00",
  ])("retains a strictly earlier observed upper bound without inventing completion: %s", (time) => {
    const result = project(fixture({ finalObservedAt: time }));
    expect(result.games).toEqual([
      expectedGame("completed", {
        finalObservedAt: time,
        homeScore: 108,
        awayScore: 112,
      }),
    ]);
    expect(result.standings).toEqual(expectedStandings(true));
  });
  it.each([
    "2026-11-17T05:00:00Z",
    "2026-11-17T00:00:00-05:00",
    "2026-11-17T05:00:00.001Z",
    "2026-11-17T12:00:00Z",
  ])("excludes equality and later bounds from both games and standings: %s", (time) => {
    const result = project(fixture({ finalObservedAt: time }));
    expect(result.games).toEqual([expectedGame("scheduled")]);
    expect(result.standings).toEqual(expectedStandings(false));
  });
  it("keeps an exact completion authoritative when final observation is later", () => {
    const result = project(
      fixture({ completedAt: "2026-11-17T04:59:59Z", finalObservedAt: "2026-11-17T10:00:00Z" })
    );
    expect(result.games).toEqual([
      expectedGame("completed", {
        completedAt: "2026-11-17T04:59:59Z",
        finalObservedAt: "2026-11-17T10:00:00Z",
        homeScore: 108,
        awayScore: 112,
      }),
    ]);
    expect(result.standings).toEqual(expectedStandings(true));
  });
  it.each([
    { finalObservedAt: "2026-11-17T00:59:59Z" },
    { finalObservedAt: "2026-11-17T12:00:00.001Z" },
    { completedAt: "2026-11-17T03:00:00Z", finalObservedAt: "2026-11-17T02:59:59Z" },
    { completedAt: "2026-11-17T06:00:00Z", finalObservedAt: "2026-11-17T04:00:00Z" },
    { finalObservedAt: "2026-11-17T04:00:00Z", homeScore: null },
    { finalObservedAt: "2026-11-17T04:00:00Z", awayScore: null },
    { finalObservedAt: "2026-11-17T04:00:00Z", homeScore: null, awayScore: null },
    { finalObservedAt: "2026-11-17T04:00:00Z", homeScore: 112 },
  ])("rejects inconsistent evidence with the exact error %#", (patch) => {
    expect(() => project(fixture(patch))).toThrowError(new Error(finalError));
  });
  it("rejects scores without either evidence source", () => {
    expect(() => project(fixture())).toThrowError(
      new Error("Final scores require actual completion-time evidence")
    );
  });
  it.each([
    null,
    "",
    "not-an-instant",
    "2026-02-30T04:00:00Z",
  ])("rejects malformed explicit observation %s", (finalObservedAt) => {
    expect(() => project(fixture({ finalObservedAt }))).toThrowError();
  });
  it.each([
    "preseason",
    "playoffs",
    "cup_final",
  ])("rejects unsupported phase %s", (competitionPhase) => {
    expect(() =>
      project(fixture({ competitionPhase, finalObservedAt: "2026-11-17T04:00:00Z" }))
    ).toThrowError();
  });
  it("combines legacy exact and observed finals without double-counting", () => {
    const input = fixture({ finalObservedAt: "2026-11-17T04:00:00Z" });
    input.games.push({
      ...input.games[0],
      sourceGameId: "0022600212",
      completedAt: "2026-11-17T03:00:00Z",
      homeScore: 120,
      awayScore: 110,
    });
    const result = project(input);
    expect(result.standings).toEqual(
      ids.map((teamId, n) => ({ teamId, wins: n < 2 ? 1 : 0, losses: n < 2 ? 1 : 0 }))
    );
    expect(result.games.map((game) => game.status)).toEqual(["completed", "completed"]);
    input.games[1].sourceGameId = input.games[0].sourceGameId;
    expect(() => project(input)).toThrowError(
      new Error("Duplicate game or invalid teams in real schedule")
    );
  });
});

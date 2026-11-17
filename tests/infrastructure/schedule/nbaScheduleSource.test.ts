import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

interface RecordedTeam {
  score: number;
}
interface RecordedGame {
  gameId: string;
  gameLabel: string;
  homeTeam: RecordedTeam;
  awayTeam: RecordedTeam;
}
interface RecordedDay {
  games: RecordedGame[];
}
interface RecordedSchedule {
  seasonYear: string;
  gameDates: RecordedDay[];
}
interface RecordedPayload {
  leagueSchedule: RecordedSchedule;
}
interface RecordedCapture {
  observedAt: string;
  payload: RecordedPayload;
}

const capture: RecordedCapture = JSON.parse(
  readFileSync("data/real-scenarios/2026-27/2026-11-17/stats-schedule.json", "utf8")
);

describe("captured NBA schedule source", () => {
  it("partitions the actual provider inventory without counting the Cup final as regular season", () => {
    const before = JSON.stringify(capture);
    const result = parseNbaScheduleCapture(capture, "2026-27");
    expect(result.games).toHaveLength(1274);
    expect(result.games.filter((game) => game.competitionPhase === "preseason")).toHaveLength(67);
    const regular = result.games.filter((game) => game.competitionPhase === "regular_season");
    expect(regular).toHaveLength(1206);
    expect(regular.filter((game) => game.cupStage === "group")).toHaveLength(60);
    expect(regular.filter((game) => game.unassigned)).toHaveLength(6);
    expect(regular.filter((game) => game.finalObservedAt !== undefined)).toHaveLength(205);
    expect(result.games.filter((game) => game.competitionPhase === "cup_final")).toHaveLength(1);
    expect(result.games.filter((game) => game.competitionPhase === "playoffs")).toHaveLength(0);
    const final = regular.find((game) => game.sourceGameId === "0022600001");
    expect(final).toMatchObject({
      scheduledAt: "2026-10-20T19:00:00Z",
      finalObservedAt: capture.observedAt,
      homeScore: 121,
      awayScore: 113,
    });
    expect(final).not.toHaveProperty("completedAt");
    expect(regular.find((game) => game.unassigned)?.scheduledAt).toBeNull();
    expect(JSON.stringify(capture)).toBe(before);
  });

  it("recognizes the documented playoff namespace separately", () => {
    const input = structuredClone(capture);
    const first = input.payload.leagueSchedule.gameDates[0].games[0];
    Object.assign(first, { gameId: "0042600001", gameLabel: "Playoffs" });
    expect(parseNbaScheduleCapture(input, "2026-27").games[0].competitionPhase).toBe("playoffs");
  });

  it.each([
    "season",
    "duplicate",
    "unknown phase",
    "conflicting Cup",
    "conflicting preseason",
    "invalid final",
  ])("rejects %s without changing the capture", (invalid) => {
    const input = structuredClone(capture);
    const first = input.payload.leagueSchedule.gameDates[0].games[0];
    if (invalid === "season") input.payload.leagueSchedule.seasonYear = "2025-26";
    if (invalid === "duplicate") input.payload.leagueSchedule.gameDates[0].games.push(first);
    if (invalid === "unknown phase") first.gameId = "0092600001";
    if (invalid === "conflicting Cup") first.gameLabel = "Emirates NBA Cup";
    if (invalid === "conflicting preseason") first.gameId = "0042600001";
    if (invalid === "invalid final") first.homeTeam.score = first.awayTeam.score;
    const before = JSON.stringify(input);
    expect(() => parseNbaScheduleCapture(input, "2026-27")).toThrow();
    expect(JSON.stringify(input)).toBe(before);
  });
});

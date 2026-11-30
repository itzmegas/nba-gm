import { readFileSync } from "node:fs";
import { expect, it } from "vitest";
import { prepareRealSchedule } from "@/application/games/prepareRealSchedule";
import { SCHEDULED_GAME_STATUS } from "@/domain/entities/ScheduledGame";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

const root = new URL("../../../data/real-scenarios/2026-27/", import.meta.url);
const cutoff = new Date("2026-11-01T04:00:00Z");

interface ResultEvidence {
  sourceGameId: string;
  completedAt: string | null;
  finalObservedAt?: string;
  awayScore: number;
  homeScore: number;
}

interface BoxScoreRecord {
  nbaTeamId: number;
  sourceGameId: string;
  wins: number;
  losses: number;
}

it("projects the verified November 1 results and all 30 standings without leaking later scores", () => {
  const capture = JSON.parse(readFileSync(new URL("2026-11-17/stats-schedule.json", root), "utf8"));
  const {
    games: evidence,
    latestBoxScoreRecords,
  }: { games: ResultEvidence[]; latestBoxScoreRecords: BoxScoreRecord[] } = JSON.parse(
    readFileSync(new URL("2026-11-01/result-evidence.json", root), "utf8")
  );
  const catalog = parseNbaScheduleCapture(capture, "2026-27");
  const fixtures = catalog.games.flatMap((game) =>
    game.competitionPhase === "regular_season" && !game.unassigned && game.scheduledAt !== null
      ? [{ ...game, scheduledAt: game.scheduledAt }]
      : []
  );
  const candidates = fixtures.filter((game) => Date.parse(game.scheduledAt) < cutoff.getTime());
  const byId = new Map(evidence.map((row) => [row.sourceGameId, row]));
  expect(evidence).toHaveLength(88);
  expect([...byId.keys()].sort()).toEqual(candidates.map((game) => game.sourceGameId).sort());
  expect(candidates.filter((game) => game.cupStage === "group")).toHaveLength(10);
  expect(catalog.games.filter((game) => game.competitionPhase === "preseason")).toHaveLength(67);
  expect(catalog.games.filter((game) => game.competitionPhase === "cup_final")).toHaveLength(1);
  expect(
    catalog.games.filter((game) => game.competitionPhase === "regular_season" && game.unassigned)
  ).toHaveLength(6);

  for (const game of candidates) {
    expect(byId.get(game.sourceGameId)).toMatchObject({
      awayScore: game.awayScore,
      homeScore: game.homeScore,
    });
  }
  // These UUIDs bind NBA IDs only for this offline projection, not to persisted teams.
  const offlineId = (nbaId: number) => `00000000-0000-4000-8000-${String(nbaId).padStart(12, "0")}`;
  const teamIds = [
    ...new Set(fixtures.flatMap((game) => [game.homeNbaTeamId, game.awayNbaTeamId])),
  ].sort((a, b) => a - b);
  const projection = prepareRealSchedule(
    {
      version: "nba-today-2026-11-01",
      seasonYear: 2026,
      cutoffAt: cutoff.toISOString(),
      observedAt: catalog.observedAt,
      sourceUrl: catalog.sourceUrl,
      teamIds: teamIds.map(offlineId),
      games: fixtures.map((game) => {
        const result = byId.get(game.sourceGameId);
        return {
          sourceGameId: game.sourceGameId,
          competitionPhase: game.competitionPhase,
          scheduledAt: game.scheduledAt,
          homeTeamId: offlineId(game.homeNbaTeamId),
          awayTeamId: offlineId(game.awayNbaTeamId),
          completedAt: result?.completedAt ?? null,
          ...(result?.finalObservedAt ? { finalObservedAt: result.finalObservedAt } : {}),
          homeScore: result?.homeScore ?? null,
          awayScore: result?.awayScore ?? null,
        };
      }),
    },
    2026,
    cutoff
  );
  const completed = projection.games.filter(
    (game) => game.status === SCHEDULED_GAME_STATUS.COMPLETED
  );
  const scheduled = projection.games.filter(
    (game) => game.status === SCHEDULED_GAME_STATUS.SCHEDULED
  );
  expect(completed.map((game) => game.sourceGameId).sort()).toEqual([...byId.keys()].sort());
  expect(completed.filter((game) => game.completedAt !== undefined)).toHaveLength(87);
  const observedOnly = completed.filter((game) => game.finalObservedAt !== undefined);
  expect(observedOnly).toHaveLength(1);
  expect(observedOnly[0]).toMatchObject({
    sourceGameId: "0022600111",
    finalObservedAt: "2026-10-25T05:37:13Z",
    awayScore: 122,
    homeScore: 131,
  });
  expect(observedOnly[0]).not.toHaveProperty("completedAt");
  expect(scheduled).toHaveLength(1112);
  expect(
    scheduled.every(
      (game) =>
        Date.parse(game.scheduledAt) >= cutoff.getTime() &&
        !(
          "homeScore" in game ||
          "awayScore" in game ||
          "completedAt" in game ||
          "finalObservedAt" in game
        )
    )
  ).toBe(true);
  expect(projection.standings).toHaveLength(30);
  expect(projection.standings.reduce((sum, team) => sum + team.wins, 0)).toBe(88);
  expect(projection.standings.reduce((sum, team) => sum + team.losses, 0)).toBe(88);
  expect(projection.standings).toEqual(
    latestBoxScoreRecords.map(({ nbaTeamId, wins, losses, sourceGameId }) => {
      const latestGame = completed
        .filter((game) => [game.homeTeamId, game.awayTeamId].includes(offlineId(nbaTeamId)))
        .sort((a, b) => Date.parse(b.scheduledAt) - Date.parse(a.scheduledAt))[0];
      expect(latestGame?.sourceGameId).toBe(sourceGameId);
      return { teamId: offlineId(nbaTeamId), wins, losses };
    })
  );
});

it("keeps the Cup tiebreaker input tied to the cutoff and the same 30 teams", () => {
  const { cutoffAt, priorSeason, groupResults } = JSON.parse(
    readFileSync(new URL("2026-11-01/cup-tiebreakers.json", root), "utf8")
  ) as {
    cutoffAt: string;
    priorSeason: {
      season: string;
      teams: { nbaTeamId: number; wins: number; losses: number }[];
    };
    groupResults: { sourceGameId: string; awayRegulation: number; homeRegulation: number }[];
  };
  const evidence = JSON.parse(
    readFileSync(new URL("2026-11-01/result-evidence.json", root), "utf8")
  ) as { games: ResultEvidence[]; latestBoxScoreRecords: BoxScoreRecord[] };
  const capture = JSON.parse(readFileSync(new URL("2026-11-17/stats-schedule.json", root), "utf8"));
  const catalog = parseNbaScheduleCapture(capture, "2026-27");

  expect(Date.parse(cutoffAt)).toBe(cutoff.getTime());
  expect(priorSeason.season).toBe("2025-26");
  expect(priorSeason.teams.map(({ nbaTeamId }) => nbaTeamId).sort()).toEqual(
    evidence.latestBoxScoreRecords.map(({ nbaTeamId }) => nbaTeamId).sort()
  );
  let wins = 0;
  let losses = 0;
  for (const team of priorSeason.teams) {
    expect(Number.isInteger(team.wins) && Number.isInteger(team.losses)).toBe(true);
    expect(Math.min(team.wins, team.losses)).toBeGreaterThanOrEqual(0);
    expect(team.wins + team.losses).toBe(82);
    wins += team.wins;
    losses += team.losses;
  }
  expect([wins, losses]).toEqual([1230, 1230]);

  const groupGameIds = new Set(
    catalog.games
      .filter(({ cupStage }) => cupStage === "group")
      .map(({ sourceGameId }) => sourceGameId)
  );
  const admittedGroupGames = evidence.games.filter(({ sourceGameId }) =>
    groupGameIds.has(sourceGameId)
  );
  expect(admittedGroupGames).toHaveLength(10);
  expect(groupResults).toEqual(
    admittedGroupGames
      .map(({ sourceGameId, awayScore, homeScore }) => ({
        sourceGameId,
        awayRegulation: awayScore,
        homeRegulation: homeScore,
      }))
      .sort((a, b) => a.sourceGameId.localeCompare(b.sourceGameId))
  );
});

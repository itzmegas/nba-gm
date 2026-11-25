import { z } from "zod";
import { type CupScore, qualifyCup } from "@/domain/services/CupQualification";

const cutoff = "2026-11-01T04:00:00Z";
const season = "2026-27";
const groupLabel = z.enum([
  "East Group A",
  "East Group B",
  "East Group C",
  "West Group A",
  "West Group B",
  "West Group C",
]);
const gameId = z.string().regex(/^\d{10}$/);
const teamId = z.number().int().positive();
const points = z.number().int().nonnegative();
const final = { homeScore: points, awayScore: points };
const regulation = { homeRegulation: points, awayRegulation: points };
const scheduledTeam = z.object({ teamId: z.number().int().nonnegative() });

// Only schedule metadata is admitted here; even a real final in the capture is not a result.
const scheduleSchema = z.object({
  schemaVersion: z.literal(1),
  payload: z.object({
    leagueSchedule: z.object({
      seasonYear: z.literal(season),
      gameDates: z.array(
        z.object({
          games: z.array(
            z.object({
              gameId,
              gameLabel: z.string(),
              gameSubLabel: z.string(),
              gameSubtype: z.string(),
              gameDateTimeUTC: z.iso.datetime({ offset: true }),
              homeTeam: scheduledTeam,
              awayTeam: scheduledTeam,
            })
          ),
        })
      ),
    }),
  }),
});
const evidenceSchema = z.object({
  season: z.literal(season),
  cutoffAt: z.literal(cutoff),
  games: z.array(
    z.object({ sourceGameId: gameId, completedAt: z.iso.datetime().nullable(), ...final })
  ),
});
const supplementSchema = z.object({
  cutoffAt: z.literal(cutoff),
  groupResults: z.array(z.object({ sourceGameId: gameId, ...regulation })).length(10),
  priorSeason: z.object({
    season: z.literal("2025-26"),
    teams: z.array(z.object({ nbaTeamId: teamId, wins: points, losses: points })).length(30),
  }),
});
const simulatedSchema = z.array(z.strictObject({ sourceGameId: gameId, ...final, ...regulation }));

function validateScore(game: CupScore & { sourceGameId: string }) {
  const { sourceGameId, homeScore, awayScore, homeRegulation, awayRegulation } = game;
  if (
    homeScore === awayScore ||
    homeScore < homeRegulation ||
    awayScore < awayRegulation ||
    (homeRegulation !== awayRegulation &&
      (homeScore !== homeRegulation || awayScore !== awayRegulation))
  ) {
    throw new Error(`Invalid Cup score for ${sourceGameId}`);
  }
}

/** Offline projection of the pinned pilot. Pass only this save's simulated Cup group finals. */
export function projectTodayCupStandings(
  rawSchedule: unknown,
  rawEvidence: unknown,
  rawSupplement: unknown,
  rawSimulatedResults: unknown
) {
  const { gameDates } = scheduleSchema.parse(rawSchedule).payload.leagueSchedule;
  const fixtures = gameDates.flatMap(({ games }) =>
    games.flatMap((game) => {
      if (game.gameLabel !== "Emirates NBA Cup" || game.gameSubtype !== "in-season") return [];
      return [
        {
          group: groupLabel.parse(game.gameSubLabel),
          sourceGameId: game.gameId,
          scheduledAt: Date.parse(game.gameDateTimeUTC),
          homeNbaTeamId: game.homeTeam.teamId,
          awayNbaTeamId: game.awayTeam.teamId,
        },
      ];
    })
  );
  const fixtureIds = new Set(fixtures.map(({ sourceGameId }) => sourceGameId));
  const { groupResults, priorSeason } = supplementSchema.parse(rawSupplement);
  const priorWins = new Map(priorSeason.teams.map(({ nbaTeamId, wins }) => [nbaTeamId, wins]));
  if (
    fixtureIds.size !== 60 ||
    fixtures.length !== 60 ||
    priorWins.size !== 30 ||
    priorSeason.teams.some(({ wins, losses }) => wins + losses !== 82)
  ) {
    throw new Error("Invalid NBA Cup schedule or 2025–26 records");
  }

  const cutoffTime = Date.parse(cutoff);
  const beforeCutoff = new Map(
    fixtures
      .filter(({ scheduledAt }) => scheduledAt < cutoffTime)
      .map((fixture) => [fixture.sourceGameId, fixture])
  );
  const admitted = evidenceSchema
    .parse(rawEvidence)
    .games.filter(({ sourceGameId }) => fixtureIds.has(sourceGameId));
  const regulationById = new Map(groupResults.map((row) => [row.sourceGameId, row]));
  if (admitted.length !== 10 || beforeCutoff.size !== 10 || regulationById.size !== 10) {
    throw new Error("Expected ten admitted NBA Cup group games at the cutoff");
  }
  const results = new Map<string, CupScore>();
  for (const game of admitted) {
    const fixture = beforeCutoff.get(game.sourceGameId);
    const regulationScore = regulationById.get(game.sourceGameId);
    const completedAt = game.completedAt === null ? null : Date.parse(game.completedAt);
    if (
      !fixture ||
      !regulationScore ||
      completedAt === null ||
      results.has(game.sourceGameId) ||
      completedAt < fixture.scheduledAt ||
      completedAt >= cutoffTime ||
      game.homeScore !== regulationScore.homeRegulation ||
      game.awayScore !== regulationScore.awayRegulation
    ) {
      throw new Error(`Invalid admitted Cup result for ${game.sourceGameId}`);
    }
    const result = { ...game, ...regulationScore };
    validateScore(result);
    results.set(game.sourceGameId, result);
  }
  for (const game of simulatedSchema.parse(rawSimulatedResults)) {
    if (!fixtureIds.has(game.sourceGameId) || beforeCutoff.has(game.sourceGameId)) {
      throw new Error(`${game.sourceGameId} is not a pending Cup group fixture`);
    }
    if (results.has(game.sourceGameId))
      throw new Error(`Duplicate Cup result for ${game.sourceGameId}`);
    validateScore(game);
    results.set(game.sourceGameId, game);
  }

  const seenTeams = new Set<number>();
  const groups = groupLabel.options.map((group) => {
    const games = fixtures.filter((fixture) => fixture.group === group);
    const teams = new Set(
      games.flatMap(({ homeNbaTeamId, awayNbaTeamId }) => [homeNbaTeamId, awayNbaTeamId])
    );
    const pairs = new Set(
      games.map(
        ({ homeNbaTeamId, awayNbaTeamId }) =>
          `${Math.min(homeNbaTeamId, awayNbaTeamId)}:${Math.max(homeNbaTeamId, awayNbaTeamId)}`
      )
    );
    if (
      games.length !== 10 ||
      pairs.size !== 10 ||
      teams.size !== 5 ||
      games.some(({ homeNbaTeamId, awayNbaTeamId }) => homeNbaTeamId === awayNbaTeamId)
    ) {
      throw new Error(`Invalid round-robin schedule for ${group}`);
    }
    for (const team of teams) {
      if (!priorWins.has(team) || seenTeams.has(team)) throw new Error(`Invalid Cup team ${team}`);
      seenTeams.add(team);
    }
    return {
      group,
      games: games.map((game) => ({ ...game, result: results.get(game.sourceGameId) })),
    };
  });

  return qualifyCup(groups, priorWins);
}

export { scheduleSchema as todayCupScheduleSchema, supplementSchema as todayCupSupplementSchema };

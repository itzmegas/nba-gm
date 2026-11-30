import { z } from "zod";

const teamSchema = z.object({
  teamId: z.number().int().nonnegative(),
  score: z.number().int().nonnegative(),
});
const gameSchema = z.object({
  gameId: z.string().regex(/^\d{10}$/),
  gameDateTimeUTC: z.iso.datetime({ offset: true }),
  gameStatus: z.union([z.literal(1), z.literal(2), z.literal(3)]),
  gameStatusText: z.string(),
  gameLabel: z.string(),
  gameSubLabel: z.string(),
  gameSubtype: z.string(),
  homeTeam: teamSchema,
  awayTeam: teamSchema,
});
const captureSchema = z.object({
  schemaVersion: z.literal(1),
  sourceUrl: z.url({ protocol: /^https?$/ }),
  observedAt: z.iso.datetime({ offset: true }),
  payload: z.object({
    leagueSchedule: z.object({
      seasonYear: z.string(),
      leagueId: z.literal("00"),
      gameDates: z.array(z.object({ games: z.array(gameSchema) })).min(1),
    }),
  }),
});

const PHASE = {
  REGULAR: "regular_season",
  PRESEASON: "preseason",
  PLAYOFFS: "playoffs",
  CUP_FINAL: "cup_final",
} as const;
const CUP_STAGE = {
  GROUP: "group",
  QUARTERFINAL: "quarterfinal",
  SEMIFINAL: "semifinal",
  CHAMPIONSHIP: "championship",
} as const;

function classify(game: z.infer<typeof gameSchema>) {
  const prefix = game.gameId.slice(0, 3);
  if (game.gameLabel === "Emirates NBA Cup") {
    const cupStage = /^(East|West) Group [ABC]$/.test(game.gameSubLabel)
      ? CUP_STAGE.GROUP
      : (
          {
            Quarterfinal: CUP_STAGE.QUARTERFINAL,
            Semifinal: CUP_STAGE.SEMIFINAL,
            Championship: CUP_STAGE.CHAMPIONSHIP,
          } as Record<string, (typeof CUP_STAGE)[keyof typeof CUP_STAGE]>
        )[game.gameSubLabel];
    const championship = cupStage === CUP_STAGE.CHAMPIONSHIP;
    if (
      !cupStage ||
      prefix !== (championship ? "006" : "002") ||
      game.gameSubtype !== (cupStage === CUP_STAGE.GROUP ? "in-season" : "in-season-knockout")
    )
      throw new Error(`Unsupported NBA Cup classification: ${game.gameId}`);
    return {
      competitionPhase: championship ? PHASE.CUP_FINAL : PHASE.REGULAR,
      cupStage,
    };
  }
  if (game.gameSubtype.startsWith("in-season"))
    throw new Error(`Missing NBA Cup classification: ${game.gameId}`);
  if (prefix === "001" && game.gameLabel === "Preseason")
    return { competitionPhase: PHASE.PRESEASON, cupStage: null };
  if (prefix === "004" && game.gameLabel !== "Preseason")
    return { competitionPhase: PHASE.PLAYOFFS, cupStage: null };
  // NBA's documented 002 ID namespace, not an inference from week/date or venue labels.
  if (prefix === "002" && game.gameLabel !== "Preseason")
    return { competitionPhase: PHASE.REGULAR, cupStage: null };
  throw new Error(`Unsupported NBA competition phase: ${game.gameId}`);
}

/** Source inventory only: does not select a scenario cutoff or claim 82-game completeness. */
export function parseNbaScheduleCapture(raw: unknown, expectedSeason: string) {
  const capture = captureSchema.parse(raw);
  const schedule = capture.payload.leagueSchedule;
  if (schedule.seasonYear !== expectedSeason) throw new Error("NBA schedule season mismatch");
  const seen = new Set<string>();
  const games = schedule.gameDates.flatMap((day) =>
    day.games.map((game) => {
      if (seen.has(game.gameId)) throw new Error(`Duplicate NBA game: ${game.gameId}`);
      seen.add(game.gameId);
      const classification = classify(game);
      const unassigned = game.homeTeam.teamId === 0 || game.awayTeam.teamId === 0;
      const final = game.gameStatus === 3;
      if (
        (final &&
          (unassigned ||
            game.homeTeam.score === game.awayTeam.score ||
            Date.parse(game.gameDateTimeUTC) > Date.parse(capture.observedAt))) ||
        (!unassigned && game.homeTeam.teamId === game.awayTeam.teamId)
      )
        throw new Error(`Invalid NBA game result or opponents: ${game.gameId}`);
      return {
        sourceGameId: game.gameId,
        ...classification,
        scheduledAt: game.gameStatusText === "TBD" ? null : game.gameDateTimeUTC,
        homeNbaTeamId: game.homeTeam.teamId,
        awayNbaTeamId: game.awayTeam.teamId,
        unassigned,
        ...(final
          ? {
              finalObservedAt: capture.observedAt,
              homeScore: game.homeTeam.score,
              awayScore: game.awayTeam.score,
            }
          : {}),
      };
    })
  );
  return {
    sourceUrl: capture.sourceUrl,
    observedAt: capture.observedAt,
    season: expectedSeason,
    games,
  };
}

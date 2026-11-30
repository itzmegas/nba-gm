import { createHash } from "node:crypto";
import { z } from "zod";
import { prepareRealSchedule } from "@/application/games/prepareRealSchedule";
import { SCHEDULED_GAME_STATUS } from "@/domain/entities/ScheduledGame";
import { prepareTodaySnapshotFinance } from "@/infrastructure/contracts/todaySnapshotFinance";
import { auditTodayIdentityBindings } from "@/infrastructure/playerIdentity/todaySnapshotIdentityBindings";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";
import { validateTodaySnapshotPackage } from "@/infrastructure/schedule/todaySnapshotPackage";

const seasonRoot = "data/real-scenarios/2026-27";
const pilot = `${seasonRoot}/2026-11-01`;
const manifestSha256 = "b046e5d845a4e90fbe3fc2131212241034fbffd4d02c5e58159fb04b9407a93d";
const instant = z.iso.datetime({ offset: true });
const score = z.int().nonnegative();
const resultEvidence = z.object({
  games: z
    .array(
      z.object({
        sourceGameId: z.string().regex(/^00226\d{5}$/),
        completedAt: instant.nullable(),
        finalObservedAt: instant.optional(),
        homeScore: score,
        awayScore: score,
      })
    )
    .length(88),
  latestBoxScoreRecords: z
    .array(z.object({ nbaTeamId: z.int().positive(), wins: score, losses: score }))
    .length(30),
});

function json(bytes: Uint8Array): unknown {
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}

/** Prepare the approved pilot for private, atomic creation; this does not enable Today. */
export function prepareTodayGameInitialization(
  read: (path: string) => Uint8Array,
  catalog: unknown
) {
  const manifestBytes = read(`${pilot}/manifest.json`);
  if (createHash("sha256").update(manifestBytes).digest("hex") !== manifestSha256) {
    throw new Error("NBA Today manifest digest mismatch");
  }
  const inputs = {
    roster: read(`${pilot}/roster-candidate.json`),
    schedule: read(`${seasonRoot}/2026-11-17/stats-schedule.json`),
    results: read(`${pilot}/result-evidence.json`),
    financeEvidence: read("docs/REAL_SNAPSHOT_FINANCES_2026-11-01.md"),
    contractCapture: read(`${seasonRoot}/2026-11-17/contracts-players.json`),
    financeFacts: read(`${pilot}/finance-facts.json`),
  };
  const manifest = validateTodaySnapshotPackage(json(manifestBytes), inputs);
  const roster = json(inputs.roster);
  const audit = auditTodayIdentityBindings(roster, catalog);
  if (audit.status !== "bound") throw new Error("NBA Today identity bindings are incomplete");
  const { teams } = audit.bindings;
  const { activeContracts, ...finance } = prepareTodaySnapshotFinance(
    roster,
    json(inputs.contractCapture),
    json(inputs.financeFacts)
  );
  const schedule = parseNbaScheduleCapture(json(inputs.schedule), manifest.season);
  const evidence = resultEvidence.parse(json(inputs.results));
  const results = new Map(evidence.games.map((result) => [result.sourceGameId, result]));
  const base = schedule.games.flatMap((game) =>
    game.competitionPhase === "regular_season" && !game.unassigned && game.scheduledAt !== null
      ? [
          {
            sourceGameId: game.sourceGameId,
            competitionPhase: game.competitionPhase,
            cupStage: game.cupStage,
            scheduledAt: game.scheduledAt,
            homeNbaTeamId: game.homeNbaTeamId,
            awayNbaTeamId: game.awayNbaTeamId,
          },
        ]
      : []
  );
  const projected = prepareRealSchedule(
    {
      version: manifest.version,
      seasonYear: 2026,
      cutoffAt: manifest.cutoffAt,
      observedAt: schedule.observedAt,
      sourceUrl: schedule.sourceUrl,
      teamIds: evidence.latestBoxScoreRecords.map(({ nbaTeamId }) => teams.get(nbaTeamId)),
      games: base.map(
        ({ sourceGameId, competitionPhase, scheduledAt, homeNbaTeamId, awayNbaTeamId }) => ({
          sourceGameId,
          competitionPhase,
          scheduledAt,
          homeTeamId: teams.get(homeNbaTeamId),
          awayTeamId: teams.get(awayNbaTeamId),
          completedAt: null,
          homeScore: null,
          awayScore: null,
          ...results.get(sourceGameId),
        })
      ),
    },
    2026,
    new Date(manifest.cutoffAt)
  );
  const inventory = base.map((game, index) => {
    const { homeTeamId: _home, awayTeamId: _away, ...result } = projected.games[index];
    return { ...game, ...result };
  });
  const teamByLocalId = new Map([...teams].map(([nbaId, id]) => [id, nbaId]));
  const standings = projected.standings.map(({ teamId, wins, losses }) => ({
    nbaTeamId: teamByLocalId.get(teamId),
    wins,
    losses,
  }));
  if (
    inventory.length !== 1200 ||
    inventory.filter(({ status }) => status === SCHEDULED_GAME_STATUS.COMPLETED).length !== 88 ||
    standings.some(({ nbaTeamId, wins, losses }, index) => {
      const expected = evidence.latestBoxScoreRecords[index];
      return (
        nbaTeamId !== expected.nbaTeamId || wins !== expected.wins || losses !== expected.losses
      );
    })
  ) {
    throw new Error("NBA Today schedule and cutoff standings do not match admitted evidence");
  }
  // The persistence pin is portable: bind UUIDs locally but transmit only official NBA IDs.
  return {
    version: manifest.version,
    cutoffAt: manifest.cutoffAt,
    manifestSha256,
    inventory,
    standings,
    activeContracts,
    finance,
  };
}

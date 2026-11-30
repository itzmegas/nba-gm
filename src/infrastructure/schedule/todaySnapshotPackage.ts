import { createHash } from "node:crypto";
import { z } from "zod";
import { prepareTodaySnapshotFinance } from "@/infrastructure/contracts/todaySnapshotFinance";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

const season = "2026-27";
const cutoffAt = "2026-11-01T04:00:00Z";
const seasonRoot = `data/real-scenarios/${season}`;
const nbaTeamId = z.int().positive();
const instant = z.iso.datetime({ offset: true });
const teamCode = z.string().regex(/^[A-Z]{3}$/);
const teamEvidence = z.object({ nbaTeamId });

function input(path: string) {
  return z.strictObject({
    path: z.literal(path),
    sha256: z.string().regex(/^[a-f0-9]{64}$/),
  });
}

const manifestMetadata = {
  version: z.literal("nba-today-2026-11-01"),
  season: z.literal(season),
  cutoffAt: z.literal(cutoffAt),
  status: z.literal("candidate"),
  nbaTeamIds: z.array(nbaTeamId).length(30),
};
const originalInputs = {
  roster: input(`${seasonRoot}/2026-11-01/roster-candidate.json`),
  schedule: input(`${seasonRoot}/2026-11-17/stats-schedule.json`),
  results: input(`${seasonRoot}/2026-11-01/result-evidence.json`),
  financeEvidence: input("docs/REAL_SNAPSHOT_FINANCES_2026-11-01.md"),
};
const financeInputs = {
  contractCapture: input(`${seasonRoot}/2026-11-17/contracts-players.json`),
  financeFacts: input(`${seasonRoot}/2026-11-01/finance-facts.json`),
};
const manifestSchema = z.discriminatedUnion("schemaVersion", [
  z.strictObject({
    ...manifestMetadata,
    schemaVersion: z.literal(1),
    inputs: z.strictObject(originalInputs),
  }),
  z.strictObject({
    ...manifestMetadata,
    schemaVersion: z.literal(2),
    inputs: z.strictObject({ ...originalInputs, ...financeInputs }),
  }),
]);

const rosterMetadata = z.object({
  cutoffAt: instant,
  teamEvidence: z.record(teamCode, teamEvidence),
  playersByNbaPersonId: z.record(z.string(), z.object({ team: teamCode })),
});
const resultsMetadata = z.object({
  season: z.literal(season),
  cutoffAt: instant,
  latestBoxScoreRecords: z.array(teamEvidence).length(30),
});

type InputKey = keyof typeof originalInputs | keyof typeof financeInputs;

/** Checks a pinned offline candidate, not source authenticity or runtime admission. */
export function validateTodaySnapshotPackage(
  rawManifest: unknown,
  inputs: Partial<Record<InputKey, Uint8Array>>
) {
  const manifest = manifestSchema.parse(rawManifest);
  const expectedTeams = new Set(manifest.nbaTeamIds);
  const cutoff = Date.parse(manifest.cutoffAt);
  const pins: Partial<Record<InputKey, { sha256: string }>> = manifest.inputs;

  function verified(key: InputKey) {
    const bytes = inputs[key];
    if (!bytes) throw new Error(`Missing snapshot input: ${key}`);
    if (createHash("sha256").update(bytes).digest("hex") !== pins[key]?.sha256) {
      throw new Error(`Snapshot input digest mismatch: ${key}`);
    }
    return bytes;
  }

  function json(key: Exclude<InputKey, "financeEvidence">): unknown {
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(verified(key)));
  }

  function checkTeams(key: InputKey, ids: Set<number>) {
    if (
      ids.size !== 30 ||
      expectedTeams.size !== 30 ||
      [...ids].some((id) => !expectedTeams.has(id))
    ) {
      throw new Error(`Snapshot team set mismatch: ${key}`);
    }
  }

  verified("financeEvidence");
  const rawRoster = json("roster");
  const roster = rosterMetadata.parse(rawRoster);
  const results = resultsMetadata.parse(json("results"));
  for (const [key, component] of [
    ["roster", roster],
    ["results", results],
  ] as const) {
    if (Date.parse(component.cutoffAt) !== cutoff)
      throw new Error(`Snapshot cutoff mismatch: ${key}`);
  }

  const rosterTeams = Object.values(roster.teamEvidence).map((row) => row.nbaTeamId);
  if (rosterTeams.length !== 30) throw new Error("Snapshot team set mismatch: roster");
  checkTeams("roster", new Set(rosterTeams));
  const rosterTeamCodes = new Set(
    Object.values(roster.playersByNbaPersonId).map((row) => row.team)
  );
  if (
    rosterTeamCodes.size !== 30 ||
    [...rosterTeamCodes].some((code) => !roster.teamEvidence[code])
  ) {
    throw new Error("Snapshot team set mismatch: roster players");
  }
  checkTeams("results", new Set(results.latestBoxScoreRecords.map((row) => row.nbaTeamId)));

  const schedule = parseNbaScheduleCapture(json("schedule"), manifest.season);
  if (Date.parse(schedule.observedAt) < cutoff)
    throw new Error("Schedule capture predates snapshot cutoff");
  const scheduleTeams = new Set<number>();
  for (const game of schedule.games) {
    if (
      game.competitionPhase === "regular_season" &&
      !game.unassigned &&
      game.scheduledAt !== null
    ) {
      scheduleTeams.add(game.homeNbaTeamId);
      scheduleTeams.add(game.awayNbaTeamId);
    }
  }
  checkTeams("schedule", scheduleTeams);
  if (manifest.schemaVersion === 2) {
    prepareTodaySnapshotFinance(rawRoster, json("contractCapture"), json("financeFacts"));
  }
  return manifest;
}

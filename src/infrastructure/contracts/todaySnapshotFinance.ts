import { z } from "zod";
import { parseBasketballReferenceContractPage } from "@/infrastructure/contracts/basketballReferenceContractSource";
import { NBA_TO_BASKETBALL_REFERENCE_TEAMS } from "@/infrastructure/contracts/basketballReferenceTeamMapping";
import {
  canonicalizePlayerName,
  reconcileContractPlayerIdentities,
} from "@/infrastructure/playerIdentity/reconcileContractPlayerIdentities";

const version = "nba-today-2026-11-01";
const cutoffAt = "2026-11-01T04:00:00Z";
const season = "2026-27";
const teamCode = z.enum(NBA_TO_BASKETBALL_REFERENCE_TEAMS.map((row) => row.nbaAbbreviation));
const personId = z.string().regex(/^[1-9]\d*$/);
const usd = z.int().nonnegative();
const note = z.string().trim().min(1);
const status = z.enum(["supported", "provisional"]);
const sourcedAmount = z.strictObject({ amountUsd: usd, source: note });
const amount = z.union([
  sourcedAmount.extend({ status }),
  z.strictObject({
    status: z.literal("unknown"),
    amountUsd: z.null(),
    source: note,
    alternatives: z.array(sourcedAmount).optional(),
  }),
]);

const rosterSchema = z.object({
  cutoffAt: z.literal(cutoffAt),
  teamEvidence: z.record(teamCode, z.object({ nbaTeamId: z.int().positive() })),
  playersByNbaPersonId: z.record(
    personId,
    z.object({
      name: note,
      team: teamCode,
      rosterClass: z.enum(["standard", "two-way", "hardship"]),
    })
  ),
});
const captureSchema = z.object({
  schemaVersion: z.literal(1),
  sourceUrl: z.literal("https://www.basketball-reference.com/contracts/players.html"),
  observedAt: z.iso.datetime({ offset: true }),
  payload: z.string(),
});
const tier = z.enum(["first-apron", "second-apron"]);
const factsSchema = z.strictObject({
  version: z.literal(version),
  season: z.literal(season),
  cutoffAt: z.literal(cutoffAt),
  aliases: z.record(personId, z.string().regex(/^[a-z0-9]+$/)),
  players: z.record(
    personId,
    z.strictObject({
      team: teamCode,
      baseSalary: amount.optional(),
      capCharge: amount.optional(),
      guarantee: amount.optional(),
      otherPublishedFigures: z.array(sourcedAmount).optional(),
      options: z
        .array(
          z.strictObject({
            season: z.string().regex(/^\d{4}-\d{2}$/),
            kind: z.enum(["player", "team"]),
            disposition: z.enum(["reported", "exercised"]),
            salary: amount.optional(),
            source: note,
          })
        )
        .optional(),
      notes: note.optional(),
    })
  ),
  retained: z.array(z.strictObject({ team: teamCode, subject: note, charge: amount })),
  teamLeads: z.record(teamCode, z.tuple([z.int().positive(), usd.nullable(), tier.nullable()])),
  thresholds: z.strictObject({
    salaryCapUsd: usd,
    taxUsd: usd,
    firstApronUsd: usd,
    secondApronUsd: usd,
    source: note,
  }),
});

type Amount = z.infer<typeof amount>;
const unknown: Amount = {
  status: "unknown",
  amountUsd: null,
  source: "Not established at cutoff.",
};
const twoWayCap: Amount = {
  status: "supported",
  amountUsd: 0,
  source: "2023 NBA–NBPA CBA, Article VII; adopted two-way cap exclusion while classified two-way.",
};

/** Project the working finance evidence, without inferring cap charges from published salaries. */
export function prepareTodaySnapshotFinance(
  rawRoster: unknown,
  rawCapture: unknown,
  rawFacts: unknown
) {
  const roster = rosterSchema.parse(rawRoster);
  const capture = captureSchema.parse(rawCapture);
  const facts = factsSchema.parse(rawFacts);
  const teamIds = new Set(Object.values(roster.teamEvidence).map(({ nbaTeamId }) => nbaTeamId));
  if (
    teamIds.size !== 30 ||
    Object.keys(roster.teamEvidence).length !== 30 ||
    Object.keys(facts.teamLeads).length !== 30 ||
    NBA_TO_BASKETBALL_REFERENCE_TEAMS.some(
      ({ nbaAbbreviation }) => !roster.teamEvidence[nbaAbbreviation]
    )
  ) {
    throw new Error("Finance team set does not match the cutoff roster");
  }
  for (const [team, [nbaTeamId]] of Object.entries(facts.teamLeads)) {
    if (roster.teamEvidence[team].nbaTeamId !== nbaTeamId) {
      throw new Error(`Finance NBA team ID mismatch: ${team}`);
    }
  }
  for (const [id, fact] of Object.entries(facts.players)) {
    const player = roster.playersByNbaPersonId[id];
    if (player?.team !== fact.team || player.rosterClass === "two-way") {
      throw new Error(`Finance facts do not match the cutoff roster: ${id}`);
    }
  }
  if (
    Object.keys(facts.aliases).some(
      (id) => roster.playersByNbaPersonId[id]?.rosterClass !== "standard"
    ) ||
    new Set(Object.values(facts.aliases)).size !== Object.keys(facts.aliases).length
  ) {
    throw new Error("Finance aliases do not match the cutoff roster");
  }

  const retainedKeys = new Set(facts.retained.map(({ team, subject }) => `${team}/${subject}`));
  if (retainedKeys.size !== facts.retained.length) throw new Error("Duplicate retained obligation");

  // The current global table is not a historical team page. Partition its raw rows,
  // but report the real global URL/time, not the team parser's synthetic metadata.
  const table = capture.payload.match(
    /<table\b[^>]*\bid="player-contracts"[^>]*>([\s\S]*?)<\/table>/i
  )?.[1];
  const header = table?.match(/<thead\b[^>]*>[\s\S]*?<\/thead>/i)?.[0];
  if (!header || !table) throw new Error("Missing Basketball-Reference global contracts table");
  const rows = new Map<string, string[]>();
  for (const [row] of table.matchAll(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi)) {
    const team = row.match(
      /<td\b[^>]*\bdata-stat="team_id"[^>]*>\s*<a\b[^>]*>([A-Z]{3})<\/a>/i
    )?.[1];
    if (team) rows.set(team, [...(rows.get(team) ?? []), row]);
  }
  const teamsByCode = new Map(
    NBA_TO_BASKETBALL_REFERENCE_TEAMS.map(
      ({ nbaAbbreviation, basketballReferenceAbbreviation }) =>
        [nbaAbbreviation, basketballReferenceAbbreviation] as const
    )
  );
  const snapshots = NBA_TO_BASKETBALL_REFERENCE_TEAMS.map(({ basketballReferenceAbbreviation }) =>
    parseBasketballReferenceContractPage(
      `<table id="contracts">${header}<tbody>${(rows.get(basketballReferenceAbbreviation) ?? []).join("")}</tbody></table>`,
      {
        teamAbbreviation: basketballReferenceAbbreviation,
        season,
        observedAt: new Date(capture.observedAt),
      }
    )
  );
  const active = Object.entries(roster.playersByNbaPersonId);
  const standards = active.flatMap(([id, player]) =>
    player.rosterClass === "standard"
      ? [
          {
            playerId: id,
            providerId: id,
            fullName: player.name,
            nbaTeam: player.team,
            sourceTeam: teamsByCode.get(player.team) ?? player.team,
          },
        ]
      : []
  );
  const identity = reconcileContractPlayerIdentities(
    snapshots,
    standards,
    Object.entries(facts.aliases).map(([targetProviderId, sourcePlayerId]) => ({
      sourcePlayerId,
      targetProviderId,
      evidence: "Reviewed NBA ID and same-team B-Ref key in the November 1 finance report.",
    }))
  );
  const matched = new Map(
    identity.validated.map((row) => [row.targetPlayerId, row.sourcePlayerId])
  );
  if (Object.entries(facts.aliases).some(([id, slug]) => matched.get(id) !== slug)) {
    throw new Error("Finance alias lacks a unique same-team source row");
  }
  const bySlug = new Map(
    snapshots.flatMap((snapshot) => snapshot.contracts.map((row) => [row.playerSlug, row] as const))
  );
  // The shared reconciler rejects duplicate slugs but can prefer the first of
  // multiple slugs for one name. Finance requires a unique team-qualified row.
  const nameKey = (team: string, name: string) => `${team}/${canonicalizePlayerName(name)}`;
  const nameCounts = new Map<string, number>();
  for (const row of snapshots.flatMap((snapshot) => snapshot.contracts)) {
    const key = nameKey(row.teamAbbreviation, row.fullName);
    nameCounts.set(key, (nameCounts.get(key) ?? 0) + 1);
  }
  return {
    version,
    season,
    cutoffAt,
    status: "working-baseline" as const,
    thresholds: facts.thresholds,
    publishedFiguresSource: { sourceUrl: capture.sourceUrl, observedAt: capture.observedAt },
    activeContracts: active.map(([nbaPersonId, player]) => {
      const fact = facts.players[nbaPersonId];
      const matchedSlug = matched.get(nbaPersonId);
      const matchedRow = matchedSlug ? bySlug.get(matchedSlug) : undefined;
      const sourceKey = matchedRow && nameKey(matchedRow.teamAbbreviation, matchedRow.fullName);
      const rosterKey = matchedRow && nameKey(matchedRow.teamAbbreviation, player.name);
      const published =
        sourceKey &&
        nameCounts.get(sourceKey) === 1 &&
        (sourceKey === rosterKey || !nameCounts.has(rosterKey ?? ""))
          ? matchedRow
          : undefined;
      const sourcePlayerId = published?.playerSlug ?? null;
      const figure = published
        ? published.salaries.find((row) => row.season === season)?.amount
        : null;
      const publishedFigure: Amount =
        figure == null
          ? unknown
          : { amountUsd: figure, status: "provisional", source: capture.sourceUrl };
      return {
        nbaPersonId,
        ...player,
        nbaTeamId: roster.teamEvidence[player.team].nbaTeamId,
        sourcePlayerId,
        publishedFigure,
        baseSalary: fact?.baseSalary ?? unknown,
        capCharge: player.rosterClass === "two-way" ? twoWayCap : (fact?.capCharge ?? unknown),
        guarantee: fact?.guarantee ?? unknown,
        otherPublishedFigures: fact?.otherPublishedFigures ?? [],
        options: fact?.options ?? null,
        notes: fact?.notes ?? null,
      };
    }),
    retainedObligations: facts.retained.map((row) => ({
      ...row,
      nbaTeamId: roster.teamEvidence[row.team].nbaTeamId,
    })),
    teamLeadsSources: {
      deadCap: "November 15 NBA Salaries display; not cutoff accounting.",
      hardCap:
        "Hoops Rumors trigger list observed November 23; null means not listed, not uncapped.",
    },
    teams: Object.entries(roster.teamEvidence).map(([team, { nbaTeamId }]) => ({
      team,
      nbaTeamId,
      availableRoomUsd: null,
      completeLedger: false,
      hardCap:
        team === "BOS"
          ? ({
              tier: "first-apron",
              status: "supported",
              source:
                "July 16 exception tracker and August 20 Celtics offseason report: Robinson NTMLE.",
            } as const)
          : ({ tier: null, status: "unknown" } as const),
      laterObservations: {
        deadCapUsd: facts.teamLeads[team][1],
        hardCapTier: facts.teamLeads[team][2],
      },
    })),
  };
}

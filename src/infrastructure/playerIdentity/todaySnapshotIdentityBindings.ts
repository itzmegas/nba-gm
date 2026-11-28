import { z } from "zod";

const nbaId = z.int().positive();
const teamCode = z.string().regex(/^[A-Z]{3}$/);
const localId = z
  .uuid()
  .transform((id) => id.toLowerCase())
  .refine((id) => id !== "00000000-0000-0000-0000-000000000000", "Expected a local UUID");
const rosterSchema = z.object({
  cutoffAt: z.literal("2026-11-01T04:00:00Z"),
  teamEvidence: z.record(teamCode, z.object({ nbaTeamId: nbaId })),
  playersByNbaPersonId: z.record(z.string().regex(/^[1-9]\d*$/), z.unknown()),
});
const catalogSchema = z.object({
  teams: z.array(z.object({ id: localId, nba_id: nbaId, abbreviation: teamCode })),
  players: z.array(z.object({ id: localId, nba_id: nbaId.nullable() })),
});

type Entity = "team" | "player";
type IdentityRow = { id: string; nba_id: number | null; abbreviation?: string };
type Blocker =
  | { reason: "local-catalog-not-supplied" }
  | {
      entity: Entity;
      nbaId: number;
      reason:
        | "missing-nba-id"
        | "duplicate-nba-id"
        | "duplicate-local-id"
        | "team-abbreviation-mismatch";
    };

/** Audit a previously checked roster against a trusted export from the intended local catalog. */
export function auditTodayIdentityBindings(rawRoster: unknown, rawCatalog?: unknown) {
  const roster = rosterSchema.parse(rawRoster);
  const teams = Object.entries(roster.teamEvidence).map(([abbreviation, { nbaTeamId }]) => ({
    nbaId: nbaTeamId,
    abbreviation,
  }));
  const players = Object.keys(roster.playersByNbaPersonId).map((id) => ({
    nbaId: nbaId.parse(Number(id)),
  }));
  if (
    teams.length !== 30 ||
    new Set(teams.map((team) => team.nbaId)).size !== 30 ||
    players.length !== 523
  ) {
    throw new Error("Identity audit requires the November 1 roster with 30 teams and 523 players");
  }
  return auditTodayCatalogBindings(
    teams,
    players.map(({ nbaId }) => nbaId),
    rawCatalog
  );
}

/** Bind authoritative NBA IDs to exactly one local UUID; callers validate their roster first. */
export function auditTodayCatalogBindings(
  teams: { nbaId: number; abbreviation: string }[],
  playerIds: number[],
  rawCatalog?: unknown
) {
  const players = playerIds.map((nbaId) => ({ nbaId }));
  const expected = { teams: teams.length, players: players.length };
  const blockers: Blocker[] = [];
  if (rawCatalog === undefined) {
    blockers.push({ reason: "local-catalog-not-supplied" });
    return { status: "blocked" as const, expected, blockers, bindings: null };
  }
  const catalog = catalogSchema.parse(rawCatalog);

  function bind(
    entity: Entity,
    required: { nbaId: number; abbreviation?: string }[],
    rows: IdentityRow[]
  ) {
    const byNbaId = new Map<number, IdentityRow[]>();
    const localIdCounts = new Map<string, number>();
    for (const row of rows) {
      localIdCounts.set(row.id, (localIdCounts.get(row.id) ?? 0) + 1);
      if (row.nba_id !== null) {
        const matches = byNbaId.get(row.nba_id);
        if (matches) matches.push(row);
        else byNbaId.set(row.nba_id, [row]);
      }
    }
    const bindings = new Map<number, string>();
    for (const { nbaId, abbreviation } of required) {
      const matches = byNbaId.get(nbaId);
      if (!matches) blockers.push({ entity, nbaId, reason: "missing-nba-id" });
      else if (matches.length !== 1) blockers.push({ entity, nbaId, reason: "duplicate-nba-id" });
      else if (localIdCounts.get(matches[0].id) !== 1)
        blockers.push({ entity, nbaId, reason: "duplicate-local-id" });
      else if (entity === "team" && matches[0].abbreviation !== abbreviation)
        blockers.push({ entity, nbaId, reason: "team-abbreviation-mismatch" });
      else bindings.set(nbaId, matches[0].id);
    }
    return bindings;
  }

  const teamBindings = bind("team", teams, catalog.teams);
  const playerBindings = bind("player", players, catalog.players);
  if (blockers.length > 0)
    return { status: "blocked" as const, expected, blockers, bindings: null };
  return {
    status: "bound" as const,
    expected,
    blockers,
    bindings: { teams: teamBindings, players: playerBindings },
  };
}

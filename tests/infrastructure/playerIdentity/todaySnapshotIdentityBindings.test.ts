import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { auditTodayIdentityBindings } from "@/infrastructure/playerIdentity/todaySnapshotIdentityBindings";

const roster: {
  teamEvidence: Record<string, { nbaTeamId: number }>;
  playersByNbaPersonId: Record<string, unknown>;
} = JSON.parse(
  readFileSync(
    new URL(
      "../../../data/real-scenarios/2026-27/2026-11-01/roster-candidate.json",
      import.meta.url
    ),
    "utf8"
  )
);

// Synthetic UUIDs are only for exercising the export format in tests.
const fixtureId = (n: number) => `00000000-0000-4000-8000-${n.toString(16).padStart(12, "0")}`;
function catalog() {
  return {
    teams: Object.entries(roster.teamEvidence).map(([abbreviation, { nbaTeamId }], i) => ({
      id: fixtureId(i + 1),
      nba_id: nbaTeamId,
      abbreviation,
    })),
    players: Object.keys(roster.playersByNbaPersonId).map((id, i) => ({
      id: fixtureId(i + 100),
      nba_id: Number(id),
    })),
  };
}

describe("November 1 offline NBA-to-local identity audit", () => {
  it("binds all accepted team and person IDs to the UUIDs supplied by the export", () => {
    const input = catalog();
    const result = auditTodayIdentityBindings(roster, {
      teams: input.teams.toReversed(),
      players: [
        ...input.players,
        { id: fixtureId(999), nba_id: 1 },
        { id: fixtureId(998), nba_id: null },
      ],
    });
    expect(result.status).toBe("bound");
    expect(result.bindings?.teams).toEqual(new Map(input.teams.map((row) => [row.nba_id, row.id])));
    expect(result.bindings?.players).toEqual(
      new Map(input.players.map((row) => [row.nba_id, row.id]))
    );
    expect(result.expected).toEqual({ teams: 30, players: 523 });
  });

  it("blocks initialization when no authoritative export is supplied", () => {
    expect(auditTodayIdentityBindings(roster)).toMatchObject({
      status: "blocked",
      expected: { teams: 30, players: 523 },
      bindings: null,
      blockers: [{ reason: "local-catalog-not-supplied" }],
    });
  });

  it("reports missing team/player IDs without using ESPN IDs or names", () => {
    const input = catalog();
    const team = input.teams.shift();
    const player = input.players.shift();
    if (!team || !player) throw new Error("Expected source identities");
    const result = auditTodayIdentityBindings(roster, {
      teams: input.teams,
      players: [...input.players, { id: player.id, nba_id: null, espn_id: player.nba_id }],
    });
    expect(result).toMatchObject({ status: "blocked", bindings: null });
    expect(result.blockers).toEqual([
      { entity: "team", nbaId: team.nba_id, reason: "missing-nba-id" },
      { entity: "player", nbaId: player.nba_id, reason: "missing-nba-id" },
    ]);
  });

  it("blocks a repeated source ID and a UUID shared with another catalog entry", () => {
    const input = catalog();
    const player = input.players[10];
    const team = input.teams[0];
    const result = auditTodayIdentityBindings(roster, {
      teams: [...input.teams, { ...team, id: fixtureId(999) }],
      players: [...input.players, { id: player.id.toUpperCase(), nba_id: null }],
    });
    expect(result).toMatchObject({ status: "blocked", bindings: null });
    expect(result.blockers).toEqual([
      { entity: "team", nbaId: team.nba_id, reason: "duplicate-nba-id" },
      { entity: "player", nbaId: player.nba_id, reason: "duplicate-local-id" },
    ]);
  });

  it("rejects a swapped team identity even when the NBA ID set has not changed", () => {
    const input = catalog();
    const [first, second] = input.teams;
    [first.nba_id, second.nba_id] = [second.nba_id, first.nba_id];
    const result = auditTodayIdentityBindings(roster, input);
    expect(result).toMatchObject({ status: "blocked", bindings: null });
    expect(result.blockers).toEqual([
      { entity: "team", nbaId: second.nba_id, reason: "team-abbreviation-mismatch" },
      { entity: "team", nbaId: first.nba_id, reason: "team-abbreviation-mismatch" },
    ]);
  });

  it("refuses a malformed UUID instead of creating a replacement", () => {
    const input = catalog();
    input.players[0].id = "not-a-uuid";
    expect(() => auditTodayIdentityBindings(roster, input)).toThrow(/players/);
  });
});

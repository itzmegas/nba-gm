import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import {
  type CupGroupLabel,
  qualifyCup,
  rankCupConference,
} from "@/domain/services/CupQualification";
import { DECEMBER_TODAY_CUTOFF as cutoff } from "@/infrastructure/schedule/decemberTodaySnapshot";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

const root = "data/real-scenarios/2026-27";
const json = (path: string) => JSON.parse(readFileSync(`${root}/${path}`, "utf8"));
const nba = json("2026-11-17/stats-schedule.json");
const prior = json("2026-11-01/cup-tiebreakers.json").priorSeason.teams as {
  nbaTeamId: number;
  wins: number;
}[];
const baseline = json("2026-11-01/roster-candidate.json");
const hash = (bytes: string) => createHash("sha256").update(bytes).digest("hex");
const proof = {
  url: "https://example.test/synthetic-december-capture",
  observedAt: "2026-12-01T08:00:00Z",
  file: "capture.txt",
  sha256: hash("synthetic test only"),
};
const asOf = { asOf: cutoff, sources: [proof] };
type RosterClass = "standard" | "two-way" | "hardship";
type Side = { nbaTeamId: number; rosterClass: RosterClass };

// Historical IDs and fixture geometry only. Scores and cutoff provenance below are synthetic.
function fixture() {
  const groups = new Map<string, CupGroupLabel>(
    nba.payload.leagueSchedule.gameDates.flatMap(({ games }: { games: Record<string, string>[] }) =>
      games
        .filter(({ gameSubtype }) => gameSubtype === "in-season")
        .map(({ gameId, gameSubLabel }) => [gameId, gameSubLabel as CupGroupLabel])
    )
  );
  const rows = Object.entries<{ nbaTeamId: number }>(baseline.teamEvidence);
  const teams = rows.map(([abbreviation, { nbaTeamId }]) => ({
    abbreviation,
    nbaTeamId,
    conference: groupsForTeam(nbaTeamId).startsWith("East") ? "East" : "West",
  }));
  function groupsForTeam(nbaTeamId: number): CupGroupLabel {
    const game = schedule.games.find(
      (g) => g.cupStage === "group" && [g.homeNbaTeamId, g.awayNbaTeamId].includes(nbaTeamId)
    );
    const group = game && groups.get(game.sourceGameId);
    if (!group) throw new Error("Missing synthetic team group");
    return group;
  }
  const players = Object.entries<{ team: string; rosterClass: RosterClass }>(
    baseline.playersByNbaPersonId
  ).map(([id, row]) => ({
    nbaPersonId: Number(id),
    nbaTeamId: baseline.teamEvidence[row.team].nbaTeamId as number,
    rosterClass: row.rosterClass,
  }));
  const standings = teams.map(({ nbaTeamId }) => ({
    nbaTeamId,
    wins: 0,
    losses: 0,
    conferenceRank: 0,
  }));
  const games = base.map((game) => ({
    sourceGameId: game.sourceGameId,
    scheduledAt: game.scheduledAt,
    homeNbaTeamId: game.homeNbaTeamId,
    awayNbaTeamId: game.awayNbaTeamId,
    cupStage: game.cupStage,
    assignmentKnownAt: null as string | null,
  }));
  const results = games
    .filter((game) => game.scheduledAt && game.scheduledAt < cutoff)
    .map((game) => {
      const homeWins = game.homeNbaTeamId < game.awayNbaTeamId;
      const winner = Math.min(game.homeNbaTeamId, game.awayNbaTeamId);
      const winningScore = 300 - (winner - 1610612737) * 3 - Number(game.sourceGameId.slice(-2));
      const homeScore = homeWins ? winningScore : 80;
      const awayScore = homeWins ? 80 : winningScore;
      const home = standings.find((row) => row.nbaTeamId === game.homeNbaTeamId);
      const away = standings.find((row) => row.nbaTeamId === game.awayNbaTeamId);
      if (!home || !away || !game.scheduledAt) throw new Error("Invalid synthetic fixture");
      const completedAt = new Date(Date.parse(game.scheduledAt) + 7200000).toISOString();
      if (Date.parse(completedAt) < Date.parse(cutoff)) {
        (homeWins ? home : away).wins++;
        (homeWins ? away : home).losses++;
      }
      return {
        sourceGameId: game.sourceGameId,
        status: "Final",
        observedAt: proof.observedAt,
        completedAt: completedAt as string | null,
        homeScore,
        awayScore,
        regulation:
          game.cupStage === "group"
            ? { homeRegulation: homeScore, awayRegulation: awayScore }
            : null,
        sourceUrl: proof.url,
      };
    });
  const winFraction = (row: (typeof standings)[number]) => row.wins / (row.wins + row.losses || 1);
  for (const conference of ["East", "West"]) {
    standings
      .filter((r) => groupsForTeam(r.nbaTeamId).startsWith(conference))
      .sort((a, b) => winFraction(b) - winFraction(a))
      .forEach((row, i) => {
        row.conferenceRank = i + 1;
      });
  }
  const tables = [...new Set(groups.values())].map((group) => ({
    group,
    games: games
      .filter((game) => groups.get(game.sourceGameId) === group)
      .map((game) => {
        const score = results.find((row) => row.sourceGameId === game.sourceGameId);
        if (!score?.regulation) throw new Error("Missing synthetic Cup outcome");
        return { ...game, result: { ...score, ...score.regulation } };
      }),
  }));
  const priorWins = new Map(prior.map((r) => [r.nbaTeamId, r.wins]));
  const projected = qualifyCup(tables, priorWins);
  if (projected.qualification.status !== "qualified") throw new Error("Synthetic Cup draw");
  const { qualifiers } = projected.qualification;
  const qualified = qualifiers.map((q) => q.nbaTeamId);
  const makeExtra = (
    homeNbaTeamId: number,
    awayNbaTeamId: number,
    cupStage: "quarterfinal" | null,
    index: number
  ) => ({
    sourceGameId: `00226${String(1201 + index).padStart(5, "0")}`,
    scheduledAt: cupStage ? "2026-12-05T01:00:00Z" : "2026-12-07T01:00:00Z",
    homeNbaTeamId,
    awayNbaTeamId,
    cupStage,
    assignmentKnownAt: "2026-11-30T15:00:00Z",
  });
  const quarterfinals = ["East", "West"].flatMap((conference, offset) => {
    const winners = projected.groups
      .filter(({ group }) => group.startsWith(conference))
      .map(({ ranks }) => ranks[0][0]);
    const wildCard = qualifiers.find(
      ({ group, via }) => group.startsWith(conference) && via === "wild-card"
    );
    if (!wildCard) throw new Error("Missing synthetic wild card");
    const ids = [
      ...rankCupConference(winners, priorWins)
        .flat()
        .map(({ nbaTeamId }) => nbaTeamId),
      wildCard.nbaTeamId,
    ];
    return [
      makeExtra(ids[0], ids[3], "quarterfinal", offset * 2),
      makeExtra(ids[1], ids[2], "quarterfinal", offset * 2 + 1),
    ];
  });
  const nonQualifiers = teams.filter(({ nbaTeamId }) => !qualified.includes(nbaTeamId));
  const extraGames = nonQualifiers.map(({ nbaTeamId }, index) =>
    makeExtra(nbaTeamId, nonQualifiers[(index + 1) % 22].nbaTeamId, null, 4 + index)
  );
  const uuid = (id: number) => `10000000-0000-4000-8000-${String(id).padStart(12, "0")}`;
  const catalog = {
    teams: teams.map(({ nbaTeamId, abbreviation, conference }) => ({
      id: uuid(nbaTeamId),
      nba_id: nbaTeamId,
      abbreviation,
      conference,
    })),
    players: players.map(({ nbaPersonId }) => ({ id: uuid(nbaPersonId), nba_id: nbaPersonId })),
  };
  return {
    catalog,
    input: {
      schemaVersion: 1,
      season: "2026-27",
      cutoffAt: cutoff,
      roster: { ...asOf, teams, players },
      movements: {
        ...asOf,
        from: "2026-11-01T04:00:00Z",
        rows: [] as {
          nbaPersonId: number;
          effectiveAt: string;
          before: Side | null;
          after: Side | null;
        }[],
      },
      finance: {
        ...asOf,
        active: players.map(({ nbaPersonId }) => ({
          nbaPersonId,
          baseSalaryUsd: null,
          capChargeUsd: null,
          guaranteedUsd: null,
        })),
        retained: teams.map(({ nbaTeamId }) => ({ nbaTeamId, amountUsd: null })),
      },
      schedule: { ...asOf, fixtures: [...games, ...quarterfinals, ...extraGames] },
      results: { ...asOf, games: results },
      standings: { ...asOf, teams: standings },
      cup: {
        ...asOf,
        quarterfinals,
        championship: { sourceGameId: "0062600001", scheduledAt: "2026-12-12T01:00:00Z" },
      },
    },
  };
}

const schedule = parseNbaScheduleCapture(nba, "2026-27");
const base = schedule.games.filter(
  (g) => g.competitionPhase === "regular_season" && !g.unassigned && g.scheduledAt
);
type Case = ReturnType<typeof fixture>;

function run({ catalog, input }: Case) {
  const path = mkdtempSync(join(tmpdir(), "nba-today-december-test-"));
  try {
    const files = [join(path, "catalog.json"), join(path, "evidence.json")];
    writeFileSync(files[0], JSON.stringify(catalog));
    writeFileSync(files[1], JSON.stringify(input));
    writeFileSync(join(path, proof.file), "synthetic test only");
    const run = spawnSync(
      "bun",
      ["--no-env-file", "run", "scripts/build-nba-today-snapshot.ts", cutoff, ...files],
      { encoding: "utf8", timeout: 15_000 }
    );
    expect(run.error).toBeUndefined();
    return { ...run, report: JSON.parse(run.stderr) };
  } finally {
    rmSync(path, { recursive: true, force: true });
  }
}

it("writes reproducible December candidate bytes, without hiding financial unknowns", () => {
  const sample = fixture();
  const first = run(sample);
  expect(first.status, first.stderr).toBe(0);
  expect(first.report).toMatchObject({ cutoffAt: cutoff, missing: [], sha256: hash(first.stdout) });
  expect(run(sample).stdout).toBe(first.stdout);
  const payload = JSON.parse(first.stdout);
  expect(payload).toMatchObject({
    cutoffAt: cutoff,
    eligibility: "offline-only",
    finance: { active: [{ baseSalaryUsd: null }, ...sample.input.finance.active.slice(1)] },
    cup: { pendingRegularSeasonGames: 4 },
  });
  const boundary = payload.inventory.find(
    (row: { sourceGameId: string }) => row.sourceGameId === "0022600318"
  );
  expect(boundary).toMatchObject({ status: "scheduled" });
  expect(boundary).not.toHaveProperty("homeScore");
  expect(boundary).not.toHaveProperty("completedAt");
}, 35_000);

it.each<[string, (test: Case) => void]>([
  [
    "identity",
    ({ catalog }) => {
      catalog.players.pop();
    },
  ],
  [
    "capture digest",
    ({ input }) => {
      input.roster.sources = [{ ...proof, sha256: hash("different bytes") }];
    },
  ],
  [
    "conference",
    ({ catalog }) => {
      const east = catalog.teams.find((t) => t.conference === "East");
      const west = catalog.teams.find((t) => t.conference === "West");
      if (!east || !west) throw new Error("Missing synthetic conferences");
      [east.conference, west.conference] = [west.conference, east.conference];
    },
  ],
  [
    "movement",
    ({ input }) => {
      const player = input.roster.players[0];
      player.nbaTeamId = player.nbaTeamId === 1610612737 ? 1610612738 : 1610612737;
    },
  ],
  [
    "calendar",
    ({ input }) => {
      const game = input.schedule.fixtures[0];
      [game.homeNbaTeamId, game.awayNbaTeamId] = [game.awayNbaTeamId, game.homeNbaTeamId];
    },
  ],
  [
    "strictly before",
    ({ input }) => {
      input.results.games[0].completedAt = null;
      input.results.games[0].observedAt = cutoff;
    },
  ],
  [
    "pre-cutoff capture",
    ({ input }) => {
      input.results.games[0].completedAt = null;
      input.results.games[0].observedAt = "2026-12-01T04:59:59Z";
    },
  ],
  [
    "regulation",
    ({ input }) => {
      input.results.games[0].regulation = { homeRegulation: 100, awayRegulation: 100 };
    },
  ],
  [
    "standings",
    ({ input }) => {
      input.standings.teams[0].wins++;
    },
  ],
  [
    "Cup",
    ({ input }) => {
      input.cup.quarterfinals = input.cup.quarterfinals.slice(1);
    },
  ],
  [
    "quarterfinal seeded matchups",
    ({ input }) => {
      const [first, second] = input.cup.quarterfinals;
      [first.awayNbaTeamId, second.awayNbaTeamId] = [second.awayNbaTeamId, first.awayNbaTeamId];
    },
  ],
  [
    "reserved Cup game ID",
    ({ input }) => {
      input.schedule.fixtures[1204].sourceGameId = "0022601229";
    },
  ],
  [
    "off-night window",
    ({ input }) => {
      input.schedule.fixtures[1204].scheduledAt = "2027-01-06T00:00:00Z";
    },
  ],
  [
    "Championship slot",
    ({ input }) => {
      input.cup.championship.scheduledAt = "2027-01-12T01:00:00Z";
    },
  ],
])(
  "rejects unverified %s without emitting payload",
  (rule, change) => {
    const sample = fixture();
    change(sample);
    const result = run(sample);
    expect(result.status).toBe(1);
    expect(result.stdout).toBe("");
    expect(result.report).toMatchObject({ cutoffAt: cutoff, sha256: null });
    expect(result.report.errors).toEqual(
      expect.arrayContaining([expect.stringMatching(new RegExp(rule, "i"))])
    );
  },
  20_000
);

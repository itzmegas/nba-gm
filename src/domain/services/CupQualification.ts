export const conferences = ["East", "West"] as const;
export type Conference = (typeof conferences)[number];
export type CupGroupLabel = `${Conference} Group ${"A" | "B" | "C"}`;

export interface CupScore {
  homeScore: number;
  awayScore: number;
  homeRegulation: number;
  awayRegulation: number;
}

interface CupGroupGame {
  homeNbaTeamId: number;
  awayNbaTeamId: number;
  result?: CupScore;
}

interface CupGroup {
  group: CupGroupLabel;
  games: readonly CupGroupGame[];
}

interface Standing {
  nbaTeamId: number;
  wins: number;
  losses: number;
  pointDifferential: number;
  pointsScored: number;
}

type Draw =
  | { stage: "group"; group: CupGroupLabel; nbaTeamIds: number[] }
  | { stage: "wild-card"; conference: Conference; nbaTeamIds: number[] };

interface Qualifier {
  nbaTeamId: number;
  group: CupGroupLabel;
  via: "group-winner" | "wild-card";
}

type Qualification =
  | { status: "incomplete" }
  | { status: "draw-required"; ties: Draw[] }
  | { status: "qualified"; qualifiers: Qualifier[] };

function rank<T>(rows: readonly T[], metric: (row: T) => number): T[][] {
  const tiers = new Map<number, T[]>();
  for (const row of rows) {
    const value = metric(row);
    const tier = tiers.get(value);
    if (tier) tier.push(row);
    else tiers.set(value, [row]);
  }
  return [...tiers].sort(([a], [b]) => b - a).map(([, tier]) => tier);
}

function breakScoringTies<T extends Standing>(tied: T[], priorWins: ReadonlyMap<number, number>) {
  return rank(tied, (row) => row.pointDifferential)
    .flatMap((tier) => rank(tier, (row) => row.pointsScored))
    .flatMap((tier) =>
      rank(tier, ({ nbaTeamId }) => {
        const wins = priorWins.get(nbaTeamId);
        if (wins === undefined) throw new Error(`Missing prior record for NBA team ${nbaTeamId}`);
        return wins;
      })
    );
}

/** Conference ordering across groups has no group head-to-head result to compare. */
export function rankCupConference(
  rows: readonly Standing[],
  priorWins: ReadonlyMap<number, number>
) {
  return rank(rows, (row) => row.wins).flatMap((tier) => breakScoringTies(tier, priorWins));
}

function projectGroup({ group, games }: CupGroup, priorWins: ReadonlyMap<number, number>) {
  const standings = new Map<number, Standing>();
  function team(nbaTeamId: number) {
    const existing = standings.get(nbaTeamId);
    if (existing) return existing;
    const row = { nbaTeamId, wins: 0, losses: 0, pointDifferential: 0, pointsScored: 0 };
    standings.set(nbaTeamId, row);
    return row;
  }

  const decisions: { winner: number; loser: number }[] = [];
  for (const game of games) {
    const home = team(game.homeNbaTeamId);
    const away = team(game.awayNbaTeamId);
    if (!game.result) continue;
    const { homeScore, awayScore, homeRegulation, awayRegulation } = game.result;
    const [winner, loser] = homeScore > awayScore ? [home, away] : [away, home];
    winner.wins++;
    loser.losses++;
    decisions.push({ winner: winner.nbaTeamId, loser: loser.nbaTeamId });
    home.pointsScored += homeRegulation;
    away.pointsScored += awayRegulation;
    home.pointDifferential += homeRegulation - awayRegulation;
    away.pointDifferential += awayRegulation - homeRegulation;
  }

  const rows = [...standings.values()].sort((a, b) => a.nbaTeamId - b.nbaTeamId);
  const complete = decisions.length === games.length;
  const ranks = complete
    ? rank(rows, (row) => row.wins).flatMap((tied) => {
        const ids = new Set(tied.map((row) => row.nbaTeamId));
        // Compare the mini-table within the entire equal-record tier, not pairs of opponents.
        return rank(
          tied,
          ({ nbaTeamId }) =>
            decisions.filter(({ winner, loser }) => winner === nbaTeamId && ids.has(loser)).length
        ).flatMap((tier) => breakScoringTies(tier, priorWins));
      })
    : rank(rows, ({ wins, losses }) => wins / (wins + losses || 1));

  return { group, gamesPlayed: decisions.length, complete, ranks };
}

function selectQualifiers(
  groups: ReturnType<typeof projectGroup>[],
  priorWins: ReadonlyMap<number, number>
): Qualification {
  if (groups.some(({ complete }) => !complete)) return { status: "incomplete" };

  const ties: Draw[] = [];
  const qualifiers: Qualifier[] = [];
  const runnersUp: (Standing & { group: CupGroupLabel })[] = [];
  for (const { group, ranks } of groups) {
    const [first, second] = ranks;
    const tied = first.length > 1 ? first : second;
    if (tied.length > 1) {
      ties.push({ stage: "group", group, nbaTeamIds: tied.map(({ nbaTeamId }) => nbaTeamId) });
      continue;
    }
    qualifiers.push({ group, nbaTeamId: first[0].nbaTeamId, via: "group-winner" });
    runnersUp.push({ group, ...second[0] });
  }
  if (ties.length > 0) return { status: "draw-required", ties };

  for (const conference of conferences) {
    const candidates = runnersUp.filter(({ group }) => group.startsWith(conference));
    const [bestRecord] = rank(candidates, (row) => row.wins);
    const [best] = breakScoringTies(bestRecord, priorWins);
    if (best.length > 1) {
      ties.push({
        stage: "wild-card",
        conference,
        nbaTeamIds: best.map(({ nbaTeamId }) => nbaTeamId).sort((a, b) => a - b),
      });
    } else {
      const [{ group, nbaTeamId }] = best;
      qualifiers.push({ group, nbaTeamId, via: "wild-card" });
    }
  }

  return ties.length > 0 ? { status: "draw-required", ties } : { status: "qualified", qualifiers };
}

/** Ranks validated complete round-robin schedules, retaining shared ranks if a draw is needed. */
export function qualifyCup(groups: readonly CupGroup[], priorWins: ReadonlyMap<number, number>) {
  const tables = groups.map((group) => projectGroup(group, priorWins));
  return { groups: tables, qualification: selectQualifiers(tables, priorWins) };
}

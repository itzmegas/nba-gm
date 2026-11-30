import { readFileSync } from "node:fs";
import { expect, it } from "vitest";
import { projectTodayCupCalendar } from "@/infrastructure/schedule/todayCupCalendar";
import { projectTodayCupStandings } from "@/infrastructure/schedule/todayCupStandings";

const root = new URL("../../../data/real-scenarios/2026-27/", import.meta.url);
const read = (path: string) => JSON.parse(readFileSync(new URL(path, root), "utf8")) as unknown;
const schedule = read("2026-11-17/stats-schedule.json") as {
  payload: {
    leagueSchedule: {
      gameDates: {
        games: {
          gameId: string;
          gameDateTimeUTC: string;
          gameSubLabel: string;
          homeTeam: { teamId: number; teamTricode: string; score: number };
          awayTeam: { teamId: number; teamTricode: string; score: number };
        }[];
      }[];
    };
  };
};
const evidence = read("2026-11-01/result-evidence.json");
const supplement = read("2026-11-01/cup-tiebreakers.json") as {
  priorSeason: { teams: { nbaTeamId: number; wins: number; losses: number }[] };
};

const strength: Record<string, string[]> = {
  "East Group A": ["DET", "ORL", "TOR", "MIL", "BKN"],
  "East Group B": ["MIA", "PHI", "NYK", "CLE", "IND"],
  "East Group C": ["BOS", "WAS", "ATL", "CHA", "CHI"],
  "West Group A": ["DEN", "DAL", "HOU", "PHX", "UTA"],
  "West Group B": ["MIN", "OKC", "MEM", "NOP", "LAC"],
  "West Group C": ["GSW", "LAL", "SAS", "POR", "SAC"],
};

function score(
  sourceGameId: string,
  homeScore: number,
  awayScore: number,
  homeRegulation = homeScore,
  awayRegulation = awayScore
) {
  return { sourceGameId, homeScore, awayScore, homeRegulation, awayRegulation };
}

const futureGames = schedule.payload.leagueSchedule.gameDates
  .flatMap(({ games }) => games)
  .filter((game) => strength[game.gameSubLabel] && game.gameDateTimeUTC >= "2026-11-01T04:00:00Z");

function simulate(...overrides: ReturnType<typeof score>[]) {
  return futureGames.map((game) => {
    const order = strength[game.gameSubLabel];
    const homeWins =
      order.indexOf(game.homeTeam.teamTricode) < order.indexOf(game.awayTeam.teamTricode);
    return (
      overrides.find((row) => row.sourceGameId === game.gameId) ??
      score(game.gameId, homeWins ? 110 : 100, homeWins ? 100 : 110)
    );
  });
}

const project = (results: unknown = []) =>
  projectTodayCupStandings(schedule, evidence, supplement, results);
type Projection = ReturnType<typeof project>;
const eastC = (result: Projection) => result.groups.find(({ group }) => group === "East Group C");
const eastCRanks = (result: Projection) =>
  eastC(result)?.ranks.map((rank) => rank.map(({ nbaTeamId }) => nbaTeamId));
const qualified = (nbaTeamId: number, via: string, group: string) => ({ nbaTeamId, via, group });

it("uses exactly the ten admitted group results at the cutoff, even with later finals in the capture", () => {
  const result = project();
  expect(result.qualification).toEqual({ status: "incomplete" });
  expect(result.groups).toHaveLength(6);
  expect(result.groups.map(({ gamesPlayed }) => gamesPlayed)).toEqual([2, 2, 2, 2, 1, 1]);
  const standings = result.groups.flatMap(({ ranks }) => ranks.flat());
  expect(standings).toHaveLength(30);
  expect(standings.reduce((wins, row) => wins + row.wins, 0)).toBe(10);
  expect(standings.reduce((losses, row) => losses + row.losses, 0)).toBe(10);
  expect(standings.find(({ nbaTeamId }) => nbaTeamId === 1610612738)).toEqual({
    nbaTeamId: 1610612738,
    wins: 1,
    losses: 0,
    pointDifferential: 14,
    pointsScored: 125,
  });
});

it("qualifies six winners and two conference runners-up from this save, never from capture scores", () => {
  const scores = simulate();
  expect(scores).toHaveLength(50);
  const expected = {
    status: "qualified",
    qualifiers: [
      qualified(1610612765, "group-winner", "East Group A"),
      qualified(1610612748, "group-winner", "East Group B"),
      qualified(1610612738, "group-winner", "East Group C"),
      qualified(1610612743, "group-winner", "West Group A"),
      qualified(1610612750, "group-winner", "West Group B"),
      qualified(1610612744, "group-winner", "West Group C"),
      qualified(1610612764, "wild-card", "East Group C"),
      qualified(1610612760, "wild-card", "West Group B"),
    ],
  };
  const result = project(scores);
  expect(result.qualification).toEqual(expected);
  expect(result.groups.every(({ gamesPlayed }) => gamesPlayed === 10)).toBe(true);

  const withDifferentRealFinals = structuredClone(schedule);
  for (const day of withDifferentRealFinals.payload.leagueSchedule.gameDates) {
    for (const game of day.games) {
      if (game.gameDateTimeUTC >= "2026-11-01T04:00:00Z") {
        game.homeTeam.score = 0;
        game.awayTeam.score = 300;
      }
    }
  }
  expect(
    projectTodayCupStandings(withDifferentRealFinals, evidence, supplement, scores.toReversed())
  ).toEqual(result);
  expect(project(simulate(score("0022600053", 80, 120))).qualification).toMatchObject({
    qualifiers: expect.arrayContaining([qualified(1610612753, "wild-card", "East Group A")]),
  });
});

it("does not make a definitive selection with even one group result missing", () => {
  const result = project(simulate().slice(0, -1));
  expect(result.groups.reduce((count, { gamesPlayed }) => count + gamesPlayed, 0)).toBe(59);
  expect(result.qualification).toEqual({ status: "incomplete" });
});

it("breaks a two-team group tie by their actual head-to-head before point differential", () => {
  const result = project(
    simulate(
      score("0022600026", 135, 100), // CHA beats BOS.
      score("0022600056", 100, 110), // CHI beats CHA.
      score("0022600068", 100, 110), // ATL beats BOS; ATL also beats WAS below.
      score("0022600025", 110, 100),
      score("0022600053", 100, 101) // BOS beats WAS.
    )
  );
  expect(eastCRanks(result)?.slice(0, 3)).toEqual([[1610612737], [1610612738], [1610612764]]);
  expect(
    eastC(result)
      ?.ranks.flat()
      .slice(1, 3)
      .map(({ wins, pointDifferential }) => [wins, pointDifferential])
  ).toEqual([
    [2, -30],
    [2, 15],
  ]);
});

it.each([
  {
    atlHome: 110,
    atlAway: 100,
    chiHome: 100,
    top: [1610612764, 1610612738, 1610612737],
    criterion: "differential",
  },
  {
    atlHome: 126,
    atlAway: 112,
    chiHome: 102,
    top: [1610612737, 1610612738, 1610612764],
    criterion: "regulation points",
  },
  {
    atlHome: 125,
    atlAway: 111,
    chiHome: 102,
    top: [1610612738, 1610612737, 1610612764],
    criterion: "2025–26 record",
  },
])("breaks a three-team group head-to-head cycle by $criterion", ({
  atlHome,
  atlAway,
  chiHome,
  top,
}) => {
  const result = project(
    simulate(
      score("0022600068", 100, 110), // ATL beats BOS, BOS beats WAS, WAS beats ATL.
      score("0022600043", atlHome, atlAway),
      score("0022600047", chiHome, 110)
    )
  );
  expect(eastCRanks(result)?.slice(0, 3)).toEqual(top.map((id) => [id]));
});

it("uses scoring, not head-to-head, between equal-record runners-up from different groups", () => {
  const result = project(
    simulate(
      score("0022600053", 80, 120), // WAS falls behind ORL and PHI on differential.
      score("0022600027", 112, 123),
      score("0022600066", 111, 122)
    )
  );
  expect(result.qualification).toMatchObject({
    status: "qualified",
    qualifiers: expect.arrayContaining([qualified(1610612755, "wild-card", "East Group B")]),
  });
});

it("uses the prior-season record after an otherwise even wild card tie", () => {
  const result = project(simulate(score("0022600053", 126, 145)));
  expect(result.qualification).toMatchObject({
    status: "qualified",
    qualifiers: expect.arrayContaining([qualified(1610612753, "wild-card", "East Group A")]),
  });
});

it("reports a wild card draw requirement without fabricating a qualifier", () => {
  const result = project(
    simulate(
      score("0022600053", 80, 120),
      score("0022600027", 111, 122),
      score("0022600066", 110, 121)
    )
  );
  expect(result.qualification).toEqual({
    status: "draw-required",
    ties: [{ stage: "wild-card", conference: "East", nbaTeamIds: [1610612753, 1610612755] }],
  });
});

it("retains a tied group rank when the decision would require a draw", () => {
  const tiedPriorSeason = structuredClone(supplement);
  const atl = tiedPriorSeason.priorSeason.teams.find(({ nbaTeamId }) => nbaTeamId === 1610612737);
  if (!atl) throw new Error("Missing ATL in test supplement");
  Object.assign(atl, { wins: 56, losses: 26 });
  const result = projectTodayCupStandings(
    schedule,
    evidence,
    tiedPriorSeason,
    simulate(
      score("0022600068", 100, 110),
      score("0022600043", 125, 111),
      score("0022600047", 102, 110)
    )
  );
  expect(eastCRanks(result)?.[0]).toEqual([1610612737, 1610612738]);
  expect(result.qualification).toEqual({
    status: "draw-required",
    ties: [{ stage: "group", group: "East Group C", nbaTeamIds: [1610612737, 1610612738] }],
  });
});

it("uses the final winner but counts zero differential and regulation points for overtime", () => {
  const result = project([score("0022600053", 129, 125, 117, 117)]);
  const standings = eastC(result)?.ranks.flat();
  expect(standings?.find(({ nbaTeamId }) => nbaTeamId === 1610612764)).toMatchObject({
    wins: 2,
    losses: 0,
    pointDifferential: 16,
    pointsScored: 212,
  });
  expect(standings?.find(({ nbaTeamId }) => nbaTeamId === 1610612738)).toMatchObject({
    wins: 1,
    losses: 1,
    pointDifferential: 14,
    pointsScored: 242,
  });
});

it.each([
  { results: [score("0022600016", 90, 110)], error: /not a pending Cup group fixture/ },
  { results: [score("0022600149", 90, 110)], error: /not a pending Cup group fixture/ },
  { results: [score("0022600053", 129, 125), score("0022600053", 125, 129)], error: /Duplicate/ },
  { results: [score("0022600053", 129, 125, 117, 116)], error: /Invalid Cup score/ },
])("rejects invalid simulated results: $error", ({ results, error }) => {
  expect(() => project(results)).toThrow(error);
});
const calendar = (groupResults: unknown = simulate(), knockoutResults: unknown = []) =>
  projectTodayCupCalendar(schedule, evidence, supplement, groupResults, knockoutResults);
type CalendarFixture = ReturnType<typeof calendar>["fixtures"][number];

function knockoutResult(fixture: CalendarFixture, homeWins: boolean) {
  return {
    fixtureId: fixture.id,
    homeNbaTeamId: fixture.homeNbaTeamId,
    awayNbaTeamId: fixture.awayNbaTeamId,
    homeScore: homeWins ? 111 : 96,
    awayScore: homeWins ? 96 : 111,
  };
}

function fixturesFor(stage: CalendarFixture["stage"], rows: CalendarFixture[]) {
  return rows.filter((fixture) => fixture.stage === stage);
}

const sides = (rows: CalendarFixture[]) =>
  rows.map(({ homeNbaTeamId, awayNbaTeamId }) => [homeNbaTeamId, awayNbaTeamId]);
const pairKey = (home: number, away: number) => `${Math.min(home, away)}:${Math.max(home, away)}`;

it("emits no calendar before complete groups and withholds seeding when a draw is required", () => {
  expect(calendar([])).toEqual({ status: "awaiting-groups", fixtures: [] });
  const tiedPriorSeason = structuredClone(supplement);
  const det = tiedPriorSeason.priorSeason.teams.find(({ nbaTeamId }) => nbaTeamId === 1610612765);
  if (!det) throw new Error("Missing DET in test supplement");
  Object.assign(det, { wins: 56, losses: 26 });
  expect(
    projectTodayCupCalendar(
      schedule,
      evidence,
      tiedPriorSeason,
      simulate(score("0022600046", 125, 117)),
      []
    )
  ).toEqual({
    status: "draw-required",
    fixtures: [],
    ties: [{ stage: "seeding", conference: "East", nbaTeamIds: [1610612738, 1610612765] }],
  });
});

it("seeds group winners above wild cards and generates only the first 26 conditional games", () => {
  const result = calendar();
  expect(result.status).toBe("awaiting-quarterfinals");
  expect(result.fixtures).toHaveLength(26);
  const quarters = fixturesFor("quarterfinal", result.fixtures);
  expect(sides(quarters)).toEqual([
    [1610612748, 1610612764],
    [1610612765, 1610612738],
    [1610612750, 1610612760],
    [1610612744, 1610612743],
  ]);
  expect(quarters.map(({ date }) => date)).toEqual([
    "2026-12-04",
    "2026-12-05",
    "2026-12-04",
    "2026-12-05",
  ]);
  const games = schedule.payload.leagueSchedule.gameDates.flatMap(({ games }) => games);
  expect(result.fixtures.every(({ id }) => !games.some(({ gameId }) => gameId === id))).toBe(true);
  expect(
    result.fixtures.every(
      ({ tipSource, competitionPhase }) =>
        tipSource === "simulated" && competitionPhase === "regular_season"
    )
  ).toBe(true);
  expect(quarters.map(({ tipAt }) => tipAt)).toEqual([
    "2026-12-05T00:30:00.000Z",
    "2026-12-06T00:30:00.000Z",
    "2026-12-05T00:30:00.000Z",
    "2026-12-06T03:00:00.000Z",
  ]);
  expect(calendar(simulate().toReversed())).toEqual(result);
});

it("schedules 22 off-night games with two rounds, balanced venues and distinct cross-conference teams", () => {
  const { fixtures } = calendar();
  const games = fixturesFor("non-qualifier", fixtures);
  const east = new Set([
    1610612737, 1610612738, 1610612739, 1610612741, 1610612748, 1610612749, 1610612751, 1610612752,
    1610612753, 1610612754, 1610612755, 1610612761, 1610612764, 1610612765, 1610612766,
  ]);
  const qualified = new Set(sides(fixturesFor("quarterfinal", fixtures)).flat());
  const home = games.map((fixture) => fixture.homeNbaTeamId);
  const away = games.map((fixture) => fixture.awayNbaTeamId);
  expect(new Set(home).size).toBe(22);
  expect(home.toSorted()).toEqual(away.toSorted());
  expect(home.some((team) => qualified.has(team))).toBe(false);
  expect(new Set(sides(games).map(([a, b]) => pairKey(a, b))).size).toBe(22);
  const cross = games.filter(
    ({ homeNbaTeamId, awayNbaTeamId }) => east.has(homeNbaTeamId) !== east.has(awayNbaTeamId)
  );
  expect(cross).toHaveLength(2);
  expect(new Set(sides(cross).flat()).size).toBe(4);
  const baseMeetings = new Map<string, number>();
  for (const game of schedule.payload.leagueSchedule.gameDates.flatMap(({ games }) => games)) {
    if (game.gameId < "0022600001" || game.gameId > "0022601200") continue;
    const key = pairKey(game.homeTeam.teamId, game.awayTeam.teamId);
    baseMeetings.set(key, (baseMeetings.get(key) ?? 0) + 1);
  }
  const withinConference = games.filter((fixture) => !cross.includes(fixture));
  expect(sides(withinConference).map(([a, b]) => baseMeetings.get(pairKey(a, b)))).toEqual(
    Array(20).fill(3)
  );
  for (const date of ["2026-12-06", "2026-12-10"]) {
    const round = games.filter((fixture) => fixture.date === date);
    expect(round).toHaveLength(11);
    expect(new Set(sides(round).flat()).size).toBe(22);
    expect(cross.filter((fixture) => fixture.date === date)).toHaveLength(1);
  }
});

it("uses simulated upsets for the semifinal and loser games, then schedules a separate neutral final", () => {
  const { fixtures: first } = calendar();
  const quarters = fixturesFor("quarterfinal", first);
  const quarterResults = quarters.map((fixture, index) => knockoutResult(fixture, index === 2));
  expect(calendar(simulate(), quarterResults.slice(1)).fixtures).toEqual(first);
  const next = calendar(simulate(), quarterResults.toReversed());
  expect(next.status).toBe("awaiting-semifinals");
  const semis = fixturesFor("semifinal", next.fixtures);
  expect(sides(semis)).toEqual([
    [1610612738, 1610612764],
    [1610612750, 1610612743],
  ]);
  const loserGames = fixturesFor("quarterfinal-loser", next.fixtures);
  expect(sides(loserGames)).toEqual([
    [1610612748, 1610612765],
    [1610612744, 1610612760],
  ]);
  expect(loserGames.every(({ date }) => date === "2026-12-07")).toBe(true);
  expect(semis.every(({ date }) => date === "2026-12-08")).toBe(true);

  const semiResults = semis.map((fixture) => knockoutResult(fixture, false));
  expect(
    fixturesFor("championship", calendar(simulate(), [...quarterResults, semiResults[0]]).fixtures)
  ).toEqual([]);
  const complete = calendar(simulate(), [...quarterResults, ...semiResults]);
  expect(complete.status).toBe("complete");
  const final = fixturesFor("championship", complete.fixtures);
  expect(sides(final)).toEqual([[1610612764, 1610612743]]);
  expect(final[0]).toMatchObject({
    date: "2026-12-11",
    competitionPhase: "cup_final",
    neutralSite: "Hinkle Fieldhouse",
    tipAt: "2026-12-12T01:00:00.000Z",
    tipSource: "pinned-schedule",
  });
  const base = schedule.payload.leagueSchedule.gameDates
    .flatMap(({ games }) => games)
    .filter(({ gameId }) => gameId >= "0022600001" && gameId <= "0022601200");
  const generated = complete.fixtures.filter(
    ({ competitionPhase }) => competitionPhase === "regular_season"
  );
  expect(base).toHaveLength(1200);
  expect(generated).toHaveLength(30);
  const appearances = new Map<number, number>();
  for (const game of [
    ...base.map(({ homeTeam, awayTeam }) => [homeTeam.teamId, awayTeam.teamId]),
    ...sides(generated),
  ]) {
    for (const team of game) appearances.set(team, (appearances.get(team) ?? 0) + 1);
  }
  expect(appearances.size).toBe(30);
  expect([...new Set(appearances.values())]).toEqual([82]);
  expect(new Set(complete.fixtures.map(({ id }) => id)).size).toBe(31);

  const withRealKnockoutOutcomes = structuredClone(schedule);
  for (const game of withRealKnockoutOutcomes.payload.leagueSchedule.gameDates.flatMap(
    ({ games }) => games
  )) {
    if (!["Quarterfinal", "Semifinal", "Championship"].includes(game.gameSubLabel)) continue;
    Object.assign(game.homeTeam, { teamId: 1610612755, score: 91 });
    Object.assign(game.awayTeam, { teamId: 1610612747, score: 115 });
  }
  expect(
    projectTodayCupCalendar(withRealKnockoutOutcomes, evidence, supplement, simulate(), [
      ...quarterResults,
      ...semiResults,
    ])
  ).toEqual(complete);
});

it("rejects scores for a different pairing, duplicate scores, and results before fixtures are determined", () => {
  const fixture = fixturesFor("quarterfinal", calendar().fixtures)[0];
  const result = knockoutResult(fixture, true);
  expect(() => calendar(simulate(), [{ ...result, fixtureId: "0022601201" }])).toThrow(
    /Unknown or unresolved/
  );
  expect(() => calendar(simulate(), [{ ...result, awayNbaTeamId: 1610612738 }])).toThrow(
    /Invalid Cup result/
  );
  expect(() => calendar(simulate(), [result, result])).toThrow(/Duplicate/);
  expect(() => calendar(simulate(), [{ ...result, awayScore: result.homeScore }])).toThrow(
    /Invalid Cup result/
  );
  expect(() => calendar([], [result])).toThrow(/Unknown or unresolved/);
});

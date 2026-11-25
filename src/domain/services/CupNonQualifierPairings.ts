type Pair = readonly [number, number];

// Rounded arena coordinates from the existing 2026 simulator calendar policy.
const venues: Record<number, Pair> = {
  37: [34, -84],
  38: [42, -71],
  39: [41, -82],
  40: [30, -90],
  41: [42, -88],
  42: [33, -97],
  43: [40, -105],
  44: [38, -122],
  45: [30, -95],
  46: [34, -118],
  47: [34, -118],
  48: [26, -80],
  49: [43, -88],
  50: [45, -93],
  51: [41, -74],
  52: [41, -74],
  53: [29, -81],
  54: [40, -86],
  55: [40, -75],
  56: [33, -112],
  57: [46, -123],
  58: [39, -121],
  59: [29, -98],
  60: [35, -98],
  61: [44, -79],
  62: [41, -112],
  63: [35, -90],
  64: [39, -77],
  65: [42, -83],
  66: [35, -81],
};

export function cupVenue(nbaTeamId: number) {
  const venue = venues[nbaTeamId - 1610612700];
  if (!venue) throw new Error(`Unknown Cup venue for NBA team ${nbaTeamId}`);
  return venue;
}

export function cupPairKey(a: number, b: number) {
  return `${Math.min(a, b)}:${Math.max(a, b)}`;
}

function matchings(teams: readonly number[], baseMeetings: ReadonlyMap<string, number>) {
  const options: { pairs: Pair[]; keys: Set<string>; cost: number }[] = [];
  function visit([first, ...rest]: readonly number[], pairs: Pair[], cost: number) {
    if (first === undefined) {
      options.push({ pairs, keys: new Set(pairs.map(([a, b]) => cupPairKey(a, b))), cost });
      return;
    }
    for (const other of rest) {
      const meetings = baseMeetings.get(cupPairKey(first, other));
      const penalty = meetings === 3 ? 0 : meetings === 4 ? 2 : 1;
      visit(
        rest.filter((team) => team !== other),
        [...pairs, [first, other]],
        cost + penalty
      );
    }
  }
  visit(
    [...teams].sort((a, b) => a - b),
    [],
    0
  );
  return options.sort((a, b) => a.cost - b.cost);
}

function matchBothRounds(
  teams: readonly number[],
  excluded: Pair,
  baseMeetings: ReadonlyMap<string, number>
) {
  const first = matchings(
    teams.filter((team) => team !== excluded[0]),
    baseMeetings
  );
  const second = matchings(
    teams.filter((team) => team !== excluded[1]),
    baseMeetings
  );
  let best: { rounds: [Pair[], Pair[]]; cost: number } | undefined;
  for (const a of first) {
    if (best && a.cost + second[0].cost >= best.cost) break;
    const b = second.find(({ keys }) => a.pairs.every(([x, y]) => !keys.has(cupPairKey(x, y))));
    if (b && (!best || a.cost + b.cost < best.cost)) {
      best = { rounds: [a.pairs, b.pairs], cost: a.cost + b.cost };
    }
  }
  if (!best) throw new Error("Could not assign both NBA Cup off-night rounds");
  return best.rounds;
}

/** Simulation policy, not the NBA's undisclosed off-night formula. */
export function pairCupNonQualifiers(
  east: readonly number[],
  west: readonly number[],
  baseMeetings: ReadonlyMap<string, number>
) {
  const candidates = east.slice(-4).flatMap((e, i) =>
    west.slice(-4).map((w, j) => {
      const [latE, lonE] = cupVenue(e);
      const [latW, lonW] = cupVenue(w);
      return { e, w, bottom: i + j, cost: (latE - latW) ** 2 + 0.55 * (lonE - lonW) ** 2 };
    })
  );
  const [cross] = candidates
    .flatMap((a) => candidates.flatMap((b) => (a.e !== b.e && a.w !== b.w ? [{ a, b }] : [])))
    .sort(
      (x, y) =>
        x.a.cost + x.b.cost - y.a.cost - y.b.cost ||
        y.a.bottom + y.b.bottom - x.a.bottom - x.b.bottom
    );
  if (!cross) throw new Error("Could not assign both NBA Cup interconference games");
  const { a, b } = cross;
  const [eastFirst, eastSecond] = matchBothRounds(east, [a.e, b.e], baseMeetings);
  const [westFirst, westSecond] = matchBothRounds(west, [a.w, b.w], baseMeetings);

  const rounds: [Pair[], Pair[]] = [
    [[a.e, a.w], ...eastFirst, ...westFirst],
    [[b.e, b.w], ...eastSecond, ...westSecond],
  ];
  const opponents = rounds.map(
    (pairs) =>
      new Map(
        pairs.flatMap(([x, y]): [number, number][] => [
          [x, y],
          [y, x],
        ])
      )
  );
  const assigned: { round: number; home: number; away: number }[] = [];
  const seen = new Set<number>();
  // Orient the alternating cycles so each team hosts once and travels once.
  for (const start of [...east, ...west].sort((x, y) => x - y)) {
    let home = start;
    let round = 0;
    while (!seen.has(home)) {
      seen.add(home);
      const away = opponents[round].get(home);
      if (away === undefined) throw new Error(`Missing off-night opponent for NBA team ${home}`);
      assigned.push({ round, home, away });
      home = away;
      round = 1 - round;
    }
  }
  return assigned.sort((x, y) => x.round - y.round || x.home - y.home);
}

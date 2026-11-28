import { createHash } from "node:crypto";
import { z } from "zod";
import { prepareRealSchedule } from "@/application/games/prepareRealSchedule";
import {
  type CupGroupLabel,
  type CupScore,
  conferences,
  qualifyCup,
  rankCupConference,
} from "@/domain/services/CupQualification";
import { auditTodayCatalogBindings } from "@/infrastructure/playerIdentity/todaySnapshotIdentityBindings";
import { parseNbaScheduleCapture } from "@/infrastructure/schedule/nbaScheduleSource";

export const DECEMBER_TODAY_CUTOFF = "2026-12-01T05:00:00Z";
export const decemberEvidenceSections = [
  "roster",
  "movements",
  "finance",
  "schedule",
  "results",
  "standings",
  "cup",
] as const;

const season = "2026-27";
const november = "2026-11-01T04:00:00Z";
const cutoff = Date.parse(DECEMBER_TODAY_CUTOFF);
const root = `data/real-scenarios/${season}`;
const instant = z.iso.datetime({ offset: true });
const id = z.int().positive();
const score = z.int().nonnegative();
const amount = score.nullable();
const url = z.url({ protocol: /^https?$/ });
const digest = (bytes: Uint8Array) => createHash("sha256").update(bytes).digest("hex");
const decode = (bytes: Uint8Array): unknown =>
  JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
const coverage = {
  asOf: z.literal(DECEMBER_TODAY_CUTOFF),
  sources: z
    .array(
      z.strictObject({
        url,
        observedAt: instant,
        file: z.string().regex(/^[a-zA-Z0-9][a-zA-Z0-9._-]*$/),
        sha256: z.string().regex(/^[a-f0-9]{64}$/),
      })
    )
    .min(1),
};
const side = z.strictObject({
  nbaTeamId: id,
  rosterClass: z.enum(["standard", "two-way", "hardship"]),
});
const nbaPerson = { nbaPersonId: id };
const conference = z.enum(["East", "West"]);
const abbreviation = z.string().regex(/^[A-Z]{3}$/);
const fixture = z.strictObject({
  sourceGameId: z.string().regex(/^00226\d{5}$/),
  scheduledAt: instant,
  homeNbaTeamId: id,
  awayNbaTeamId: id,
  cupStage: z.enum(["group", "quarterfinal"]).nullable(),
  assignmentKnownAt: instant.nullable(),
});
const regulation = z.strictObject({ homeRegulation: score, awayRegulation: score });
const proof = { sourceGameId: fixture.shape.sourceGameId, observedAt: instant, sourceUrl: url };
const records = z.array(z.strictObject({ nbaTeamId: id, wins: score, losses: score })).length(30);
const evidenceSchema = z.strictObject({
  cutoffAt: z.literal(DECEMBER_TODAY_CUTOFF),
  season: z.literal(season),
  schemaVersion: z.literal(1),
  roster: z.strictObject({
    ...coverage,
    teams: z.array(z.strictObject({ nbaTeamId: id, abbreviation, conference })).length(30),
    players: z.array(side.extend(nbaPerson)).min(30),
  }),
  movements: z.strictObject({
    ...coverage,
    from: z.literal(november),
    rows: z.array(
      z.strictObject({
        ...nbaPerson,
        effectiveAt: instant,
        before: side.nullable(),
        after: side.nullable(),
      })
    ),
  }),
  finance: z.strictObject({
    ...coverage,
    active: z.array(
      z.strictObject({
        ...nbaPerson,
        baseSalaryUsd: amount,
        capChargeUsd: amount,
        guaranteedUsd: amount,
      })
    ),
    retained: z.array(z.strictObject({ nbaTeamId: id, amountUsd: amount })).length(30),
  }),
  schedule: z.strictObject({ ...coverage, fixtures: z.array(fixture).length(1226) }),
  results: z.strictObject({
    ...coverage,
    games: z.array(
      z.discriminatedUnion("status", [
        z.strictObject({ ...proof, status: z.literal("NotFinal") }),
        z.strictObject({
          ...proof,
          status: z.literal("Final"),
          completedAt: instant.nullable(),
          homeScore: score,
          awayScore: score,
          regulation: regulation.nullable(),
        }),
      ])
    ),
  }),
  standings: z.strictObject({
    ...coverage,
    teams: z.array(records.element.extend({ conferenceRank: id.max(15) })).length(30),
  }),
  cup: z.strictObject({
    ...coverage,
    quarterfinals: z.array(fixture).length(4),
    championship: z.strictObject({ sourceGameId: z.literal("0062600001"), scheduledAt: instant }),
  }),
});
type Evidence = z.infer<typeof evidenceSchema>;
type Reader = (path: string) => Uint8Array;

function pinned(read: Reader, path: string, sha256: string) {
  const bytes = read(`${root}/${path}`);
  if (digest(bytes) !== sha256) throw new Error(`Historical evidence digest mismatch: ${path}`);
  return decode(bytes);
}

function historicalInputs(read: Reader) {
  const raw = pinned(
    read,
    "2026-11-17/stats-schedule.json",
    "a2d48a5467cb6446cf7c48db36017a52c0eeabb6e44d7bdf50069b4f47e02ec5"
  );
  const inventory = parseNbaScheduleCapture(raw, season).games;
  const { gameDates } = z
    .object({
      payload: z.object({
        leagueSchedule: z.object({
          gameDates: z.array(
            z.object({
              games: z.array(z.object({ gameId: z.string(), gameSubLabel: z.string() })),
            })
          ),
        }),
      }),
    })
    .parse(raw).payload.leagueSchedule;
  const groupLabels = z.enum([
    "East Group A",
    "East Group B",
    "East Group C",
    "West Group A",
    "West Group B",
    "West Group C",
  ]);
  const labels = new Map(
    gameDates.flatMap(({ games }) => games.map((g) => [g.gameId, g.gameSubLabel]))
  );
  const groups = new Map<CupGroupLabel, typeof inventory>();
  for (const game of inventory) {
    if (game.cupStage !== "group") continue;
    const label = groupLabels.parse(labels.get(game.sourceGameId));
    const group = groups.get(label) ?? [];
    group.push(game);
    groups.set(label, group);
  }
  const prior = z
    .object({ priorSeason: z.object({ teams: records }) })
    .parse(
      pinned(
        read,
        "2026-11-01/cup-tiebreakers.json",
        "010eecc43fa92a0ea4a7b4968827b058ae1024405a60f9155f1cc4c9bde54269"
      )
    );
  const roster = z
    .object({
      teamEvidence: z.record(abbreviation, z.object({ nbaTeamId: id })),
      playersByNbaPersonId: z.record(
        z.string(),
        z.object({ team: abbreviation, rosterClass: side.shape.rosterClass })
      ),
    })
    .parse(
      pinned(
        read,
        "2026-11-01/roster-candidate.json",
        "26fea5988436d341e7c95e8d7c630618f38d4925b98a9eddb2032016ce47a878"
      )
    );
  return { inventory, groups, prior: prior.priorSeason.teams, roster };
}

function indexed<T, K>(rows: readonly T[], key: (row: T) => K, label: string) {
  const byId = new Map(rows.map((row) => [key(row), row]));
  if (byId.size !== rows.length) throw new Error(`Duplicate IDs: ${label}`);
  return byId;
}

const byGameId = (a: { sourceGameId: string }, b: { sourceGameId: string }) =>
  a.sourceGameId < b.sourceGameId ? -1 : a.sourceGameId === b.sourceGameId ? 0 : 1;
const byTeam = (a: { nbaTeamId: number }, b: { nbaTeamId: number }) => a.nbaTeamId - b.nbaTeamId;
const byPlayer = (a: { nbaPersonId: number }, b: { nbaPersonId: number }) =>
  a.nbaPersonId - b.nbaPersonId;

function reconcileRoster(
  evidence: Evidence,
  first: ReturnType<typeof historicalInputs>,
  catalog: unknown
) {
  const teams = evidence.roster.teams.sort(byTeam);
  const players = evidence.roster.players.sort(byPlayer);
  const expectedConference = new Map<number, "East" | "West">();
  for (const [group, games] of first.groups) {
    for (const game of games) {
      const value = group.startsWith("East") ? "East" : "West";
      expectedConference.set(game.homeNbaTeamId, value);
      expectedConference.set(game.awayNbaTeamId, value);
    }
  }
  const local = z
    .object({
      teams: z.array(z.object({ nba_id: id, conference })),
    })
    .safeParse(catalog);
  if (!local.success) throw new Error("Local catalog team conference is missing or invalid");
  const localTeam = new Map(local.data.teams.map((team) => [team.nba_id, team.conference]));
  indexed(teams, (row) => row.nbaTeamId, "roster team identity");
  indexed(teams, (row) => row.abbreviation, "roster team abbreviation");
  indexed(players, (row) => row.nbaPersonId, "roster player identity");
  if (
    teams.filter((t) => t.conference === "East").length !== 15 ||
    teams.some(
      (t) =>
        t.conference !== expectedConference.get(t.nbaTeamId) ||
        t.conference !== localTeam.get(t.nbaTeamId) ||
        first.roster.teamEvidence[t.abbreviation]?.nbaTeamId !== t.nbaTeamId
    )
  )
    throw new Error("Team identity or conference mismatch (expected 15 East / 15 West by NBA ID)");

  const audit = auditTodayCatalogBindings(
    teams.map(({ nbaTeamId: nbaId, abbreviation }) => ({ nbaId, abbreviation })),
    players.map((p) => p.nbaPersonId),
    catalog
  );
  if (audit.status !== "bound") {
    throw new Error(`Incomplete identity bindings: ${JSON.stringify(audit.blockers)}`);
  }

  const roster = new Map(
    Object.entries(first.roster.playersByNbaPersonId).map(([id, row]) => [
      Number(id),
      { nbaTeamId: first.roster.teamEvidence[row.team].nbaTeamId, rosterClass: row.rosterClass },
    ])
  );
  const same = (a: z.infer<typeof side> | null, b: z.infer<typeof side> | null) =>
    a?.nbaTeamId === b?.nbaTeamId && a?.rosterClass === b?.rosterClass;
  let last = Date.parse(november);
  for (const move of evidence.movements.rows) {
    const time = Date.parse(move.effectiveAt);
    if (
      time <= Date.parse(november) ||
      time < last ||
      time > cutoff ||
      !same(roster.get(move.nbaPersonId) ?? null, move.before) ||
      same(move.before, move.after) ||
      [move.before, move.after].some((row) => row && !audit.bindings.teams.has(row.nbaTeamId))
    )
      throw new Error(`Invalid movement chain for NBA player ${move.nbaPersonId}`);
    if (move.after) roster.set(move.nbaPersonId, move.after);
    else roster.delete(move.nbaPersonId);
    last = time;
  }
  if (
    players.length !== roster.size ||
    players.some((p) => !same(p, roster.get(p.nbaPersonId) ?? null)) ||
    new Set(players.map((p) => p.nbaTeamId)).size !== 30
  )
    throw new Error(
      "December rosters do not reconcile with the movement evidence for all 30 teams"
    );
  return { teams, players, bindings: audit.bindings.teams };
}

function projectCalendar(
  evidence: Evidence,
  first: ReturnType<typeof historicalInputs>,
  bindings: Map<number, string>
) {
  const fixtures = indexed(
    evidence.schedule.fixtures.sort(byGameId),
    (g) => g.sourceGameId,
    "calendar"
  );
  const baseIds = new Set<string>();
  for (const old of first.inventory) {
    if (old.competitionPhase !== "regular_season" || old.unassigned || !old.scheduledAt) continue;
    baseIds.add(old.sourceGameId);
    const game = fixtures.get(old.sourceGameId);
    if (
      !game ||
      game.homeNbaTeamId !== old.homeNbaTeamId ||
      game.awayNbaTeamId !== old.awayNbaTeamId ||
      game.cupStage !== old.cupStage
    )
      throw new Error(`Base calendar mismatch: ${old.sourceGameId}`);
  }
  const extras = [...fixtures.values()].filter((g) => !baseIds.has(g.sourceGameId));
  if (
    extras.length !== 26 ||
    extras.some(
      (g) =>
        g.cupStage === "group" ||
        !g.assignmentKnownAt ||
        Date.parse(g.assignmentKnownAt) > cutoff ||
        Date.parse(g.scheduledAt) < cutoff
    )
  )
    throw new Error("Calendar must contain the 26 December slots assigned by the cutoff");

  const results = indexed(evidence.results.games, (g) => g.sourceGameId, "results");
  const usedResults = new Set<string>();
  const cupScores = new Map<string, CupScore>();
  const empty = { completedAt: null, homeScore: null, awayScore: null };
  const games = [...fixtures.values()].map((g) => {
    const homeTeamId = bindings.get(g.homeNbaTeamId);
    const awayTeamId = bindings.get(g.awayNbaTeamId);
    if (!homeTeamId || !awayTeamId || homeTeamId === awayTeamId)
      throw new Error(`Invalid calendar opponents: ${g.sourceGameId}`);
    const source = {
      sourceGameId: g.sourceGameId,
      competitionPhase: "regular_season",
      scheduledAt: g.scheduledAt,
      homeTeamId,
      awayTeamId,
    } as const;
    const tip = Date.parse(g.scheduledAt);
    if (tip >= cutoff) return { ...source, ...empty };
    const result = results.get(g.sourceGameId);
    if (!result) throw new Error(`Missing cutoff result status: ${g.sourceGameId}`);
    usedResults.add(g.sourceGameId);
    const observedAt = Date.parse(result.observedAt);
    if (
      observedAt < tip ||
      !evidence.results.sources.some(
        (s) => s.url === result.sourceUrl && Date.parse(s.observedAt) >= observedAt
      )
    )
      throw new Error(`Invalid result source or observation: ${g.sourceGameId}`);
    if (result.status === "NotFinal") {
      if (
        observedAt < cutoff ||
        !evidence.results.sources.some(
          (s) => s.url === result.sourceUrl && Date.parse(s.observedAt) === observedAt
        )
      )
        throw new Error(`Missing cutoff result status: ${g.sourceGameId}`);
      return { ...source, ...empty };
    }
    if (g.cupStage !== "group" && result.regulation !== null)
      throw new Error(`Unexpected Cup regulation scores: ${g.sourceGameId}`);
    const completedAt = result.completedAt === null ? null : Date.parse(result.completedAt);
    const end = completedAt ?? observedAt;
    if (end < tip || end > observedAt || result.homeScore === result.awayScore)
      throw new Error(`Invalid Final evidence: ${g.sourceGameId}`);
    if (end >= cutoff) {
      if (completedAt === null)
        throw new Error(`Final is not demonstrated strictly before the cutoff: ${g.sourceGameId}`);
      return { ...source, ...empty };
    }
    if (
      completedAt === null &&
      !evidence.results.sources.some(
        (s) => s.url === result.sourceUrl && Date.parse(s.observedAt) === observedAt
      )
    )
      throw new Error(`Final is missing its matching pre-cutoff capture: ${g.sourceGameId}`);
    const { homeScore, awayScore } = result;
    if (g.cupStage === "group") {
      const r = result.regulation;
      if (
        !r ||
        r.homeRegulation > homeScore ||
        r.awayRegulation > awayScore ||
        (r.homeRegulation !== r.awayRegulation &&
          (r.homeRegulation !== homeScore || r.awayRegulation !== awayScore))
      )
        throw new Error(`Missing or invalid Cup regulation scoring: ${g.sourceGameId}`);
      cupScores.set(g.sourceGameId, { ...r, homeScore, awayScore });
    }
    return {
      ...source,
      completedAt: result.completedAt,
      ...(completedAt === null ? { finalObservedAt: result.observedAt } : {}),
      homeScore,
      awayScore,
    };
  });
  if (usedResults.size !== results.size)
    throw new Error("Results contain fixtures outside the pre-cutoff calendar");
  const projection = prepareRealSchedule(
    {
      version: "nba-today-2026-12-01-offline",
      seasonYear: 2026,
      cutoffAt: DECEMBER_TODAY_CUTOFF,
      observedAt: evidence.results.sources.reduce(
        (latest, s) => (Date.parse(s.observedAt) > Date.parse(latest) ? s.observedAt : latest),
        DECEMBER_TODAY_CUTOFF
      ),
      sourceUrl: evidence.schedule.sources[0].url,
      teamIds: [...bindings.values()],
      games,
    },
    2026,
    new Date(cutoff)
  );
  const standings = evidence.standings.teams.sort(byTeam);
  const official = indexed(standings, (r) => bindings.get(r.nbaTeamId), "standings");
  if (
    projection.standings.some(({ teamId, wins, losses }) => {
      const p = official.get(teamId);
      return wins !== p?.wins || losses !== p?.losses;
    })
  )
    throw new Error("Official standings do not match the cutoff results");
  for (const conference of ["East", "West"]) {
    const ordered = standings
      .filter(
        (r) =>
          evidence.roster.teams.find((t) => t.nbaTeamId === r.nbaTeamId)?.conference === conference
      )
      .sort((a, b) => a.conferenceRank - b.conferenceRank);
    if (
      ordered.some((row, index) => {
        const previous = ordered[index - 1];
        return (
          row.conferenceRank !== index + 1 ||
          (previous &&
            row.wins * (previous.wins + previous.losses || 1) >
              previous.wins * (row.wins + row.losses || 1))
        );
      })
    )
      throw new Error(`Invalid cutoff standings order in the ${conference}`);
  }
  return { fixtures: [...fixtures.values()], extras, projection, standings, cupScores };
}

function verifyCup(
  evidence: Evidence,
  first: ReturnType<typeof historicalInputs>,
  calendar: ReturnType<typeof projectCalendar>
) {
  const groups = [...first.groups].map(([group, fixtures]) => ({
    group,
    games: fixtures.map((game) => ({ ...game, result: calendar.cupScores.get(game.sourceGameId) })),
  }));
  const priorWins = new Map(first.prior.map((r) => [r.nbaTeamId, r.wins]));
  const cup = qualifyCup(groups, priorWins);
  if (calendar.cupScores.size !== 60 || cup.qualification.status !== "qualified")
    throw new Error("Cup groups or qualification cannot be verified from cutoff evidence");
  const { qualifiers } = cup.qualification;
  const qualified = new Set(qualifiers.map((q) => q.nbaTeamId));
  const matchups = new Map<number, number>();
  for (const conference of conferences) {
    const ranks = rankCupConference(
      cup.groups.filter((g) => g.group.startsWith(conference)).map((g) => g.ranks[0][0]),
      priorWins
    );
    const wildCard = qualifiers.find(
      (q) => q.group.startsWith(conference) && q.via === "wild-card"
    );
    if (!wildCard || ranks.length !== 3)
      throw new Error(`Cup seeding is unresolved in the ${conference}`);
    const [first, second, third] = ranks.flat();
    matchups.set(first.nbaTeamId, wildCard.nbaTeamId);
    matchups.set(second.nbaTeamId, third.nbaTeamId);
  }

  // The published Cup windows are December 2026 Eastern dates (EST, UTC−05:00).
  const onEasternDay = (time: string, days: number[]) => {
    const tip = Date.parse(time);
    return days.some(
      (day) => tip >= Date.UTC(2026, 11, day, 5) && tip < Date.UTC(2026, 11, day + 1, 5)
    );
  };
  const reserved = new Map(
    first.inventory
      .filter((g) => g.cupStage === "quarterfinal" || g.cupStage === "semifinal")
      .map((g) => [g.sourceGameId, g.cupStage])
  );
  for (const g of calendar.extras) {
    const round = reserved.get(g.sourceGameId);
    if (g.cupStage === "quarterfinal" ? round !== "quarterfinal" : round !== undefined)
      throw new Error(`Invalid or reserved Cup game ID: ${g.sourceGameId}`);
    const days = g.cupStage === "quarterfinal" ? [4, 5] : [6, 7, 9, 10];
    if (!onEasternDay(g.scheduledAt, days))
      throw new Error(`Outside the Cup ${g.cupStage ?? "off-night"} window: ${g.sourceGameId}`);
  }

  const quarterfinals = evidence.cup.quarterfinals.sort(byGameId);
  const official = indexed(quarterfinals, (g) => g.sourceGameId, "Cup quarterfinals");
  for (const g of calendar.extras.filter((row) => row.cupStage === "quarterfinal")) {
    const confirmed = official.get(g.sourceGameId);
    if (matchups.get(g.homeNbaTeamId) !== g.awayNbaTeamId)
      throw new Error(`Cup quarterfinal seeded matchups or hosts disagree: ${g.sourceGameId}`);
    if (JSON.stringify(g) !== JSON.stringify(confirmed))
      throw new Error(
        `Cup quarterfinals do not match qualification and published fixtures: ${g.sourceGameId}`
      );
    matchups.delete(g.homeNbaTeamId);
  }
  const offNights = calendar.extras.filter((row) => row.cupStage === null);
  if (
    matchups.size !== 0 ||
    offNights.length !== 22 ||
    offNights.some((g) => qualified.has(g.homeNbaTeamId) || qualified.has(g.awayNbaTeamId)) ||
    new Set(offNights.map((g) => g.homeNbaTeamId)).size !== 22 ||
    new Set(offNights.map((g) => g.awayNbaTeamId)).size !== 22
  )
    throw new Error("Cup assigned games do not match the cutoff format");
  const championship = first.inventory.find((g) => g.cupStage === "championship");
  if (
    !championship?.scheduledAt ||
    championship.sourceGameId !== evidence.cup.championship.sourceGameId ||
    Date.parse(championship.scheduledAt) !== Date.parse(evidence.cup.championship.scheduledAt)
  )
    throw new Error("Championship slot does not match the published date and tip");
  return {
    ...cup,
    quarterfinals,
    championship: evidence.cup.championship,
    pendingRegularSeasonGames: 4,
  };
}

export function buildDecemberTodaySnapshot(
  bytes: Uint8Array,
  catalog: () => unknown,
  read: Reader,
  readCapture: Reader
) {
  const raw = z.record(z.string(), z.unknown()).parse(decode(bytes));
  const missing = decemberEvidenceSections.filter((section) => raw[section] == null);
  const errors =
    raw.cutoffAt === DECEMBER_TODAY_CUTOFF ? [] : ["December evidence cutoffAt mismatch"];
  if (missing.length || errors.length) return { snapshot: null, missing, errors };
  const parsed = evidenceSchema.safeParse(raw);
  if (!parsed.success)
    return {
      snapshot: null,
      missing,
      errors: parsed.error.issues.map(
        (issue) => `Invalid evidence: ${issue.path.join(".")} (${issue.code})`
      ),
    };
  const evidence = parsed.data;
  const checkedFiles = new Map<string, string | null>();
  for (const section of decemberEvidenceSections) {
    if (evidence[section].sources.every((s) => Date.parse(s.observedAt) < cutoff))
      errors.push(`Missing cutoff-reaching observation: ${section}`);
    for (const { file, sha256 } of evidence[section].sources) {
      if (!checkedFiles.has(file)) {
        try {
          checkedFiles.set(file, digest(readCapture(file)));
        } catch (error) {
          if (!(error instanceof Error && "code" in error && error.code === "ENOENT")) throw error;
          checkedFiles.set(file, null);
        }
      }
      const actual = checkedFiles.get(file);
      if (!actual) {
        if (!missing.includes(section)) missing.push(section);
        errors.push(`Missing ${section} capture: ${file}`);
      } else if (actual !== sha256) {
        errors.push(`Capture digest mismatch: ${section}/${file}`);
      }
    }
  }
  if (errors.length) return { snapshot: null, missing, errors };

  const first = historicalInputs(read);
  const { teams, players, bindings } = reconcileRoster(evidence, first, catalog());
  const calendar = projectCalendar(evidence, first, bindings);
  const cup = verifyCup(evidence, first, calendar);
  const active = evidence.finance.active.sort(byPlayer);
  const retained = evidence.finance.retained.sort(byTeam);
  if (
    active.length !== players.length ||
    players.some((p, i) => active[i].nbaPersonId !== p.nbaPersonId) ||
    teams.some((t, i) => retained[i].nbaTeamId !== t.nbaTeamId)
  )
    throw new Error("Financial evidence must explicitly cover every roster player and team");
  return {
    missing,
    errors,
    snapshot: {
      version: "nba-today-2026-12-01-offline",
      eligibility: "offline-only",
      cutoffAt: DECEMBER_TODAY_CUTOFF,
      evidenceSha256: digest(bytes),
      teams,
      roster: players,
      inventory: calendar.fixtures.map((g, i) => {
        const { homeTeamId: _home, awayTeamId: _away, ...state } = calendar.projection.games[i];
        return { ...g, ...state };
      }),
      standings: calendar.standings,
      cup,
      finance: { active, retained },
    },
  };
}

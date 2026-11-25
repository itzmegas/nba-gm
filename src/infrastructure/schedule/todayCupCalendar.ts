import { z } from "zod";
import {
  cupPairKey,
  cupVenue,
  pairCupNonQualifiers,
} from "@/domain/services/CupNonQualifierPairings";
import {
  type Conference,
  conferences,
  rankCupConference,
} from "@/domain/services/CupQualification";
import {
  projectTodayCupStandings,
  todayCupScheduleSchema,
  todayCupSupplementSchema,
} from "@/infrastructure/schedule/todayCupStandings";

type Stage = "quarterfinal" | "non-qualifier" | "semifinal" | "quarterfinal-loser" | "championship";
type Fixture = {
  id: string;
  stage: Stage;
  date: string;
  homeNbaTeamId: number;
  awayNbaTeamId: number;
  tipAt: string;
  tipSource: "simulated" | "pinned-schedule";
  competitionPhase: "regular_season" | "cup_final";
  neutralSite?: "Hinkle Fieldhouse";
};
type Standings = ReturnType<typeof projectTodayCupStandings>;
type QualificationDraw = Extract<
  Standings["qualification"],
  { status: "draw-required" }
>["ties"][number];
type Calendar =
  | {
      status: "draw-required";
      fixtures: Fixture[];
      ties: (
        | QualificationDraw
        | {
            stage: "seeding";
            conference: Conference;
            nbaTeamIds: number[];
          }
      )[];
    }
  | {
      status: "awaiting-groups" | "awaiting-quarterfinals" | "awaiting-semifinals" | "complete";
      fixtures: Fixture[];
    };

const knockoutSchema = z.array(
  z.strictObject({
    fixtureId: z.string().min(1),
    homeNbaTeamId: z.number().int().positive(),
    awayNbaTeamId: z.number().int().positive(),
    homeScore: z.number().int().nonnegative(),
    awayScore: z.number().int().nonnegative(),
  })
);

function fixture(
  id: string,
  stage: Stage,
  day: number,
  homeNbaTeamId: number,
  awayNbaTeamId: number
): Fixture {
  const late = cupVenue(homeNbaTeamId)[1] <= -102;
  // December in New York is UTC−05:00; the selected evening tips fall on the next UTC date.
  return {
    id: `cup-2026-${id}`,
    stage,
    date: `2026-12-${String(day).padStart(2, "0")}`,
    homeNbaTeamId,
    awayNbaTeamId,
    tipAt: new Date(Date.UTC(2026, 11, day + 1, late ? 3 : 0, late ? 0 : 30)).toISOString(),
    tipSource: "simulated",
    competitionPhase: "regular_season",
  };
}

function readCalendarBase(raw: unknown, nbaTeamIds: number[]) {
  const games = todayCupScheduleSchema
    .parse(raw)
    .payload.leagueSchedule.gameDates.flatMap(({ games }) => games);
  const base = games.filter(({ gameId }) => gameId >= "0022600001" && gameId <= "0022601200");
  const final = games.find(
    ({ gameId, gameSubLabel }) => gameId === "0062600001" && gameSubLabel === "Championship"
  );
  if (
    base.length !== 1200 ||
    new Set(base.map(({ gameId }) => gameId)).size !== 1200 ||
    !final ||
    !Number.isFinite(Date.parse(final.gameDateTimeUTC)) ||
    new Date(Date.parse(final.gameDateTimeUTC) - 5 * 60 * 60 * 1000).toISOString().slice(0, 10) !==
      "2026-12-11"
  ) {
    throw new Error("Expected the 1,200 NBA base fixtures and the December 11 Championship slot");
  }
  const appearances = new Map(nbaTeamIds.map((id) => [id, { home: 0, away: 0 }]));
  const meetings = new Map<string, number>();
  for (const { homeTeam, awayTeam } of base) {
    const home = appearances.get(homeTeam.teamId);
    const away = appearances.get(awayTeam.teamId);
    if (!home || !away || home === away) throw new Error("Invalid opponent in NBA base schedule");
    home.home++;
    away.away++;
    const key = cupPairKey(homeTeam.teamId, awayTeam.teamId);
    meetings.set(key, (meetings.get(key) ?? 0) + 1);
  }
  if ([...appearances.values()].some(({ home, away }) => home !== 40 || away !== 40)) {
    throw new Error("Expected 40 home and 40 away games per NBA team in the base schedule");
  }
  return { meetings, finalTip: new Date(final.gameDateTimeUTC).toISOString() };
}

/** Offline only. Simulated finals must name their generated fixture and its exact participants. */
export function projectTodayCupCalendar(
  rawSchedule: unknown,
  rawEvidence: unknown,
  rawSupplement: unknown,
  groupResults: unknown,
  rawKnockoutResults: unknown
): Calendar {
  const { groups, qualification } = projectTodayCupStandings(
    rawSchedule,
    rawEvidence,
    rawSupplement,
    groupResults
  );
  const results = new Map<string, z.infer<typeof knockoutSchema>[number]>();
  for (const result of knockoutSchema.parse(rawKnockoutResults)) {
    if (results.has(result.fixtureId)) throw new Error(`Duplicate Cup result: ${result.fixtureId}`);
    results.set(result.fixtureId, result);
  }
  const fixtures: Fixture[] = [];
  function finish(status: Calendar) {
    for (const id of results.keys())
      throw new Error(`Unknown or unresolved Cup knockout fixture: ${id}`);
    return status;
  }
  function outcome(game: Fixture) {
    const result = results.get(game.id);
    if (!result) return null;
    if (
      result.homeNbaTeamId !== game.homeNbaTeamId ||
      result.awayNbaTeamId !== game.awayNbaTeamId ||
      result.homeScore === result.awayScore
    ) {
      throw new Error(`Invalid Cup result: ${game.id}`);
    }
    results.delete(game.id);
    return result.homeScore > result.awayScore
      ? { winner: game.homeNbaTeamId, loser: game.awayNbaTeamId }
      : { winner: game.awayNbaTeamId, loser: game.homeNbaTeamId };
  }
  if (qualification.status === "incomplete") return finish({ status: "awaiting-groups", fixtures });
  if (qualification.status === "draw-required") return finish({ ...qualification, fixtures });

  const { priorSeason } = todayCupSupplementSchema.parse(rawSupplement);
  const priorWins = new Map(priorSeason.teams.map(({ nbaTeamId, wins }) => [nbaTeamId, wins]));
  const seedByTeam = new Map<number, number>();
  const nonQualifiers = new Map<Conference, number[]>();
  const ties: Extract<Calendar, { status: "draw-required" }>["ties"] = [];
  const { qualifiers } = qualification;
  const nbaTeamIds = groups.flatMap(({ ranks }) => ranks.flat().map(({ nbaTeamId }) => nbaTeamId));
  const { meetings, finalTip } = readCalendarBase(rawSchedule, nbaTeamIds);
  for (const conference of conferences) {
    const rows = groups
      .filter(({ group }) => group.startsWith(conference))
      .flatMap(({ ranks }) => ranks.flat());
    const winners = rows.filter(({ nbaTeamId }) =>
      qualifiers.some((team) => team.nbaTeamId === nbaTeamId && team.via === "group-winner")
    );
    const ranked = rankCupConference(winners, priorWins);
    let needsDraw = false;
    for (const tier of ranked) {
      if (tier.length < 2) continue;
      needsDraw = true;
      ties.push({
        stage: "seeding",
        conference,
        nbaTeamIds: tier.map(({ nbaTeamId }) => nbaTeamId).sort((a, b) => a - b),
      });
    }
    if (needsDraw) continue;
    const wildCard = qualifiers.find(
      ({ group, via }) => group.startsWith(conference) && via === "wild-card"
    );
    if (!wildCard) throw new Error(`Missing ${conference} wildcard`);
    const seeds = [...ranked.flat().map(({ nbaTeamId }) => nbaTeamId), wildCard.nbaTeamId];
    for (const [index, id] of seeds.entries()) seedByTeam.set(id, index + 1);
    // A stable ID only orders otherwise tied teams for the simulated travel heuristic, not for seeds.
    nonQualifiers.set(
      conference,
      rankCupConference(
        rows.filter(({ nbaTeamId }) => !seeds.includes(nbaTeamId)),
        priorWins
      ).flatMap((tier) => tier.map(({ nbaTeamId }) => nbaTeamId).sort((a, b) => a - b))
    );
    const key = conference.toLowerCase();
    fixtures.push(
      fixture(`qf-${key}-1`, "quarterfinal", 4, seeds[0], seeds[3]),
      fixture(`qf-${key}-2`, "quarterfinal", 5, seeds[1], seeds[2])
    );
  }
  if (ties.length > 0) return finish({ status: "draw-required", ties, fixtures: [] });

  const quarterResults = fixtures.map(outcome);
  const offNights = pairCupNonQualifiers(
    nonQualifiers.get("East") ?? [],
    nonQualifiers.get("West") ?? [],
    meetings
  );
  fixtures.push(
    ...offNights.map(({ round, home, away }, index) =>
      fixture(`off-${index + 1}`, "non-qualifier", round === 0 ? 6 : 10, home, away)
    )
  );
  if (!quarterResults.every((result) => result !== null))
    return finish({ status: "awaiting-quarterfinals", fixtures });

  function higherSeedFirst(a: number, b: number) {
    const seedA = seedByTeam.get(a);
    const seedB = seedByTeam.get(b);
    if (seedA === undefined || seedB === undefined) throw new Error("Missing Cup seed");
    return seedA < seedB ? [a, b] : [b, a];
  }
  const semifinalResults = conferences.map((conference, index) => {
    const a = quarterResults[index * 2];
    const b = quarterResults[index * 2 + 1];
    const key = conference.toLowerCase();
    const [semiHome, semiAway] = higherSeedFirst(a.winner, b.winner);
    const [loserHome, loserAway] = higherSeedFirst(a.loser, b.loser);
    const semi = fixture(`sf-${key}`, "semifinal", 8, semiHome, semiAway);
    fixtures.push(semi, fixture(`extra-${key}`, "quarterfinal-loser", 7, loserHome, loserAway));
    return outcome(semi);
  });
  const [east, west] = semifinalResults;
  if (!east || !west) return finish({ status: "awaiting-semifinals", fixtures });

  fixtures.push({
    id: "cup-2026-final",
    stage: "championship",
    date: "2026-12-11",
    homeNbaTeamId: east.winner,
    awayNbaTeamId: west.winner,
    neutralSite: "Hinkle Fieldhouse",
    competitionPhase: "cup_final",
    tipAt: finalTip,
    tipSource: "pinned-schedule",
  });
  return finish({ status: "complete", fixtures });
}

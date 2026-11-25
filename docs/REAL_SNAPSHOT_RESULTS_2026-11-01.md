# NBA Today — November 1 schedule, results and standings

**88 results admitted, 0 excluded, 0 pending among the 88 pre-cutoff regular-season candidates.** The cutoff is `2026-11-01T04:00:00Z` (November 1 at 00:00 in New York). The 30 team records are complete for this result window; the future fixture inventory is not a complete 82-game calendar. This is an offline reconstruction, not scenario activation.

## Results and evidence

The [result evidence file](../data/real-scenarios/2026-27/2026-11-01/result-evidence.json) lists all 88 game IDs, final scores, official NBA box-score links, and the timestamp that admits each result. The [November 17 NBA schedule capture](../data/real-scenarios/2026-27/2026-11-17/stats-schedule.json) supplies fixture IDs, teams, scheduled tips, and classification. Its later Final status is not evidence of when a result became final.

| Evidence | Games | Field used |
| --- | ---: | --- |
| Existing local NBA box-score captures | 17 | `completedAt` from `blueprintReport.game_header.actualEndTimeUTC` |
| Additional public NBA box scores | 70 | Same explicit actual end field |
| Dated official recap with final score | 1 | `finalObservedAt` only |

- Checked October 31 first. Its [official daily slate](https://www.nba.com/games?date=2026-10-31) matches the seven local captures, including `_ATL_NOP-json`. All seven ended before midnight New York. The latest was [Oklahoma City 98 at Houston 119](https://www.nba.com/game/okc-vs-hou-0022600153/box-score), at `2026-11-01T02:45:48Z` (22:45:48 EDT on October 31).
- For the 88 NBA box scores, the game ID, teams and final scores matched the schedule. The game object and official box-score report matched on IDs, sides, scores, and final status, including `Final/OT`. All 87 reported actual ends were after actual start and strictly before the cutoff. The sampled [NBA gamebooks](https://www.nba.com/stats/gamebooks) corroborate scores, but were not used to timestamp results.
- [Golden State 122 at Phoenix 131, OT (`0022600111`)](https://www.nba.com/game/gsw-vs-phx-0022600111/box-score) has the placeholder `0001-01-01T00:00:00Z` in the actual-end field. The [NBA's final recap](https://www.nba.com/watch/video/game-recap-suns-131-warriors-122), linked by that box score, gives the final score and `uploadDate: 2026-10-25T05:37:13Z`. That establishes that it was final by upload, not when it ended. The evidence file records `completedAt: null`; the projection omits it.
- The [Basketball Reference October schedule and results](https://www.basketball-reference.com/leagues/NBA_2027_games-october.html) independently matched **88/88** local-date, opponent, and final-score tuples and the **10** NBA Cup markers (aliases `BRK` → `BKN`, `CHO` → `CHA`, `PHO` → `PHX`). The October 20–31 daily counts were `3, 11, 2, 12, 8, 7, 9, 4, 12, 3, 10, 7`. That table cross-checks coverage and scores, not finishing times.

## Calendar and NBA Cup

The results include **78 ordinary regular-season games and 10 October 30 NBA Cup group games**. The [NBA's 2026 Cup rules](https://www.nba.com/news/nba-cup-101) count Group Play, Quarterfinals and Semifinals in the regular-season standings, but not the Championship.

| Other inventory rows | Count | Treatment |
| --- | ---: | --- |
| Preseason | 67 | Ineligible for regular-season results or fixtures |
| December NBA Cup Championship | 1 | Ineligible regardless of timing |
| Unassigned Cup quarterfinal/semifinal slots | 6 | Eligible phase, but no assigned fixture in this edition; outside the cutoff window |
| Resolved regular-season games scheduled after the cutoff | 1,112 | Projected as scheduled only, even where the November 17 capture already has a score |

Together with the 88 results, this gives **1,200 resolved fixtures** from the specified edition. The first later fixture is BOS at ORL at `2026-11-01T20:30:00Z`. The December Cup-dependent slots and any later schedule revisions are not reconstructed from this edition.

### Cup fixtures after the cutoff

**The save's results determine the remaining matchups.** Start with the 10 real group results admitted before November 1. Keep the remaining group fixtures on the schedule without real post-cutoff scores. Use their simulated results to qualify and seed the teams in that save; do not import real qualifiers or matchups decided after the cutoff.

| Fixtures to resolve | Count | Determine from |
| --- | ---: | --- |
| Quarterfinals | 4 | Six group winners and one wild card per conference |
| Games for teams that did not qualify | 22 | Two regular-season games per non-qualifier |
| Semifinals | 2 | Quarterfinal winners |
| Games for quarterfinal losers | 2 | One regular-season game per quarterfinal loser |
| Championship | 1 | Semifinal winners; never counts toward the 82 games or regular-season standings |

The first four rows account for the **30 missing regular-season fixtures**. The capture has placeholders for only six of those fixtures. Do not turn a placeholder into a playable game before its participants and tip time are assigned.

**Tiebreaker inputs:** [cup-tiebreakers.json](../data/real-scenarios/2026-27/2026-11-01/cup-tiebreakers.json) pins the 30 final 2025–26 win/loss records from [NBA Stats](https://stats.nba.com/stats/leaguestandingsv3?LeagueID=00&Season=2025-26&SeasonType=Regular+Season) and the regulation scores of the 10 admitted Cup games. The pinned schedule supplies the six groups and their fixtures. The original box-score paths are in the result evidence, keyed by NBA game ID. All ten games ended in regulation, and each four-period sum matches its admitted score.

Check the supplement from the repository root:

```bash
printf '%s  %s\n' \
  '010eecc43fa92a0ea4a7b4968827b058ae1024405a60f9155f1cc4c9bde54269' \
  'data/real-scenarios/2026-27/2026-11-01/cup-tiebreakers.json' | sha256sum -c -
bun run test -- tests/application/games/todayNovember2026.test.ts
```

This is a separate offline input; it does not change the candidate manifest or game initialization. For later simulated group games, the [NBA rules](https://www.nba.com/news/nba-cup-101) set an overtime game's point differential to zero and exclude overtime points from total points scored.

**Offline schedule:** `projectTodayCupCalendar` emits four quarterfinals and 22 off-night games after group play, then two semifinals and two games between quarterfinal losers after all four simulated quarterfinals, and only then the Championship when both simulated semifinals are final. Group winners occupy seeds 1–3 and wild cards seed 4. The higher seed hosts each quarterfinal and semifinal. If a draw is necessary for qualification or seeding, the projection reports it without assigning fixtures.

The NBA does not publish its full off-night formula. The simulation follows the [documented local policy](REAL_SNAPSHOT_CALENDAR_2026-27.md#cup-scheduling-for-the-simulation): 20 intraconference games favor teams with three base meetings, while two cross-conference games use four distinct bottom-four teams and approximate travel distance. Non-qualifiers play once home and once away. The generated dates and evening tips use the published windows and are marked as simulated. The neutral Championship takes only its December 11, 8 p.m. ET tip from the pinned schedule and uses the official venue, Hinkle Fieldhouse; its opponents come from the save. Generated fixtures use their own IDs, not the provider placeholders.

Run `bun run test -- tests/infrastructure/schedule/todayCupStandings.test.ts` to verify the offline projection. The SQL simulator uses the same phase gates and, if the official tiebreakers are exhausted, its existing seeded draw. In the local November 1 pilot, the 30 generated regular-season games count toward the table; the neutral Championship is generated once from the two simulated semifinal winners and does not count. Run `bun run --no-env-file scripts/test-nba-cup-postgres.ts` to verify the persisted phases, retries and full season in isolated PostgreSQL. The test unseals only its disposable fixture; the pilot remains unavailable in the application.

## Standings at the cutoff

`prepareRealSchedule` computed the wins and losses below from the admitted results; there is no second standings calculation. The records matched the latest admitted NBA box score for **all 30 teams** (see `latestBoxScoreRecords` in the evidence file). The table is sorted by win percentage within each conference, with equal percentages ordered alphabetically rather than by official tiebreakers.

| East | W–L | West | W–L |
| --- | ---: | --- | ---: |
| PHI | 6–1 | MEM | 6–0 |
| DET | 5–1 | HOU | 6–1 |
| BOS | 4–1 | POR | 4–1 |
| CLE | 4–2 | DAL | 4–2 |
| TOR | 3–2 | LAL | 4–2 |
| WAS | 3–3 | OKC | 4–2 |
| ATL | 3–4 | SAS | 4–2 |
| CHA | 3–4 | DEN | 3–2 |
| ORL | 2–3 | MIN | 4–3 |
| IND | 2–4 | GSW | 3–3 |
| MIA | 2–4 | NOP | 2–4 |
| NYK | 2–4 | PHX | 1–3 |
| CHI | 1–5 | LAC | 1–4 |
| MIL | 1–5 | UTA | 1–5 |
| BKN | 0–5 | SAC | 0–6 |

**Offline verification:** `bun run test -- tests/application/games tests/infrastructure/schedule` exercises the source catalog and `prepareRealSchedule`, compares the 88 admitted IDs and scores, checks the 87 actual ends and one observed-only result, asserts 88 wins and 88 losses, and excludes all later scores. It uses deterministic UUIDs for the offline check only, not database team bindings. Rosters, finances, Settings, and game initialization are unchanged.

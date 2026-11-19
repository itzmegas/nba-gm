# 2026–27 NBA schedule snapshot: calendar and Cup findings

**Decision:** use the primary source's currently observed tip time when game identity and result agree; small time discrepancies do not block realism. This does not move the November 1 cutoff or make later results historical.
**Cutoff:** `2026-11-01T00:00:00 America/New_York` (`2026-11-01T04:00:00Z`).
**Scope:** read-only research record for the schedule and NBA Cup. No project data or source captures were changed.

## Findings

- The August 13 NBA regular-season PDF, marked “subject to change,” has 1,200 numbered games. The November 17 NBA Stats capture also has 1,200 defined regular-season games: the PDF game number matches each NBA game ID suffix, all dates and ordered away/home franchises reconcile, and all 30 teams have 80 appearances (40 home, 40 away). The three neutral-site PDF rows use `vs`; authoritative home/away designations come from the NBA feed.
- The PDF-to-feed tip comparison matched 1,190 of 1,200 times. For the remaining differences, retain the primary source's observed schedule time rather than blocking on historical revision timestamps. Example: `0022600267` (GSW @ DAL) is listed at 20:00 ET November 18, 2026 (`2026-11-19T01:00:00Z`) in the November 17 NBA feed and Sportradar's current schedule. NBA's game page and the user's Google result image confirm the final score, Dallas 116–94. The NBA page displayed November 19, 02:00, consistent with UTC+1 rendering of that instant.
- This is an operational realism choice, not evidence that a later schedule revision was effective by the November 1 cutoff. The cutoff remains unchanged. Do not admit post-cutoff results to the opening snapshot.
- The local NBA schedule capture classifies 1,274 rows: 1,200 defined regular-season games, six unassigned Cup knockout placeholders, 67 preseason rows, and one Cup championship. The NBA Cup championship is not a regular-season game; Cup Group Play and Knockout games are regular-season games.
- At the cutoff, the 30 Cup-dependent regular-season games were not assignable from the evidence. The 30 are reproducible from the NBA schedule announcement: 80 initially defined games per team versus 82 for the season means two remaining appearances for each of 30 teams, or 30 games. They comprise four quarterfinals, 22 games for the 22 non-qualifiers, two games between quarterfinal losers, and two semifinals. The August announcement gives windows/formula, not those eventual matchups.
- The six November 17 NBA placeholders are four quarterfinal IDs (`0022601201`–`0022601204`) and two semifinal IDs (`0022601229`–`0022601230`), each with `TBD` opponents and zero team IDs. They represent six of the 30 unknown games, not 30 games or six additional fixtures. Keep them as provider placeholders; never assign teams or treat their midnight-like date values as tip times.
- On November 19 at 09:21 UTC, Sportradar NBA trial Schedule returned HTTP 200 for `games/2026/REG/schedule.json`: 1,206 rows, of which 1,200 have NBA `reference` IDs and six are `time-tbd` with “Team TBD” and no NBA reference. The 1,200 NBA references are unique and total 80 appearances per team. Its six Cup rows do not resolve the unknown matchups; its tentative dates differ for some quarterfinal slots, and its 13:00 ET placeholder time is not a confirmed tip.
- Sportradar Daily Change Logs returned HTTP 200 for October 31 and November 1, among other dates. `last_modified` timestamps identify modified Sportradar records, but the logs do not state which field changed or establish an NBA announcement time. They do not establish historical effective times on their own.
- NBA Stats/Cdn requests returned 403 or timed out in the prior checks. Sportradar was reached using the existing `SPORTRADAR_API_KEY` in `.env.local`; the key is deliberately not recorded here.
- External NBA team IDs and tricodes match all 30 team definitions in `scripts/seed-teams.ts`. That file/schema does not prove the actual database UUID bindings; no local UUIDs were queried or inferred.

## Cup resolution plan

1. After group play ends November 27, find the NBA's dated knockout announcement and capture its publication time.
2. Compare the announced quarterfinal opponents, host teams, dates and tips with a fresh NBA schedule and Sportradar schedule.
3. After quarterfinal results, repeat for the two semifinal slots and two regular-season games between quarterfinal losers. Use the NBA announcement/rule for the remaining 22 teams' schedule.
4. Classify every newly observed assignment as post-cutoff evidence. Do not retrofit those teams, tips, or results into the November 1 snapshot.
5. Verify the real local UUID mapping from an authorized read-only query before loading fixtures.

## Evidence register

Observation times below refer to the research session on November 19, 2026 (UTC). Publication/effective dates are stated only when the source establishes them; observation is not publication or validity.

| Source | Publication / validity evidence | Observation | Supports / limitation |
|---|---|---|---|
| [NBA 2026–27 schedule announcement](https://www.nba.com/news/2026-27-nba-regular-season-schedule) | Published August 13, 2026; release time shown as 16:15, timezone not established in local notes. | Located via search November 19; announcement content also recorded in `docs/REAL_GAME_SCENARIOS.md`. | 80 of 82 initial games per team and two Cup-dependent games per team. Does not prove subsequent revisions. |
| [NBA by-date schedule PDF](https://cdn.nba.com/manage/2026/08/2026-27-NBA-Regular-Season-Schedule-By-Date.pdf) | Marked “AS OF AUGUST 13, 2026 | SUBJECT TO CHANGE.” | Retrieved November 19, 08:56 UTC. SHA-256: `5e82e37ef1b19e226dee57be69958b95b5694516280d3034aa7c1d64292b3570`. | 1,200 numbered fixtures and initial ET tips. Not an as-of-November schedule. |
| Local NBA Stats ScheduleLeagueV2 capture | Source endpoint: `https://stats.nba.com/stats/scheduleleaguev2?LeagueID=00&Season=2026-27`; provider publication/revision time per row unavailable. | `data/real-scenarios/2026-27/2026-11-17/stats-schedule.json`, observed `2026-11-17T09:21:00.151647Z`. | Current-at-capture fixture IDs, teams, ET/UTC schedule fields, phases and six Cup placeholders. Observation does not prove historical publication or validity. |
| [NBA Cup 101](https://www.nba.com/news/nba-cup-101) | Page says updated October 28, 2026 at 15:48 (timezone unstated). | Read November 19, 08:56 UTC. | Cup format, group-play end date, planned knockout windows, and regular-season inclusion/exclusion rules. Not the later matchup announcement. |
| [Sportradar NBA schedule](https://developer.sportradar.com/basketball/reference/nba-schedule) | Current season feed; no historical-edition/as-of parameter documented. | Queried November 19, 09:21 UTC; HTTP 200. | Cross-check of IDs, teams and current schedule; 1,206 rows including six TBD. Not historical proof. |
| [Sportradar Daily Change Log](https://developer.sportradar.com/basketball/reference/nba-daily-change-log) | `last_modified` timestamp on changed schedule records; field-level before/after values not included in the change item. | October 31, November 1, 14, 15 and 16 logs queried November 19, 09:21 UTC; HTTP 200. | Detects changed records and timestamp; alone cannot identify the changed field, NBA publication date, or previous value. |
| [NBA game page: GSW @ DAL](https://www.nba.com/game/gsw-vs-dal-0022600267) | Game/result is November 18; its page's displayed local date depends on viewer timezone. | Checked November 19, 09:32 UTC; user also supplied a screenshot. | Confirms game identity and Dallas 116–94. The displayed November 19 02:00 is consistent with `2026-11-19T01:00Z` rendered at UTC+1; it does not prove the time known on November 1. |
| `scripts/seed-teams.ts`; `scripts/schema.sql` | Repository state. | Inspected November 19. | Confirms NBA franchise ID definitions and that the DB UUID is distinct/generated. Does not establish actual instance UUIDs. |

## Reproduction and boundaries

- Extract the August PDF with `pdftotext -layout`; include both `at` and neutral-site `vs` rows. Flatten the captured `payload.leagueSchedule.gameDates[].games[]`; compare PDF game number with the NBA game-ID suffix, date, team order and ET tip. Count placeholders separately.
- For Sportradar, request `GET https://api.sportradar.com/nba/trial/v8/en/games/2026/REG/schedule.json` with `accept: application/json` and `x-api-key` read from the existing environment file. Do not print, store, commit, or include the key in URLs or logs.
- Sources and captures above support classification and cross-checks, not an exact historical NBA schedule edition at the cutoff. Any future Cup assignments are later evidence.
- The earlier temporary financial/general reports were not available in this session and were not reconstructed. This record covers the calendar only.

## Key Learnings

1. Sportradar's NBA trial schedule returned 1,200 NBA-linked games and six unassigned Cup entries.
2. Sportradar change logs date record modifications but do not disclose the changed schedule field.
3. A current Cup matchup cannot be backdated into the November 1 snapshot without historical evidence.

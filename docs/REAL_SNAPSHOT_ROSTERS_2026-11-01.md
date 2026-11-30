# November 1 NBA roster audit: 30-team working baseline

**Cutoff:** `2026-11-01T04:00:00Z` (midnight in New York). **Point 1 is complete for the working roster baseline, not historically certified.** The [offline candidate](../data/real-scenarios/2026-27/2026-11-01/roster-candidate.json) has 523 unique NBA IDs across all 30 teams: 433 standard (262 date-backed, 171 assumed standard), 89 two-way and one hardship. See the [working classification rule](#working-classification-and-exceptions) and [standard slots by team](#standard-contracts-and-vacancies-by-team). The candidate is not admitted into the application.

## How the comparison was made

This section describes the original screen. The official-only recheck below supersedes ESPN as candidate evidence; ESPN is reserved for fallback and was not used in that recheck.

1. From the [captured NBA schedule](../data/real-scenarios/2026-27/2026-11-17/stats-schedule.json), select each team's latest regular-season game with a scheduled tip before the cutoff and a Final status in the later capture: 16 teams on October 30 ET and 14 on October 31 ET, across 17 unique games. Match by Eastern date and home/away team to ESPN's [October 30](https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=20261030) and [October 31](https://site.api.espn.com/apis/site/v2/sports/basketball/nba/scoreboard?dates=20261031) scoreboards. Use the athlete rows from ESPN's `summary?event=<ESPN event ID>`. This selection finds roster evidence; it does not prove that the game was final at the cutoff.
2. Add positive team/player observations from the NBA's 11 p.m. ET injury reports on [October 30](https://ak-static.cms.nba.com/referee/injury/Injury-Report_2026-10-30_11_00PM.pdf) and [October 31](https://ak-static.cms.nba.com/referee/injury/Injury-Report_2026-10-31_11_00PM.pdf). The second report is at `2026-11-01T03:00:00Z`.
3. Compare against the union of the November 17 [NBA player capture](../data/real-scenarios/2026-27/2026-11-17/common-all-players.json) and [official G League two-way tracker capture](../data/real-scenarios/2026-27/2026-11-17/gleague-two-way.json), normalizing case, accents, punctuation and known aliases (for example, Robert Williams III / Rob Williams III). The initial screen found 13 exact name sets, 25 rows only in the later baseline and six only in the dated evidence. These are comparison counts, not roster totals.

Use official gamebooks (including **Inactive**), dated team announcements and the [NBA G League call-up log](https://gleague.nba.com/nba-call-ups-2026-27) to adjudicate differences. A DNP line alone does not override a completed waiver. A missing line does not prove departure. G League assignments and recalls, suspensions and future-season options do not move NBA roster membership. A publication date can bound a completed move without establishing its exact effective time. The later tracker remains an approximation for two-way membership, not proof of historical continuity.

## Disposition of the 31 flagged rows

The two tables count **team/player pairs**, not unique players: Carson Cooper and Nique Clifford each appear under two teams. IDs are NBA person IDs, not ESPN IDs or local UUIDs. The NBA player capture supplied 27 of the 29 IDs; official profiles supplied the IDs for Okereke and Flagler.

### Rows found only in the November 17 baseline (25)

| Team | Player (NBA ID) | Disposition at the cutoff and evidence |
| --- | --- | --- |
| BOS | Amari Williams (`1642873`), Dillon Mitchell (`1641759`) | **Keep both as two-way.** [Williams signing](https://www.nba.com/celtics/news/press-release-20260702-celtics-sign-amari-williams-to-two-way-contract), [Mitchell signing](https://www.nba.com/celtics/news/press-release-20260805-celtics-sign-dillon-mitchell-to-two-way-contract); both inactive in the [October 30 gamebook](https://statsdmz.nba.com/pdfs/20261030/20261030_CHIBOS.pdf). |
| MIA | Keshad Johnson (`1642352`), Tre Donaldson (`1643621`), Vladislav Goldin (`1642884`) | **Keep all three as two-way.** [October 17 roster coverage](https://www.sun-sentinel.com/2026/10/17/heat-thin-out-roster-to-meet-nba-limits-ahead-of-monday-deadline) names the trio; all three were inactive in the [October 30 NBA box score](https://www.nba.com/game/ind-vs-mia-0022600020/box-score). |
| MIL | Cormac Ryan (`1642504`), Kam Jones (`1642880`), Pete Nance (`1631250`) | **Keep all three as two-way, including Nance.** [Official opening roster](https://www.nba.com/bucks/news/milwaukee-bucks-finalize-2026-27-opening-night-roster) and [October 31 gamebook](https://statsdmz.nba.com/pdfs/20261031/20261031_CLEMIL.pdf) explicitly mark all three. This is a roster classification, not a financial disposition. |
| NYK | Dalton Knecht (`1642261`), Tyler Nickel (`1643589`) | **Keep both as two-way.** Official signings for [Knecht](https://www.nba.com/knicks/news/new-york-knicks-sign-dalton-knecht-totwo-way-contract) and [Nickel](https://www.nba.com/knicks/news/new-york-knicks-sign-tyler-nickel-to); both inactive in the [October 30 gamebook](https://statsdmz.nba.com/pdfs/20261030/20261030_NYKPHI.pdf). |
| DEN / PHX | Cam Whitmore (`1641715`), Pat Spencer (`1630311`) | **Keep Whitmore in Denver and Spencer in Phoenix, both two-way.** [Denver signed Whitmore in September](https://www.nba.com/nuggets/news/nuggets-sign-cam-whitmore-to-two-way-contract); the [October 30 gamebook](https://statsdmz.nba.com/pdfs/20261030/20261030_DENPHX_book.pdf) lists him inactive, not as having played, and explicitly lists Spencer inactive as two-way. |
| GSW / LAL | Graham Ike (`1643633`), Arthur Kaluma (`1641751`) | **Keep Ike in Golden State and Kaluma with the Lakers, both two-way.** [Warriors opening roster](https://www.nba.com/warriors/news/warriors-announce-2026-27-opening-night-roster-20261019), [Lakers signing](https://www.nba.com/lakers/news/lakers-sign-forward-arthur-kaluma-to-two-way-contract) and [October 30 gamebook](https://statsdmz.nba.com/pdfs/20261030/20261030_LALGSW.pdf). |
| MIN / SAS | Rocco Zikarsky (`1642911`), Ja’Kobi Gillespie (`1643551`), Maliq Brown (`1643576`) | **Keep Zikarsky in Minnesota and Gillespie/Brown in San Antonio, all two-way.** The [October 31 gamebook](https://statsdmz.nba.com/pdfs/20261031/20261031_MINSAS.pdf) marks each inactive as two-way. |
| CHI / CLE / MEM / MIN | Orlando Robinson (`1631115`), Norchad Omier (`1641807`), Richie Saunders (`1643563`), Johni Broome (`1641780`) | **Exclude the listed assignments.** The [official call-up log](https://gleague.nba.com/nba-call-ups-2026-27) dates the respective NBA signings to November 13, 5, 7 and 12. Omier was in the [October 25 Cleveland Charge camp roster](https://cleveland.gleague.nba.com/news/cleveland-charge-2026-training-camp-roster) as a G League returnee, not a Cavaliers two-way. |
| LAL / OKC | Carson Cooper (`1643721`), Nique Clifford (`1642363`) | **Exclude these destinations.** Cooper signed with [Lakers on November 10](https://www.nba.com/lakers/news/los-angeles-lakers-sign-center-carson-cooper-to-two-way-contract); Clifford was traded to [OKC on November 8](https://www.nba.com/thunder/news/nique-clifford-261108). See their cutoff teams below. |
| SAC / TOR | Mason Plumlee (`203486`), Kevin McCullar Jr. (`1641755`) | **Exclude the listed assignments.** [Sacramento signed Plumlee November 11](https://www.nba.com/kings/news/kings-sign-mason-plumlee). The [Knicks' transaction chronology](https://www.nba.com/gamenotes/knicks.pdf) records McCullar's October 23 waiver; [Toronto signed him November 5](https://www.nba.com/raptors/news/raptors-sign-mccullar-jr-to-two-way-contract). Do not fill Toronto's open two-way slot at the cutoff. |

### Rows found only in the dated screen (6)

| Team | Player (NBA ID) | Disposition at the cutoff and evidence |
| --- | --- | --- |
| CLE | Tristan Enaruna (`1642400`) | **Include as two-way.** [Cleveland Charge's October 25 roster](https://cleveland.gleague.nba.com/news/cleveland-charge-2026-training-camp-roster) identifies him as a Cavaliers two-way; he played on [October 31](https://statsdmz.nba.com/pdfs/20261031/20261031_CLEMIL.pdf) and [was waived November 7](https://www.nba.com/cavaliers/news/releases-riley-minix-signing-261107). |
| LAC | Blake Wesley (`1631104`) | **Include as a 10-day hardship player.** [October 29 signing](https://gleague.nba.com/nba-call-ups-2026-27) and [October 30 gamebook](https://statsdmz.nba.com/pdfs/20261030/20261030_LACMIN.pdf). Keep this classification separate from ordinary standard slots. |
| MEM / SAC | Carson Cooper (`1643721`), Nique Clifford (`1642363`) | **Include Cooper in Memphis (two-way) and Clifford in Sacramento (standard).** Both played in the [October 31 gamebook](https://statsdmz.nba.com/pdfs/20261031/20261031_SACMEM.pdf); the destination announcements above document their later moves. |
| LAL | [AK Okereke (`1643758`)](https://www.nba.com/player/1643758/ak-okereke) | **Exclude.** [Lakers waived him and signed Lawson Lovering October 28](https://www.nba.com/lakers/news/los-angeles-lakers-sign-center-lawson-lovering-to-two-way-contract). The ESPN October 30 DNP row is not evidence of a new contract. |
| SAC | [Adam Flagler (`1641745`)](https://www.nba.com/player/1641745/adam-flagler/profile) | **Exclude.** [Kings waived him October 19](https://www.nba.com/kings/news/sacramento-kings-waive-adam-flagler). No re-signing was found. The ESPN October 31 DNP row does not override the completed waiver. |

**Additional cross-checks, outside the 31 rows:** Lawson Lovering (`1643133`, LAL) and Enrique Freeman (`1642402`, MIN) were absent from both comparison sets. Include them as two-way based on the October 28 releases from [Lakers](https://www.nba.com/lakers/news/los-angeles-lakers-sign-center-lawson-lovering-to-two-way-contract) and [Timberwolves](https://www.nba.com/timberwolves/news/timberwolves-sign-enrique-freeman-to-two-way-contract); Freeman is also tagged two-way in the October 31 MIN–SAS gamebook. Separately, [Portland's October 29 official injury report](https://ak-static.cms.nba.com/referee/injury/Injury-Report_2026-10-29_02_00PM.pdf) explicitly lists Chris Youngblood as two-way, and [the October 31 PHI–CHA gamebook](https://statsdmz.nba.com/pdfs/20261031/20261031_PHICHA.pdf) confirms roster presence for Rayan Rupert, Caleb Love and Tacko Fall, whose two-way classifications are documented by [Philadelphia](https://www.nba.com/sixers/news/sixers-all-access-nick-nurse-and-mike-gansey-discuss-lebron-james-jaylen-brown-and-the-new-look-76ers).

## Point 1: working baseline accepted

- [x] Assemble **one offline roster candidate for all 30 teams keyed by NBA person ID**. Apply the dispositions above and the [Atlanta/Utah reconciliation](REAL_GAME_SCENARIOS.md#source-freshness-and-dated-reconciliation); preserve ordinary standard, temporary hardship and two-way classifications.
- [x] Match the candidate against the 17 official reference box scores, including inactive players, and check dated moves for cutoff-sensitive cases. The transaction feed is partial; an absent row does not prove a vacancy or a departure.
- [x] Check uniqueness (one NBA ID, one team) and report coverage and uncertainties for all 30 clubs. Keep publication, observation and effective dates separate.
- [x] Accept the working rule: reconcile official two-way entries to the cutoff, keep any documented 10-day exception separate, and treat remaining candidate players as standard without marking assumptions as confirmed. Finance, database population and Settings activation remain out of scope.

### Working classification and exceptions

**Use the [official G League two-way tracker](https://gleague.nba.com/twowayplayers) to identify two-way candidates.** It is a live list, not a November 1 snapshot. The [November 17 capture](../data/real-scenarios/2026-27/2026-11-17/gleague-two-way.json), observed at `2026-11-17T09:29:46.208678+00:00`, contains 90 rows. Resolving player names to NBA person IDs and requiring the same team matched **85** to the cutoff two-way list and **none** to a standard or hardship candidate. Five tracker rows differ from the cutoff: Cooper under LAL, plus Omier (CLE), Saunders (MEM), Broome (MIN) and McCullar (TOR). Four dated cutoff pairs are absent from the later capture: Enaruna (CLE), Freeman (MIN), Lovering (LAL) and Cooper (MEM). The [dated evidence](#two-way-classification-evidence-recorded) controls; no two-way row was changed or re-audited.

**Default to standard for existing candidate players without evidence of an exception.** The 171 such rows already have `rosterClass: standard`; keep `classificationEvidence: provisional` so the assumption stays distinguishable from the 262 with dated class evidence. This rule does not add players or prove vacancies.

| Exception checked | Result |
| --- | --- |
| 10-day or hardship | Under [NBA–NBPA CBA Article II §9(a), (e)](https://ak-static.cms.nba.com/wp-content/uploads/sites/4/2024/06/2023-NBA-Collective-Bargaining-Agreement-Final.pdf), ordinary 10-days start January 5, but a league-authorized hardship 10-day can start earlier. [NBA Player Movement](https://stats.nba.com/js/data/playermovement/NBA_Player_Movement.json) (October 19–November 1 date entries) and the [G League call-up log](https://gleague.nba.com/nba-call-ups-2026-27) (before cutoff) yielded one October 10-day: Blake Wesley (`1631104`, LAC), October 29. Retain `hardship`; the official entries identify the 10-day, and the secondary report identifies the exception. These logs are not exhaustive. |
| Camp agreements carried into the season | CBA Article II §3(r) and Exhibits 9–10 distinguish a camp-origin agreement from an expiring short-term slot; Exhibit 10 conversion to two-way must occur before the regular season. [Opening-day reporting](https://www.hoopsrumors.com/2026/10/nba-set-to-tip-off-2026-27-season.html) identifies three Exhibit 9 players who made standard rosters: James Wiseman (`1630164`, NYK), Tony Bradley (`1628396`, UTA) and Anthony Gill (`1630264`, WAS). The [Knicks' signing announcement](https://www.nba.com/knicks/news/new-york-knicks-sign-james-wiseman-to-an-exhibit-9-contract) identifies Wiseman's original agreement; [Utah's notes](https://www.nba.com/gamenotes/jazz.pdf) record Bradley's October 17 waiver claim. All three are in their October 30–31 NBA reference box scores for the same teams. None was a separate camp-only roster slot at the reference game; no extra class is assigned. |

No additional exception was identified in these checks. The 171 assumed standards remain an evidence gap, not a list of 171 suspected exceptions.

### Official-only recheck and remaining evidence

- The candidate retains the assignments from the saved captures and dated dispositions above, but no longer carries ESPN as evidence. `teamEvidence` identifies each team's latest verified final among the reference games, all before the cutoff.
- Re-read both official 11 p.m. ET injury reports in full: 132 status rows on October 30 and 103 on October 31. Matched all 235 rows to player and team in the candidate, covering 143 distinct players across 29 teams, including **all 31** previously reported as having only later-capture support. The earlier extraction dropped rows when status or reason wrapped across lines. Each matched player now carries its report dates. No additional omission or conflicting team was found in these reports.
- `rosterClass` is the candidate classification; `classificationEvidence: provisional` means the kind was inferred rather than explicitly confirmed in the cited cutoff evidence. Source publication dates (including the ET labels on the reports), later capture observation times and transaction effective times are not interchangeable. An exact effective time is not assumed where only a date or an observation is available.
- The candidate includes the two previously documented omissions from both sets, Lawson Lovering (LAL) and Enrique Freeman (MIN). It excludes Toronto's later two-way signing rather than filling the vacancy. The widespread apparent standard vacancies are not confirmed by these counts.
- Cross-checked the NBA's [Player Movement feed](https://stats.nba.com/js/data/playermovement/NBA_Player_Movement.json) from October 19 through November 16 against the candidate. It corroborates the October additions and subsequent waivers of Lovering and Freeman; the feed dates Freeman's signing October 27, while the team announcement is October 28. It also explains why Riley Minix's November 17 presence alone would be insufficient: Cleveland waived him November 5 and re-signed him November 7, but its October 31 ESPN game feed already lists him. The live movement feed is partial and does not establish intraday effective times.
- The [saved NBA.com SAC–MEM box score](NEXT_DATA_JSON.json) and the [browser-captured Next.js response](json_games/_SAC_MEM.json) contain identical `game` objects for `0022600150`. SAC's one DNP was Leaky Black. The two payloads are not independent sources.
- The saved official NBA CDN box score for CHA–WAS (`0022600015`) contains 13 player rows per team, all matching the candidate by NBA person ID and team, but no separate inactive list. Five candidate players per team are absent from that payload; those absences do not establish roster moves or vacancies. This is partial coverage, not a completed reconciliation.
- All 17 [locally saved NBA.com Next.js box scores](json_games/) report a final game and an actual end time before the cutoff. The exact person ID sets from played, DNP and inactive rows matched the candidate in both directions for all 34 team appearances (592 rows across the games). No additional omission was detected. The table records played / DNP / inactive counts as reported by these JSONs.

| NBA game ID | Away | Home | Actual end (UTC) |
| --- | --- | --- | --- |
| `0022600015` | CHA 13/0/5 | WAS 12/1/5 | `2026-10-31T01:33:12Z` |
| `0022600016` | CHI 14/1/2 | BOS 13/1/3 | `2026-10-31T02:07:49Z` |
| `0022600017` | DET 13/2/3 | BKN 13/0/5 | `2026-10-31T01:56:42Z` |
| `0022600018` | NYK 10/4/3 | PHI 9/3/5 | `2026-10-31T02:06:12Z` |
| `0022600019` | ORL 10/2/5 | TOR 10/3/3 | `2026-10-31T02:08:15Z` |
| `0022600020` | IND 11/2/4 | MIA 14/0/3 | `2026-10-31T02:38:32Z` |
| `0022600021` | HOU 9/5/3 | DAL 10/4/4 | `2026-10-31T02:45:13Z` |
| `0022600022` | LAC 13/1/5 | MIN 13/0/4 | `2026-10-31T02:21:15Z` |
| `0022600023` | LAL 12/1/5 | GSW 14/0/4 | `2026-10-31T04:50:19Z` |
| `0022600024` | DEN 9/4/4 | PHX 10/4/3 | `2026-10-31T04:32:34Z` |
| `0022600147` | POR 13/0/4 | UTA 12/1/5 | `2026-10-31T21:26:51Z` |
| `0022600148` | PHI 10/3/4 | CHA 10/3/5 | `2026-11-01T00:39:23Z` |
| `0022600149` | ATL 12/0/6 | NOP 12/1/5 | `2026-11-01T01:34:31Z` |
| `0022600150` | SAC 11/1/5 | MEM 15/0/3 | `2026-11-01T02:35:03Z` |
| `0022600151` | CLE 13/0/4 | MIL 12/3/3 | `2026-11-01T02:16:08Z` |
| `0022600152` | MIN 9/3/5 | SAS 9/4/4 | `2026-11-01T02:28:35Z` |
| `0022600153` | OKC 11/0/6 | HOU 12/3/2 | `2026-11-01T02:45:48Z` |

All 523 candidate players now have an `nbaBoxScore` observation (game ID, actual end time in UTC, and status) from their team's latest reference game. The other four team appearances are cross-checks, not duplicate candidate records. No team assignments or contract classifications changed. Box scores establish game-time observations, not contract classes, vacant slots, or roster continuity to the cutoff. Do not use the candidate for finance or admission before resolving those checks.

### Transactions between the last reference game and the cutoff

**No roster change was identified in the checked sources.** The latest final per team was selected by the largest `blueprintReport.game_header.actualEndTimeUTC` in the table above (PHI and CHA: `0022600148`; MIN: `0022600152`; HOU: `0022600153`). These windows start between 9:33 p.m. ET October 30 and 10:45 p.m. ET October 31. The [NBA Player Movement feed](https://stats.nba.com/js/data/playermovement/NBA_Player_Movement.json) had no entries league-wide dated October 30, October 31, or November 1, covering both the local and UTC dates in the windows. The surrounding entries were Blake Wesley's October 29 Clippers 10-day signing (before their reference game) and Enrique Freeman's November 3 Minnesota waiver (after the cutoff).

| Boundary case | Disposition |
| --- | --- |
| Ochai Agbaji (`1630534`, proposed OKC signing) | Keep out. The movement feed records his October 15 NYK waiver, not an OKC signing. The [official OKC–HOU gamebook](https://statsdmz.nba.com/pdfs/20261031/20261031_OKCHOU.pdf) does not list him, and his [NBA profile](https://www.nba.com/player/1630534/ochai-agbaji) carries a secondary report that the club did not proceed. Do not use his absence alone to confirm an open standard slot. |
| Jared McCain and Thomas Sorber (OKC options) | No roster addition or removal. The [team announcement](https://www.nba.com/thunder/news/options-mccain-sorber-261101) was published at `2026-11-02T00:35:55Z`, after cutoff; publication is not the effective time. Both already appear in the October 31 game evidence. |

The feed is not a complete ledger of every club action and its date fields do not prove intraday effective times. Its silence supports leaving assignments unchanged; it does not prove continuity on its own.

### Two-way classification evidence recorded

All **89 two-way players** in the candidate now have `classificationEvidence: dated`. For the 39 previously provisional rows, the candidate records the movement date in `nbaPlayerMovementDates` or the release publication date and URL in `officialRosterRelease`. Neither field asserts an intraday effective time. No player, team assignment, or contract class changed. The 39 updates consist of:

- **31 explicit signings or conversions** in NBA Player Movement. Each is the latest listed move for that NBA person ID from June 1 through October 31 and matches the candidate NBA team ID: `1629618`, `1630658`, `1631131`, `1641722`, `1641724`, `1641738`, `1641771`, `1641778`, `1641871`, `1642269`, `1642353`, `1642357`, `1642364`, `1642367`, `1642383`, `1642877`, `1642882`, `1642927`, `1642948`, `1642964`, `1643022`, `1643024`, `1643052`, `1643552`, `1643568`, `1643588`, `1643591`, `1643593`, `1643624`, `1643637`, `1643717`.
- **Eight players explicitly listed as two-way** in dated team or affiliate releases:

| NBA team | Players | Dated source |
| --- | --- | --- |
| CHA | PJ Hall (`1641790`) | [Greensboro camp roster, October 26](https://greensboro.gleague.nba.com/news/greensboro-swarm-announce-2026-27-training-camp-roster-presented-by-hondajet) |
| CLE | Riley Minix (`1642434`) | [Cleveland Charge camp roster, October 25](https://cleveland.gleague.nba.com/news/cleveland-charge-2026-training-camp-roster) |
| GSW | Malevy Leons (`1642502`), LJ Cryer (`1643018`) | [Santa Cruz camp roster, October 27](https://santacruz.gleague.nba.com/news/santa-cruz-warriors-announce-2026-training-camp) |
| MEM | Javon Small (`1642914`), Jahmai Mashack (`1642942`) | [Memphis opening-night roster, October 19](https://www.nba.com/grizzlies/news/grizzlies-finalize-202627-opening-night-roster) |
| MIN | Zyon Pullin (`1642389`) | [Iowa camp roster, October 29](https://iowa.gleague.nba.com/news/iowa-wolves-announce-training-camp-roster-3) |
| ORL | Alex Morales (`1631457`) | [Osceola camp roster, October 27](https://osceola.gleague.nba.com/news/osceola-magic-announce-2026-27-training-camp-roster) |

The NBA movement feed, [Clippers game notes](https://www.nba.com/gamenotes/clippers.pdf) and [G League call-up record](https://gleague.nba.com/nba-call-ups-2026-27) corroborate Wesley's 10-day signing but do not explicitly identify the hardship exception. [Contemporaneous secondary reporting](https://sports.yahoo.com/articles/clippers-sign-guard-10-day-173814176.html) expressly identifies it as an injury hardship exception. Retain the existing hardship classification, with that distinction in source strength; do not count the contract as an ordinary standard slot.

### Standard contracts and vacancies by team

**261 previously provisional standard classifications now have dated primary evidence.** The 262 date-backed rows include Nique Clifford, already marked dated. No candidate player, team or contract class changed. The 89 two-way rows and Wesley's hardship row were left intact. ESPN was not used for this pass.

The candidate's `standardClassificationSources` records the primary source and NBA person IDs behind the `dated` marks. Names in roster publications were resolved within the named team and checked against the person ID and NBA team ID in that team's saved reference box score. Movement entries were joined directly on `PLAYER_ID` and `TEAM_ID`. The latest reference sets were checked in both directions for all 30 teams; they still match the 523 IDs. A game proves presence for that game, not contract type or roster continuity.

- **174 standards from classified team rosters.** [Charlotte](https://cdn.nba.com/teams/uploads/sites/1610612766/2026/10/CHA_2026-27_MediaGuide.pdf#page=27), [Golden State](https://www.nba.com/warriors/news/warriors-announce-2026-27-opening-night-roster-20261019), [Memphis](https://www.nba.com/grizzlies/news/grizzlies-finalize-202627-opening-night-roster), [Milwaukee](https://www.nba.com/bucks/news/milwaukee-bucks-finalize-2026-27-opening-night-roster), [New Orleans](https://www.nba.com/pelicans/news/2026-27-opening-night-roster-pelicans-vs-pacers-nba-season) and [Washington](https://www.nba.com/wizards/news/wizards-announce-2026-27-opening-night-roster) each list 15 standards for opening night. Six more clubs have 14 in the official evidence below.
- **61 additional standards from [NBA Communications' October 20 opening-night international list](https://pr.nba.com/international-players-2026-27-nba-rosters/).** The release lists active and inactive international players and marks its two-way entries with an asterisk. The 111 unmarked entries matched by player and team; 50 were already covered by the team rosters. The list is not a full team roster and establishes no vacancy.
- **27 additional standards from [NBA Player Movement](https://stats.nba.com/js/data/playermovement/NBA_Player_Movement.json).** The latest listed June 1–October 31 move for each included player, on the same NBA team, explicitly names a Rookie Scale Contract, Rookie Scale Extension or Veteran Extension. A generic signing, trade, claim or the absence of another entry did not qualify on its own.

`publishedAt` is the source's published UTC timestamp; `rosterObservedOnLocal` (where specified) or `rosterEdition` describes the roster the source depicts. The saved game provides a separate observation at `nbaBoxScore.gameEndedAt`. Movement dates are the feed's calendar dates, not effective timestamps. None of the source dates or game times is used as an exact transaction time.

#### Evidence for open slots

The [NBA's CBA summary](https://official.nba.com/wp-content/uploads/sites/4/2024/11/2024-25-CBA-101.pdf) distinguishes the usual 15 standard slots from the two-way allotment; a hardship addition does not by itself consume an ordinary slot. The table reports supported vacancies, not a certification at `04:00Z`. No slot was inferred from someone missing in a box score or from silence in the feed.

- **Official roster:** [Orlando, October 16](https://www.nba.com/magic/news/orlando-magic-waive-malaki-branham-jd-davison-and-kevin-knox-ii-20261016), 17 including three two-way; [Toronto, as of October 19](https://www.nba.com/raptors/news/raptors-set-opening-night-roster-3), 16 including two two-way; [Minnesota, as of October 19](https://events.wolveslynx.com/rs/055-RNL-339/images/TW2627-Final-Roster.pdf), 16 including two two-way; [Sacramento, October 19 local](https://www.nba.com/kings/news/kings-announce-2026-27-opening-night-roster), 16 including two two-way; and [Oklahoma City's October media guide, printed p. 11](https://cdn.nba.com/teams/uploads/sites/1610612760/2026/10/ThunderMediaGuide202627WEB.pdf), 17 including three two-way. The October 23 [Pedulla signing](https://www.nba.com/kings/news/sacramento-kings-sign-sean-pedulla-to-two-way-contract) and October 28 [Freeman announcement](https://www.nba.com/timberwolves/news/timberwolves-sign-enrique-freeman-to-two-way-contract) add only two-way players. OKC's October 24 Peavy signing replaced Oweh in the guide's two-way group; the proposed Agbaji signing did not supply a standard addition, and the club's [Terry signing](https://www.nba.com/thunder/news/dalen-terry-261104) was announced November 4. For [Portland](https://www.nba.com/blazers/news/trail-blazers-announce-2026-27-training-camp-roster), the September 27 list, minus Sochan, matches the October 17 [waiver release's explicit 17 including three two-way](https://www.nba.com/blazers/news/trail-blazerswaivejeremy-sochan) and the October 31 reference team.
- **Press + official movement:** The [October 17 roster count](https://www.hoopsrumors.com/2026/10/checking-in-on-roster-situations-around-the-nba-5.html) put Houston at 16 standards and Phoenix at 15 before final cuts. On October 19 the NBA feed records Houston converting Oscar Tshiebwe (`1631131`) and Julian Phillips (`1641763`), and Phoenix converting Duop Reath (`1641871`) and claiming then converting Drew Timme (`1631166`). Reath was already counted by Phoenix on October 17; Timme's claim followed by conversion does not itself lower the previous standard count. The resulting 14 apiece are supported by these moves and the [November 15 team-by-team vacancy report](https://www.hoopsrumors.com/2026/11/nba-teams-with-open-roster-spots-20.html), not by a complete primary roster at the cutoff.
- **Press counts / later club corroboration:** The October 17 report names 15 of the 17 vacancy candidates with 14 standards. The [October 20 opening-day count](https://www.hoopsrumors.com/2026/10/nba-set-to-tip-off-2026-27-season.html) reports 433 standards and 17 open slots after final cuts; the November 15 report still lists 15 of the same clubs with a slot. Chicago's club announcement says it [filled all 18 roster spots by adding Orlando Robinson on November 13](https://www.nba.com/bulls/news/bulls-sign-orlando-robinson). Neither the press counts nor a later signing substitutes for an official dated roster at the cutoff.

| Team | Candidate standard | Date-backed standard | Standard provisional | Standard vacancy evidence |
| --- | ---: | ---: | ---: | --- |
| BOS | 14 | 5 | 9 | 1, dated press |
| CHI | 14 | 7 | 7 | 1, dated press; later club fill |
| CLE | 14 | 4 | 10 | 1, dated press |
| DEN | 14 | 2 | 12 | 1, dated press |
| HOU | 14 | 5 | 9 | 1, press + official movement |
| IND | 14 | 4 | 10 | 1, dated press |
| MIA | 14 | 6 | 8 | 1, dated press |
| MIN | 14 | 14 | 0 | 1, official roster |
| NYK | 14 | 3 | 11 | 1, dated press |
| OKC | 14 | 14 | 0 | 1, official roster |
| ORL | 14 | 14 | 0 | 1, official roster |
| PHI | 14 | 5 | 9 | 1, dated press |
| PHX | 14 | 4 | 10 | 1, press + official movement |
| POR | 14 | 14 | 0 | 1, official roster and waiver |
| SAC | 14 | 14 | 0 | 1, official roster |
| SAS | 14 | 4 | 10 | 1, dated press |
| TOR | 14 | 14 | 0 | 1, official roster |
| ATL | 15 | 9 | 6 | None indicated; class evidence incomplete |
| BKN | 15 | 6 | 9 | None indicated; class evidence incomplete |
| CHA | 15 | 15 | 0 | 0, official roster |
| DAL | 15 | 8 | 7 | None indicated; class evidence incomplete |
| DET | 15 | 2 | 13 | None indicated; class evidence incomplete |
| GSW | 15 | 15 | 0 | 0, official roster |
| LAC | 15 | 4 | 11 | None indicated; excludes Wesley |
| LAL | 15 | 3 | 12 | None indicated; class evidence incomplete |
| MEM | 15 | 15 | 0 | 0, official roster |
| MIL | 15 | 15 | 0 | 0, official roster |
| NOP | 15 | 15 | 0 | 0, official roster |
| UTA | 15 | 7 | 8 | None indicated; class evidence incomplete |
| WAS | 15 | 15 | 0 | 0, official roster |
| **Total** | **433** | **262** | **171** | **6 official-roster vacancies; 11 with weaker support** |

**Remaining evidence gaps (not blockers for the working baseline):** 11 vacancies lack official roster support near the cutoff, and club/league records do not establish complete continuity from the last reference game to the cutoff. The 171 assumed standards remain provisional; promote them only when positive official class evidence is found. Do not fill a slot from a later roster or treat a partial movement log as proof of continuity.

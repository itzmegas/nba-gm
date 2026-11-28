# Real dated game initialization

Modern games must initialize from a versioned dataset matching the selected cutoff, not from live rosters combined with an earlier calendar date. This work is in progress; the new selector is not connected to game creation.

## MVP contract reconciliation policy

Use one bounded review pass for material cap discrepancies; do not repeat
league-wide comparisons to fill every historical gap. This policy is documented,
not implemented, and does not admit financial data to an opening snapshot.

| Case | MVP rule |
| --- | --- |
| Confirmed two-way | Model a one-year contract at 50% of the season's zero-years-of-service minimum (full-season reference: $678,882 for 2026–27). Charge $0 against the salary cap while the contract remains two-way. This is a contract-class rule, not a conversion of a missing provider value to zero. Omit individual proration and guarantee schedules; Udeh's reported $91,000 guarantee is not a universal default. See the [NBA–NBPA CBA](https://nbpa.com/cba). |
| Standard contract with one matching row | Prefer Basketball Reference (B-Ref). Use ESPN Core only for a genuine gap after verifying player identity and the linked season. Compare sources only for the same contract and financial measure; keep base salary and cap hit separate. An unlabeled or ambiguous `salary` is not a confirmed cap hit. |
| Waiver, buyout, or multiple payroll rows | Separate the player's active contract from any retained obligation, by team and season. Do not sum or discard rows automatically. Check one additional dated source if the discrepancy is **$2 million or more** or could change a team's ability to make a signing or use an exception. This threshold is an MVP review policy, not an NBA rule. |

If the extra check does not resolve a charge, record an **estimate** only when
there is evidence for one, and record its basis. Otherwise leave the charge
**pending**, not zero. Do not show exact cap room when it depends on an
unresolved or estimated material charge.

**Example — Klay Thompson:** Miami's $5.6 million for 2026–27 is a candidate
for the active contract. Dallas's retained charge is separate and remains
pending: neither B-Ref's $23.06 million annual column nor the $17.46 million
pre-buyout amount shown by ESPN Core establishes Dallas's post-buyout charge.

Evidence: [opening roster analysis](OPENING_ROSTER_ANALYSIS.md),
[ESPN Core pilot](../data/real-scenarios/2026-27/2026-11-18-espn-core/requests.jsonl),
and [14-case follow-up](../data/real-scenarios/2026-27/2026-11-18-espn-core-followup/requests.jsonl).
The November observations are not evidence of what was in force at the opening
cutoff; ESPN roster and Core are not independent confirmations.

## Current Today policy and endpoint probe

User direction, November 17, 2026 supersedes the earlier Today deferral below:
prioritize standard-player rosters and use the official G League tracker for two-way
membership even when other trackers disagree. This is an accepted membership
approximation, not approval to invent individual contract guarantees or missing
financial charges. The first-of-month snapshot policy below supersedes the
proposed several-day lag.

Probe the public NBA endpoints without installing Python dependencies:

```bash
.venv/bin/python scripts/probe_nba_endpoints.py --season 2026-27 --timeout 10
# Optionally supply a known current-season game ID to test boxscore independently:
.venv/bin/python scripts/probe_nba_endpoints.py --season 2026-27 --game-id YOUR_GAME_ID --timeout 10
```

The project also has an existing `.venv`. With `nba_api==1.12.0` installed,
use the client's own transport instead of the raw HTTP probe:

```bash
.venv/bin/python scripts/probe_nba_endpoints.py --sdk --season 2026-27 --timeout 10
```

SDK mode requests the stats schedule and a boxscore, not the separate raw CDN
schedule. It does not run the ingestion scripts, read `.env.local`, or access
Supabase. The raw HTTP mode remains available without `nba_api`.

The script requests the season-specific stats schedule, the current CDN schedule,
and a CDN boxscore. Without `--game-id`, it selects a final game from a successfully
retrieved schedule when available, otherwise a scheduled game. The CDN schedule is
not season-selectable; a season mismatch is reported as failure.

Each request prints one JSON diagnostic with observation time, URL, status and
basic payload summary. Exit code 1 means at least one request failed or was skipped;
successful responses remain visible. There are no retries, credentials, database
access or browser-header spoofing. Files are written only with `--output-dir`.
Timeout is per socket operation,
not a guaranteed whole-run deadline. A successful probe is not full dataset
validation or proof that a final result was already final at an earlier cutoff.

Offline checks:
`TMPDIR=/tmp/opencode PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m unittest discover -s scripts -p test_probe_nba_endpoints.py`.

Observed November 17, 2026, with `--timeout 10 --game-id 0022000181`:
the stats schedule timed out; CDN schedule and boxscore returned HTTP 403.
The boxscore ID is the upstream documentation's historical example, not a
2026-27 game. No current-season payload was obtained or admitted. Five offline
tests passed, and the existing Vitest suite passed 149 files / 1,254 tests.
Biome still reports only the pre-existing `.engram/manifest.json` formatting error.

The installed client was subsequently upgraded from 1.11.4 to **1.12.0** at the
user's request; package metadata/imports and `pip check` passed. With SDK mode,
the schedule returned **1,274 entries / 272 final statuses** for 2026-27.
The automatically selected sample `0012600009` (October 3, before season opening)
returned a final boxscore, Toronto 105 / Miami 129. These counts include entries
outside the regular-season scenario; they are not an admitted regular-season
inventory. The sample has no explicit `completedAt`. Access with the client works
despite the earlier raw HTTP failures; the cause of that difference was not
isolated. Six offline probe tests now pass.

## Captured Today sources: November 17, 2026

Actual SDK dictionaries and retrieved HTML are retained under
[`data/real-scenarios/2026-27/2026-11-17`](../data/real-scenarios/2026-27/2026-11-17).
These are **source observations, not an admitted scenario**. They do not establish
the state at the subsequently selected November 1 pilot cutoff. Capture envelopes
record the source URL, observation time, transport, SDK version when applicable,
and unchanged payload values; they are not byte-for-byte HTTP recordings.

To retain another edition, choose a **new** directory:

```bash
.venv/bin/python scripts/probe_nba_endpoints.py --sdk --season 2026-27 \
  --timeout 10 --output-dir data/real-scenarios/2026-27/NEW_EDITION
```

Existing capture files are never overwritten; collisions fail that request.
Without this option, the probe still only prints diagnostics. A file path appears
as `capturePath` after successful persistence.

| Capture | Observed content | Limitation |
| --- | --- | --- |
| `stats-schedule.json` | 1,274 entries: 67 preseason, 1,206 regular-season entries, one Cup championship; no playoffs in this edition. | Regular-season entries include six quarter/semi slots without opponents/time. Only 1,200 defined games, 80 appearances per team—not a complete 82-game inventory. |
| `cdn-boxscore-0012600009.json` | Preseason: Toronto 105 / Miami 129. | Not a regular-season result. |
| `cdn-boxscore-0022600001.json` | Regular season: Detroit 121 / Boston 113. | Final observed on November 17; no explicit completion timestamp. |
| `cdn-boxscore-0022600015.json` | Cup group: Washington 95 / Charlotte 79. | Same evidence-time limit; Cup group games do count toward regular-season standings. |
| `common-all-players.json` | NBA SDK current-season roster: 527 rows, 523 assigned to teams and four unassigned. | Current team assignment, not historical membership or standard/two-way classification. |
| `contracts-players.json` | Basketball-Reference global `#player-contracts` HTML, 462 rows. | Payroll includes rows that are not active roster contracts; amount is not automatically cap hit or annual guarantee. |
| `gleague-two-way.json` | Official tracker HTML for 2026-27, 90 player rows. | Accepted membership source; does not disclose individual salaries/guarantees. |

The direct tracker request timed out after 20 seconds; the ordinary web-fetch
tool retrieved its complete HTML, which was retained without another download.
The existing tracker parser also returns its `<td>` header as a row. The
reconciliation filters against the existing NBA team-name map, retaining 90
players and excluding that header; no incidental shared-parser change.

### Competition classification

`src/infrastructure/schedule/nbaScheduleSource.ts` validates the capture and
preserves separate regular season, preseason, playoffs and Cup-final phases.
It uses the provider's labels/subtypes for Cup stages and preseason, together
with the [documented NBA game-ID namespaces](https://github.com/swar/nba_api/blob/master/docs/ai_agents.md)
for regular season (`002`) and playoffs (`004`), rather than guessed dates or
week numbers. Unknown/conflicting phases and duplicate identities are rejected.
`TBD` times remain null; unresolved opponent IDs remain flagged, not invented.

The [official 2026 Cup rules](https://www.nba.com/news/nba-cup-101), updated
October 28, explicitly count Group Play, Quarterfinals and Semifinals in
regular-season standings, excluding the Championship. This capture contains
60 group fixtures and six unresolved knockout slots, plus the excluded final.
It has **205 regular-season Final statuses**, not 272 regular-season results.

Final observations are retained as `finalObservedAt`, never as `completedAt`.
All these captures were collected **after** November 17 midnight New York.
They cannot alone prove a Final status before that midnight, much less before
an earlier lagged cutoff. A multi-day lag does not itself supply historical
evidence; retain dated final reports or earlier captures where required.

### Current roster/contract reconciliation

`roster-contract-reconciliation.json` is a one-off offline diagnostic, not
an admitted roster or financial ledger. It reuses the existing team mapping,
`canonicalizePlayerName`, team-qualified identity reconciler and B-Ref parser.
For this offline inspection only, the global HTML was split into team-filtered
tables in memory; generated per-team parser metadata is **not** asserted as
provenance. The original global capture remains the source.

- **418** NBA roster players match contract rows without curated exceptions.
  One overlaps the official two-way list: Pete Nance (MIL), whose B-Ref row
  shows $2,537,526. Keep the approved official two-way membership, but do not
  silently adopt this conflicting payroll amount as his two-way salary.
- **87/90** official tracker names match NBA membership on the same team.
  The other three are Keshon Gilbert, Trey Alexander and the spelling
  `Ernest Udeh, Jr.` versus `Ernest Udeh Jr.`; these are discrepancies/identity
  work, not authority to replace the official two-way list.
- **19** roster records neither match a contract nor exactly match the tracker.
  They are not 19 missing salaries: eight are name/suffix leads (including
  Udeh), six are duplicate-payroll identity blockers, and five have no matching
  contract row in this capture.

| Concrete gap | Records | Next evidence needed |
| --- | --- | --- |
| No corresponding current contract row | Orlando Robinson (CHI), Quenton Jackson (IND), Dylan Cardwell (SAC), Tony Bradley (UTA), Tristan Vukčević (WAS) | Contract class and actual terms; absence is not zero salary or proof of a standard contract. |
| Name/suffix mismatch | Christian Anderson/Jr., Jimmy Butler/III, Ronald/Ron Holland/II, DaRon Holmes/II, GG Jackson/II, Bobby Portis/Jr., Robert Williams/III; Udeh punctuation | Corroborated provider identity, not fuzzy automatic matching. |
| Multiple payroll rows for one player | Beal, Caldwell-Pope, Lillard, Prosper, Thompson; Isaac has two Orlando rows | Distinguish active contract from retained/replaced obligations before projecting financial state; do not deduplicate away liabilities. |
| Blank remaining-guaranteed total | 25 B-Ref rows, itemized in the diagnostic | Actual protection evidence; a blank is null, not zero or fully guaranteed. |
| Two-way/payroll conflict | Pete Nance (MIL), official two-way versus B-Ref $2,537,526 | Actual current two-way terms; membership policy does not authorize a financial guess. |

All 462 parsed rows contain a 2026-27 salary cell, but this does not resolve the
unmatched roster records. Future blank cells, annual guarantees, bonuses, cap
adjustments and retained obligations remain distinct unknowns. No missing value
was converted to zero and no financial approximation was added.

### Source freshness and dated reconciliation

**Atlanta and Utah now have dated explanations for the captured discrepancies.**
This is factual reconciliation, not a rewritten capture or admitted scenario.
The official team announcements, NBA statistics endpoint and G League tracker
are separate sources; “official NBA data” does not imply one update cadence.

| Case | Retrieved dated evidence | Captured discrepancy and disposition |
| --- | --- | --- |
| Atlanta: Rafael Castro / Keshon Gilbert | [Hawks announcement](https://www.nba.com/hawks/news/atlanta-hawks-sign-rafael-castro-to-a-two-way-contract), November 16, **18:41 EST = 23:41 UTC**: “have signed” Castro to a two-way contract. [Hoops Rumors](https://www.hoopsrumors.com/2026/11/hawks-to-waive-gilbert-sign-castro-to-two-way-deal.html) distinguishes its November 15 **plan** from the November 16 update: signing official, Gilbert placed on waivers. Parent retrieved both bodies. | November 17 G League capture still lists Gilbert, not Castro; NBA stats capture lists neither. [ESPN Atlanta roster](https://www.espn.com/nba/team/roster/_/name/atl/atlanta-hawks), retrieved November 17, includes Castro. **Closed fact:** Castro's two-way signing is confirmed, not merely rumored; the older lists do not reflect it. Gilbert's waiver is reported as executed, not proof of clearance or elimination of financial obligations. |
| Utah: Trey Alexander | [Jazz announcement](https://www.nba.com/jazz/news/utah-jazz-waive-trey-alexander), November 16, **15:30 MST = 22:30 UTC**: “have waived two-way guard Trey Alexander.” Parent retrieved the official body; researcher also retrieved [Hoops Rumors confirmation](https://www.hoopsrumors.com/2026/11/jazz-waive-trey-alexander.html). | G League capture still lists Alexander; NBA stats and [ESPN Utah roster](https://www.espn.com/nba/team/roster/_/name/utah/utah-jazz) omit him. **Closed fact:** Utah announced his waiver before the capture. Clearance/effective financial treatment is not established or zeroed. |
| Utah: Kobe Bufkin | Researcher retrieved the [official two-way signing](https://www.nba.com/jazz/news/utah-jazz-sign-kobe-bufkin-to-two-way-contract), October 24, **10:30 MDT = 16:30 UTC**. The current [Hoops Rumors tracker](https://www.hoopsrumors.com/2026/07/2026-27-nba-two-way-contract-tracker.html) also lists Bufkin. | NBA stats, ESPN and the saved G League capture include Bufkin. **Closed fact:** there is a completed two-way signing, not only the earlier October 21 proposal. Do not describe this as Alexander being replaced by Bufkin: these are separately dated events. |

The immutable observations used above are:

| Surface | Observation | Atlanta / Utah evidence |
| --- | --- | --- |
| NBA `CommonAllPlayers` capture | November 17, `09:28:43.622969Z` | Atlanta 17 players, neither Gilbert nor Castro; Utah includes Bufkin and omits Alexander. |
| Official G League capture | November 17, `09:29:46.208678Z` | Gilbert and Alexander still listed; Castro absent. Direct inspection confirms Utah's trio is Alexander, Bufkin and Harrison Ingram. |
| ESPN current roster bodies | Retrieved November 17; first update instant not available | Atlanta includes Castro; Utah includes Bufkin and omits Alexander. Current state is not an as-of API. |

From the displayed publication times to the G League observation, the signing
was still unreflected about **9h48m later** in Atlanta, and the waiver about
**10h59m later** in Utah. These are observed stale intervals at minute precision,
**not** the exact refresh delay, a median, a maximum or a guaranteed SLA. The
first time the tracker caught up is unknown. Hoops Rumors' article time is not
used to calculate a publication-speed advantage: announcements, reports and
mutable article headers need not use the same clock or update semantics.

**Concrete remaining gaps:**

- Utah's third two-way slot is not closed by the Alexander waiver alone.
  The [November 16 report](https://www.hoopsrumors.com/2026/11/jazz-to-sign-jonas-aidoo-on-two-way-contract.html)
  described a plan. Utah [officially announced Aidoo's completed signing](https://www.nba.com/jazz/news/utah-jazz-sign-jonas-aidoo-to-two-way-contract)
  on November 17 at **11:30 MST = 18:30 UTC**, after both saved November 17 observations.
- [Hawks' human roster page](https://www.nba.com/hawks/roster) returned loading
  placeholders in the retrieved body. That is an inspection limit, not proof
  that the page excludes Castro or that all NBA pages lag.
- No individual financial terms or waiver clearance were established here.
  The Pete Nance payroll/two-way conflict above remains open.

No fixed multi-day lag is selected from these two examples. A lag alone does
not repair stale membership or reconstruct a historical roster. The accepted
G League approximation remains the implementation policy; the dated facts
above must stay visible as reconciliation evidence, not be erased to make
the sources agree. No source-policy override, fallback code, payload mutation
or game initialization change was applied in this documentation pass.
Apply any dated fact to a selected scenario only when its effective bound
supports that cutoff; publication is not an invented exact transaction time.

For the November 1 cutoff, the [Atlanta](https://statsdmz.nba.com/pdfs/20261031/20261031_ATLNOP.pdf)
and [Utah](https://statsdmz.nba.com/pdfs/20261031/20261031_PORUTA.pdf) gamebooks
support 15 standard and three two-way players each. Atlanta's two-way players
were RayJ Dennis, Keshon Gilbert (`1642933`) and Jalen Wilson; Utah's were Trey
Alexander (`1641725`), Kobe Bufkin and Harrison Ingram. Castro and Aidoo were
later arrivals. See the [league-wide roster audit](REAL_SNAPSHOT_ROSTERS_2026-11-01.md)
for the remaining validation checklist.

### Remaining integration seam

The catalog is not passed into `useCreateGame` yet. It still needs admitted
NBA-ID-to-local-UUID bindings, the chosen cutoff and sufficient historical
result/membership evidence, resolved Cup-dependent fixture policy, financial
reconciliation, and atomic per-game scenario persistence. Reuse
`prepareRealSchedule` for results/standings; do not write another win/loss
aggregator. Historical creation and existing saves are untouched.

## Approved cutoffs

- **Today MVP:** first day of the month at `00:00 America/New_York`. The first
  pilot candidate is November 1, 2026 (`2026-11-01T04:00:00Z`).
  [Basketball-Reference team payrolls](https://www.basketball-reference.com/contracts/BOS.html)
  say “Salaries are updated monthly” without specifying a day or hour. The first
  day is our convention, not a verified provider timestamp. Use the same cutoff
  for rosters, contracts, results, and standings, and include only results proven
  final strictly before it. This supersedes creation-day midnight for the MVP;
  the selector is not yet wired to the monthly policy.
- **Season start:** midnight America/New_York on the official season opening date. For the supported 2026-27 scenario: `2026-10-20T04:00:00Z`.

An observation timestamp is not a historical effective timestamp. A game marked Final when fetched after midnight might still have been in progress at midnight. Do not substitute scheduled tip time, elapsed regulation time, or an arbitrary delay for evidence of completion.

## Implemented: normalized regular-season schedule projection

`src/application/games/prepareRealSchedule.ts` validates a normalized local snapshot and projects initial games and standings together. It does not fetch data, persist a game, certify source assertions, establish league-wide completeness, or admit a complete roster/financial scenario.

The caller supplies the expected season year and cutoff. The snapshot requires:

| Field | Meaning |
| --- | --- |
| `version` | Nonempty snapshot version retained in the projection. |
| `seasonYear` | Season starting year, matching the requested scenario. |
| `cutoffAt` | Effective scenario instant, matching the requested cutoff. |
| `observedAt` | Observation instant, no earlier than the cutoff or any supplied completion time. |
| `sourceUrl` | HTTP(S) provenance for the admitted normalized dataset; not automatically fetched or authenticated. |
| `teamIds` | Unique local team UUIDs, including teams without completed games. |
| `games` | Nonempty list of uniquely identified, explicitly classified regular-season fixtures. |

Each game requires `sourceGameId`, `competitionPhase: "regular_season"`, `scheduledAt`, `homeTeamId`, `awayTeamId`, and nullable `completedAt`, `homeScore`, `awayScore`. An optional `finalObservedAt` records when reliable evidence already showed Final; it is an upper bound, **not** the exact completion time. A completed game requires both non-tied, nonnegative integer scores and at least one of those evidence fields between scheduled tip time and snapshot observation. If both are present, completion must not follow the final observation. Team IDs must belong to the snapshot and opponents must differ. Duplicate games/teams and other competition phases are rejected rather than silently counted.

The projection preserves fixture identity and tip time. With no exact completion time, only a final observation **strictly before** cutoff admits the result. Evidence at or after cutoff omits results, scores and evidence from the projected fixture; standings count exactly the retained results. An actual `completedAt` still takes precedence when supplied and valid. An admitted observed-only result retains `finalObservedAt` and has **no** invented `completedAt`. Other fixtures remain scheduled. This is not proof that every earlier game has sufficient evidence; the caller must block incomplete scenario admission. Resuming/replaying games in progress is not implemented. Inputs are not mutated on success or rejection.

Test fixtures are authored synthetic examples, not retrieved NBA evidence. A structurally valid input does not prove the truth of its timestamps, classification, completeness, or provenance.

## Point 4: November 1 offline coherence

**The working components agree at the NBA identity level; this audit alone does not admit the snapshot.** The audited candidate is `nba-today-2026-11-01`, season `2026-27`, effective `2026-11-01T04:00:00Z` (November 1, 00:00 in `America/New_York`). This version names the exact inputs checked together below, not an upstream edition shared by the sources. In particular, the November 17 capture is an observation, not the effective cutoff.

| Component pinned to the offline candidate | SHA-256 |
| --- | --- |
| [Roster candidate](../data/real-scenarios/2026-27/2026-11-01/roster-candidate.json) | `26fea5988436d341e7c95e8d7c630618f38d4925b98a9eddb2032016ce47a878` |
| [Accepted working finance report](REAL_SNAPSHOT_FINANCES_2026-11-01.md#point-2-working-financial-baseline-accepted) | `079e3f13a9f2c47ac170cca1868398909266d240e9e05169890d0d7b3961ef59` |
| [November 17 schedule capture](../data/real-scenarios/2026-27/2026-11-17/stats-schedule.json) | `a2d48a5467cb6446cf7c48db36017a52c0eeabb6e44d7bdf50069b4f47e02ec5` |
| [November 1 result evidence](../data/real-scenarios/2026-27/2026-11-01/result-evidence.json) | `d97c98511ca9160a3561775e623f83b7a7251612cdb14d7c1a422517cbd62bac` |

- **Teams and rosters:** all 30 NBA team ID/abbreviation pairs agree across the roster, resolved schedule, latest box-score records and static team seed. All 523 roster NBA person IDs point to the same team's latest admitted game and exact end timestamp across 17 reference games. This confirms the linkage, not uninterrupted membership or the provisional classifications in the [roster report](REAL_SNAPSHOT_ROSTERS_2026-11-01.md).
- **Finance:** the 30 report rows match the roster's standard-player counts team by team (433 total; 89 two-way and one hardship are separate). The 421 agreements are matches of published figures, not verified cap charges. The local report is not an importable player/contract or team ledger. Preserve provisional and unknown values, retained obligations and disputed figures; do not make unresolved room available when it could change transaction legality.
- **Results and standings:** `prepareRealSchedule` projected 88 completed games (10 Cup group games; 87 exact end times, one observed-only) and 1,112 scheduled games with no scores or final timestamps. All 30 win/loss records match both the latest box-score records and the [results report](REAL_SNAPSHOT_RESULTS_2026-11-01.md#standings-at-the-cutoff), totaling 88 wins and 88 losses. No separate standings calculation was used.
- **Future calendar:** the pinned edition has 1,200 resolved regular-season fixtures (80 per team). Four Cup quarterfinal and two semifinal rows have neither assigned opponents nor a tip time; other Cup-dependent regular-season assignments and later revisions are not supplied by this edition. The Championship does not count. Do not manufacture missing fixtures or call this an 82-game calendar.

The audit used deterministic UUID-shaped values in memory solely to call `prepareRealSchedule`. They are **not** local bindings. An NBA game ID remains a source key, and NBA team/person IDs remain separate from `teams.id`/`players.id`. The [schema](../scripts/schema.sql) assigns local UUIDs independently; the [seed](../scripts/seed-teams.ts) supplies NBA IDs, not those UUIDs. No authoritative team or player crosswalk was available in the offline inputs.

**Separate steps toward a playable pilot:**

1. Freeze a runtime-readable manifest and normalized roster/contract/financial inputs for the same version, cutoff and teams. Carry evidence and unknowns explicitly; no live roster or payroll fallback, and no legality decision based on unresolved amounts.
2. Resolve and validate one-to-one NBA team/person ID bindings to local UUIDs. Handle missing or conflicting identities explicitly; never use the audit UUIDs, ESPN IDs or name-only matches as local keys.
3. Initialize the bound roster, working finances and real base schedule/results/standings atomically per new game. Keep existing saves unchanged. Complete the post-cutoff calendar separately using the [agreed Cup policy](REAL_SNAPSHOT_RESULTS_2026-11-01.md#cup-fixtures-after-the-cutoff): use each save's results for pending matchups, not real matchups decided after the cutoff. Settings and activation are separate again.

**Checks:** offline assertions over the four pinned inputs plus the roster/results reports and static seed; 59 focused Vitest tests passed with `bun run test -- tests/application/games tests/infrastructure/schedule`. No sources were fetched again.

### T6 delivery 1: candidate manifest

The [manifest](../data/real-scenarios/2026-27/2026-11-01/manifest.json) records the version, season, cutoff, 30 NBA team IDs, and the paths and SHA-256 digests of the inputs. `validateTodaySnapshotPackage` takes the manifest and raw input bytes without reading the filesystem or reaching the network. It rejects missing/changed inputs, an incompatible cutoff, and missing or mismatched NBA teams in the roster, resolved schedule, or result records.

Passing this check means **the offline candidate is consistent**, not that it is admitted to game creation. The finance report is required for a full local package check and is verified as evidence bytes only. It is not a normalized ledger. The schema does not resolve UUIDs, complete Cup fixtures, or initialize a game. Checksums detect changes against the manifest; they do not authenticate the underlying sources.

Run the reproducible regression with `bun run test -- tests/infrastructure/schedule/todaySnapshotPackage.test.ts`. It uses the saved JSON inputs and substitutes fixture bytes for the finance report. To audit all actual inputs, from the repository root load the listed files from this trusted checkout:

```bash
bun run - <<'TS'
import { readFileSync } from "node:fs";
import { validateTodaySnapshotPackage } from "@/infrastructure/schedule/todaySnapshotPackage";
import manifest from "./data/real-scenarios/2026-27/2026-11-01/manifest.json";

const inputs = Object.fromEntries(
  Object.entries(manifest.inputs).map(([key, { path }]) => [key, readFileSync(path)])
);
console.log(validateTodaySnapshotPackage(manifest, inputs).version);
TS
```

### T6 delivery 2: working financial baseline

The same candidate now uses manifest **schema 2**, requiring the saved [November B-Ref capture](../data/real-scenarios/2026-27/2026-11-17/contracts-players.json) and the reviewed [finance facts](../data/real-scenarios/2026-27/2026-11-01/finance-facts.json). Schema 1 still checks the original four pins without claiming normalized finance. The finance report remains pinned as source evidence, not interpreted as a ledger.

`prepareTodaySnapshotFinance` structures the working baseline offline for **30 teams and 523 roster players**. It keeps B-Ref published figures separate from base salary, cap charge, protection, and known options. The 422 uniquely matched standard-player figures come from the later November capture; the October body is not retained, so this check does **not** independently reproduce the report's 421 historical agreements. Ambiguous, duplicate or different-team payroll rows cannot supply an active figure. The seven reviewed B-Ref aliases are provider links, not local UUIDs.

- Finance facts pin each abbreviation to its verified NBA team ID. A swapped ID is rejected even if the package still contains the same set of 30 IDs.
- `supported` describes evidence for that specific field; `provisional` marks estimates or continuity/field uncertainty. `unknown` carries `null` and, when itemized, source alternatives. Examples: Conley's cash and cap differ and his guarantee remains unknown; Coby White's three source figures stay distinct.
- Two-way statuses carry the adopted cap exclusion (`0`), not inferred individual cash or protection. Wesley's hardship salary and cap charge stay separate. Retained obligations are attributed separately (e.g. Isaac's old Orlando deal and Lillard's Milwaukee charge); later team aggregates and hard-cap leads are labeled observations, not added to an active or retained total.
- No team has a verified complete ledger or computed spending room. This artifact alone cannot authorize financial transactions or initialize a game. Unstructured leads and additional terms remain in the linked evidence; the output does not assume that the listed facts exhaust each contract.

Run `bun run test -- tests/infrastructure/contracts/todaySnapshotFinance.test.ts tests/infrastructure/schedule/todaySnapshotPackage.test.ts` for the direct projection and package checks.

### T6 delivery 3: NBA-to-local identity audit

**Verified for the November 1 pilot in the destination catalog.** After explicit authorization, one transaction filled 94 missing NBA IDs without changing the existing UUIDs and added Michael Ajayi as an inactive catalog identity with no team and a database-generated UUID. It did not change any saved game or roster assignment.

A fresh destination export verified all 30 teams and 523 players for `2026-11-01T04:00:00Z`. The documented command exited 0:

```json
{"status":"bound","expected":{"teams":30,"players":523},"blockers":[]}
```

This verification is specific to the destination catalog. Keep its UUIDs and mappings outside the portable snapshot manifest. It does not admit or activate the scenario.

`auditTodayIdentityBindings` takes the already validated November 1 roster and an optional catalog export. Supply only `teams: [{ id, nba_id, abbreviation }]` and `players: [{ id, nba_id }]` from the intended destination. The join uses `nba_id` only; players with `nba_id: null` cannot be matched by ESPN ID or name. It does not use current team ownership to rewrite the cutoff roster. A missing export, missing ID, repeated NBA ID, reused UUID within the same entity type, or mismatched team abbreviation blocks the audit. A malformed export fails validation; no partial binding is returned.

With a trusted export from the intended destination, run this from the repository root. Omit `NBA_LOCAL_CATALOG_EXPORT` to report that no catalog was supplied:

```bash
bun run - <<'TS'
import { readFileSync } from "node:fs";
import { auditTodayIdentityBindings } from "@/infrastructure/playerIdentity/todaySnapshotIdentityBindings";
import { validateTodaySnapshotPackage } from "@/infrastructure/schedule/todaySnapshotPackage";
import manifest from "./data/real-scenarios/2026-27/2026-11-01/manifest.json";

const inputs = Object.fromEntries(
  Object.entries(manifest.inputs).map(([key, { path }]) => [key, readFileSync(path)])
);
validateTodaySnapshotPackage(manifest, inputs);
const path = process.env.NBA_LOCAL_CATALOG_EXPORT;
const catalog = path ? JSON.parse(readFileSync(path, "utf8")) : undefined;
const { status, expected, blockers } = auditTodayIdentityBindings(
  JSON.parse(inputs.roster.toString("utf8")), catalog
);
console.log(JSON.stringify({ status, expected, blockers }));
process.exitCode = status === "blocked" ? 1 : 0;
TS
```

The command reports all unresolved NBA IDs without printing local UUIDs. `bound` means a one-to-one match in the supplied export only; it does not authenticate the export, prove that it is current, or admit the scenario. Run `bun run test -- tests/infrastructure/playerIdentity/todaySnapshotIdentityBindings.test.ts` for the offline join tests.

### T7: private November 1 pilot initialization

The local initializer pins the validated snapshot, then creates the save, 523 roster spots and their contract evidence, 1,200 base fixtures, 88 admitted results, and 30 standings rows in one transaction. Contract facts preserve unknowns and are not exposed as a live ledger. The save stays sealed and hidden from the normal game list. Season-start creation is unchanged.

### T15: Start Today in an isolated environment

From the repository root, run `bun run --no-env-file scripts/test-nba-cup-postgres.ts`. The runner uses a disposable PostgreSQL container with networking disabled and no remote credentials. It admits the pinned November 1 snapshot only inside that container, then exercises the new-game page, owned-save read and first advance. The UI test substitutes Supabase transport; PostgreSQL enforces the authenticated role and RLS.

The modern new-game screen defaults to the existing Season start path. Start Today shows the current New York monthly cutoff and checks the private admission catalog. The catalog is empty after migration: applying the migration alone admits nothing. When a snapshot is available, the authenticated creation RPC derives the owner from the session and calls the private initializer, then activates only that new save in the same transaction. Neither API accepts snapshot bytes or an existing save to activate.

November 1 is the only admission this schema supports. Missing or stale admissions reject; no other month can reuse the November snapshot. Dated financial facts stay separate from the live ledger. The dashboard and roster do not display estimated payroll or cap room for the pilot, and the roster release and cap-checked trade controls are unavailable. Database write checks still apply; legacy financial materialization and synthetic regular-season scheduling remain blocked.

### Rebuild the November payload offline

From the repository root, use an existing private catalog export with `teams` (`id`, `nba_id`, `abbreviation`) and `players` (`id`, nullable `nba_id`). The command reads only local files. Keep both the export and output outside the repository.

```sh
bun run --no-env-file scripts/build-nba-today-snapshot.ts \
  2026-11-01T04:00:00Z "$CATALOG_JSON" > "$SNAPSHOT_JSON"
```

Only use the output on exit code `0`. Standard output contains the exact UTF-8 payload with no trailing newline; standard error reports its cutoff and SHA-256. The November digest must match `35eddf8cd96d1c8ef9de0e6540c7af88521caa66950d5ebadd5bf7bd6fe3b23f`. An unsupported cutoff exits without emitting a payload. This rebuild does not check destination team conferences or admit anything.

### Build the December candidate offline

December remains pending until the cutoff evidence exists. From the repository root, run:

```sh
bun run --no-env-file scripts/build-nba-today-snapshot.ts \
  2026-12-01T05:00:00Z "$CATALOG_JSON" "$DECEMBER_EVIDENCE_JSON" > "$SNAPSHOT_JSON"
```

If omitted, the evidence path defaults to `data/real-scenarios/2026-27/2026-12-01/evidence.json`. Use the same private catalog shape as November, adding `conference: "East" | "West"` to each team for December. The command validates the local NBA ID/UUID bindings, but never includes those UUIDs in the payload.

On success, stdout is the exact UTF-8 payload, without a trailing newline. Stderr reports `cutoffAt`, `sha256`, `evidenceSha256` and an empty `missing` list. On failure, exit code is `1`, stdout is empty and stderr reports `sha256: null`, `missing` sections and any validation `errors`. Shell redirection can still create an empty file; check the exit code before using it. A successful December payload is marked `offline-only`, not compatible with the November admission, and does not enable Start Today.

#### Prepare the December evidence index

The UTF-8 JSON index has `schemaVersion: 1`, `season: "2026-27"` and `cutoffAt: "2026-12-01T05:00:00Z"`. Each section below has `asOf` equal to the cutoff and a nonempty `sources` list of `{url, observedAt, file, sha256}`. Put the original capture files beside the index. `file` is a plain filename and `sha256` hashes the original bytes. Each section needs at least one observation at or after the cutoff closing its coverage.

| Section | Normalize from the captured evidence |
| --- | --- |
| `roster` | `teams`: NBA ID, abbreviation and conference. `players`: NBA person ID, NBA team ID and `rosterClass` (`standard`, `two-way` or `hardship`). Use dated team/NBA rosters and G League two-way evidence. |
| `movements` | `from: "2026-11-01T04:00:00Z"` and `rows` in effective order. Each row has `nbaPersonId`, `effectiveAt`, and `before`/`after` with `nbaTeamId` and `rosterClass` (or `null` for absence). Reconcile the official transaction log and team announcements through the December cutoff. |
| `finance` | `active`: one row per roster `nbaPersonId` with `baseSalaryUsd`, `capChargeUsd` and `guaranteedUsd`; `retained`: one row per `nbaTeamId` with `amountUsd`. Use dated terms and supporting captures; every unknown amount is `null`, never an assumed zero. These are 2026–27 facts, not a spendable ledger. |
| `schedule` | `fixtures`: `sourceGameId`, `scheduledAt`, `homeNbaTeamId`, `awayNbaTeamId`, `cupStage` (`group`, `quarterfinal` or `null`), and `assignmentKnownAt`. Verify the NBA calendar, with all 1,200 base fixtures and the 26 assigned December slots. Set `assignmentKnownAt` to the supported pre-cutoff announcement bound for additions; use `null` when unavailable for base fixtures. Omit placeholders, the championship and unassigned future Cup rounds from this regular-season list. |
| `results` | `games`: one row for each fixture with a tip strictly before cutoff. Give `sourceGameId`, `status`, `observedAt`, and a matching `sourceUrl`. A `Final` also needs `completedAt` (or `null`), `homeScore`, `awayScore` and `regulation` (`homeRegulation` and `awayRegulation` for Cup group games; otherwise `null`). `NotFinal` needs an observation at or after cutoff, without a score. Use official NBA results, statuses and box scores. |
| `standings` | `teams`: `nbaTeamId`, `wins`, `losses`, and official `conferenceRank`. The command reconstructs records, checks the conference order and keeps the published ordering for equal winning percentages. |
| `cup` | `quarterfinals`: the four published fixtures, in the schedule shape above. `championship`: `sourceGameId: "0062600001"` and `scheduledAt` only, not opponents. The validator recomputes Group Play, qualifiers, seeds and hosts; checks round IDs and published Eastern dates; and leaves four later regular-season assignments pending. An unresolved qualification or seeding draw blocks this build. |

`observedAt` records when a source was seen; it is not `effectiveAt` or `completedAt`. Without a proven completion time, a Final needs a matching source URL and observation time from before the cutoff. `NotFinal` likewise needs a matching capture at or after the cutoff. A proven finish exactly at the cutoff does not count. Review the raw evidence against the normalized rows before running: the command verifies file digests and cross-checks the normalized facts; it does not fetch sources or authenticate their claims. It reuses only the pinned November baseline roster for replaying changes, the 1,200 base fixture identities and published Cup schedule facts, and the final 2025–26 tiebreaker records. It does not use the November payload, November standings or November financial values in place of December evidence.

## NBA Today roster selection by monthly cutoff

**Use a validated roster snapshot for new games only.** The prepared November 1 roster (`2026-11-01T04:00:00Z`) is the pilot baseline. Legacy ESPN team assignments in Supabase are not evidence of who was on a roster at that cutoff.

1. For a new Today game, use the first day of the current month at `00:00 America/New_York` as the cutoff.
2. If a validated roster snapshot exists for that exact cutoff, reuse it and pin its version to the new game.
3. If no validated snapshot exists for that cutoff, collect and verify the new period's roster before saving and using it. A live roster retrieved days later is not proof of who was on the roster at the cutoff. If the evidence is insufficient, do not initialize the game with a roster from another period.

Replacing the starting roster does not replace the shared player catalog. Preserve existing saves and player UUIDs; reuse a UUID only when its identity is verified. See the [T6 delivery 3 audit](#t6-delivery-3-nba-to-local-identity-audit) for the verified destination bindings.

The Today availability and creation RPCs use the database clock for this cutoff. The isolated fixture can hold that clock at the November 1 pilot; the application cannot override it.

## Pending: additional monthly admissions and verified finances

For the November 1 Today pilot, [Point 3: schedule, results and standings](REAL_SNAPSHOT_RESULTS_2026-11-01.md) records the verified offline reconstruction: 88 results before the cutoff and 30 team records. It does not certify a complete future calendar or authorize initialization.

1. Obtain verified dated rosters, contracts and financial inputs for each admitted scenario. Current ESPN roster acquisition has no as-of-date parameter. Preserve the approved Boston approximations without silently extending them to other missing facts or teams.
2. Obtain a real regular-season schedule and completion evidence sufficient to reconstruct results at the cutoff. Verify NBA Cup/final/All-Star classification instead of inferring eligibility from a guessed game-ID pattern.
3. Before enabling financial operations for Today, verify the missing ledger inputs and the authoritative transaction rules. Do not rewrite existing saves.

### Source checks on November 12, 2026

- The official [NBA CDN schedule](https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json) request timed out. The public ESPN scoreboard request for `20261111` returned HTTP 403. No credential use, access bypass or identity spoofing was attempted.
- Upstream [ScheduleLeagueV2 documentation](https://github.com/swar/nba_api/blob/master/docs/nba_api/stats/endpoints/scheduleleaguev2.md) describes schedule/status fields. It does not establish an actual completion timestamp or prove that a downloaded season is complete.
- Upstream [live play-by-play documentation](https://github.com/swar/nba_api/blob/master/docs/nba_api/live/endpoints/playbyplay.md) describes per-action `timeActual`. Exact final-buzzer semantics and corrected/late-entered actions remain unverified; do not automatically equate the last action with authoritative completion.

No usable dated modern roster dataset or verified live game payload was obtained in this pass. A versioned local dataset with admitted evidence can unblock development without a live provider; its assertions still need verification before it is presented as real NBA state.

### Public archive follow-up, November 12, 2026

The blocker remains **unavailable cutoff-complete evidence**, not proven nonexistence of NBA data. A bounded repository scan found no local dated scenario dataset.

| Candidate | Retrieved evidence | Admission limitation |
| --- | --- | --- |
| [B-Ref November results](https://www.basketball-reference.com/leagues/NBA_2027_games-november.html) | Accessible 2026-27 fixtures, scores, ET start times, game lengths and NBA Cup markers; parent independently retrieved the page. | Scheduled start plus game length is not an actual completion timestamp. Results observed after midnight do not prove final status before midnight. Phase and season completeness remain unverified. |
| [sportsdataverse roster release](https://api.github.com/repos/sportsdataverse/sportsdataverse-data/releases/tags/espn_nba_rosters) | Researcher observed 2027 assets created November 11 at approximately 12:35Z. The release is mutable and warns that ESPN rosters are scrape-time snapshots. | No October 20 capture was found; November 11 observation does not establish unchanged membership through November 12 at 05:00Z. Contract terms are not supplied by a roster capture. |
| [Deocheng dataset](https://www.kaggle.com/datasets/deocheng/nba-data-1946-2026) | Advertises an August 18, 2026 snapshot, game coverage through 2025-26 and future contract salary columns. | Future salary columns do not establish October/November 2026 roster membership. No dataset archive was downloaded or admitted. |
| [Eoin Moore dataset](https://www.kaggle.com/datasets/eoinamoore/historical-nba-data-and-player-box-scores) | Advertises 2026-27 coverage and discloses nightly upload problems. | Visible sample did not establish completion timestamps; full-file schema and coverage remain unverified, not proven absent. |
| [ESPN final recap](https://www.espn.com/nba/recap?gameId=401909967) | Researcher observed pre-midnight final reports for two November 11 games. | A final report published before cutoff can establish completion **by** publication, not the exact buzzer time. Coverage is partial and must be corroborated before admission. |

At that research stage the normalized projection required exact `completedAt`. The November 17 extension now supports distinct `finalObservedAt` upper bounds with strict-cutoff tests. Do not put publication/observation timestamps in `completedAt`; supporting the field does not admit the underlying source automatically. Opening-day results occur after the approved opening cutoff, but this does not resolve missing opening roster/contract evidence.

For additional months, the remaining acquisition targets are a dated all-team roster/contract package reconciled through the selected boundary, and completion evidence covering every candidate result. No current roster, guessed finish time, or partial all-team sample is a fallback. The working November ledger still does not authorize financial transactions.

### Opening snapshot priority and roster evidence

The user approved prioritizing a self-assembled, versioned **season-opening** snapshot, using public evidence and explicitly disclosed approximations. Today remains deferred, not cancelled. Research comes first; no additional financial default or unsupported historical membership is approved by this priority change.

The parent retrieved and text-extracted a [four-page opening-roster PDF hosted by Tucson.com](https://bloximages.chicago2.vip.townnews.com/tucson.com/content/tncms/assets/v3/editorial/7/f1/7f1cf57c-5e0b-4ec0-b8ce-5fc1ce6689b8/6ad6b8a62682f.pdf.pdf) on November 12 (HTTP 200, application/pdf, 239,123 bytes). It is dated October 19, 2026 and contains lists for all 30 teams. An NBA-controlled original has not been authenticated; retain the observed host and distinguish this candidate list from an admitted dataset.

- **Classification:** the PDF's “INACTIVE/TWO-WAY LISTS” mixes inactive standard-contract players with two-way players. Only the starred entries indicate two-way contracts. Do not discard inactive standard players.
- **Golden State:** the [official October 19 announcement](https://www.nba.com/warriors/news/warriors-announce-2026-27-opening-night-roster-20261019), published at 5:16 p.m. PDT, supplies 18 players and three explicit two-way labels. Parent inspection corroborates membership with the PDF, including inactive standard players.
- **Milwaukee:** the PDF has 17 players and omits Pete Nance. The [official October 19 release](https://www.nba.com/bucks/news/milwaukee-bucks-finalize-2026-27-opening-night-roster), published at 10:36 p.m. CDT (03:36Z October 20, before cutoff), reports Kevin Porter Jr.'s waiver request and Nance's two-way signing and lists 18 players. Publication establishes what was reported by that time, not an exact transaction-effective timestamp. Retain this discrepancy for reconciliation, rather than silently selecting the PDF.
- **Results:** the PDF schedules the first regular-season games for October 20 at 3 p.m., 7 p.m. and 9:30 p.m. ET, all after the approved opening cutoff. This supports an opening scenario without prior regular-season results; it does not certify the full schedule.

Next research: reconcile candidate membership against final dated team announcements and transactions, then attach independently sourced salaries, guarantees and options. Prior Boston salary evidence does not validate other teams. Search-only post-cutoff salary reports remain leads, not admitted historical amounts. No all-team roster/contract snapshot has yet been admitted.

### Contract research samples, November 12, 2026

Dated contract reporting can supply terms independently of the roster source. The following are **research samples, not admitted team payrolls**. The parent directly retrieved the Niang/Williams report, Anderson report and Toronto opening roster; Shead's reports were inspected by the researcher.

| Player / opening team | Reported 2026-27 terms | Evidence and remaining limits |
| --- | --- | --- |
| Georges Niang / GSW | $3,876,529 full-season salary; $1,838,009 partial guarantee at publication. Full salary if not waived on or before January 7; Exhibit 3 foot-related protection reported. | [August 27 report](https://www.hoopsrumors.com/2026/08/contract-details-niang-b-williams-watson-castro.html), plus the official opening roster above. Do not replace the full salary with the guaranteed portion or assume the reported protection has no effect. Cutoff continuity of the terms is not fully reconciled. |
| Brandon Williams / GSW | $2,625,627 full-season salary; initially non-guaranteed, with a $1.4m partial guarantee conditional on making the opening-night roster and full salary conditional on remaining under contract through January 7. | Same August 27 report and official opening roster. Preserve the roster-triggered condition; do not silently label the entire season guaranteed. Contract instrument and exact trigger-effective time were not inspected. |
| Kyle Anderson / TOR | Approximately $3.88m salary versus approximately $2.45m cap hit on a one-year minimum deal. Guarantee unspecified. | [July 2 report, updated July 6](https://www.hoopsrumors.com/2026/07/raptors-kyle-anderson-agree-to-one-year-deal.html). The retrieved body gives rounded amounts, not exact dollar figures; exact amounts require another source or a separately verified applicable scale. |
| Jamal Shead / TOR | $2,296,271 salary following a reported 2026-27 team-option exercise. A later $24m extension reportedly starts in 2027-28. | [June 25 option report](https://www.hoopsrumors.com/2026/06/raptors-exercise-2026-27-team-option-on-jamal-shead.html) and [October 1 extension report](https://www.hoopsrumors.com/2026/10/raptors-jamal-shead-agree-to-three-year-extension.html), inspected by the researcher. Do not allocate the extension total to 2026-27. |

The [official Toronto opening-roster body](https://www.nba.com/raptors/news/raptors-set-opening-night-roster-3) was directly retrieved by the parent: it explicitly states “as of October 19, 2026”, lists Anderson and Shead, and contains 14 standard players plus two marked two-way players. Its assembly history dates Anderson's acquisition July 8, whereas the secondary report says official July 6. Both precede cutoff; retain the discrepancy rather than manufacture an exact signing date.

No additional pre-cutoff archived team payroll was verified in this bounded pass. Salary, cap hit, guaranteed amount, future-season extensions and conditional guarantees must remain distinct. Unknown guarantees are not automatically zero or fully guaranteed. No new approximation policy, complete contract ledger or financial legality is established by these examples.

### Thirty-team roster survey, November 12, 2026

User direction: complete the team survey first, then compare missing evidence and decide; no additional approximation has been approved. The parent downloaded and text-extracted the four-page PDF again. The following counts include **all unstarred inactive players as standard** and **all starred players as two-way, including stars in the main roster block**. They describe the candidate PDF, not an admitted cutoff dataset. A matching count alone does not prove matching membership or contract continuity.

| Team | PDF standard | PDF two-way | Independent opening evidence inspected |
| --- | ---: | ---: | --- |
| Atlanta | 15 | 3 | Secondary report after cutoff; see November 13 follow-up |
| Boston | 14 | 3 | Secondary report dated October 20, publication hour unknown |
| Brooklyn | 15 | 3 | Pending |
| Charlotte | 15 | 3 | Pending |
| Chicago | 14 | 3 | Pending |
| Cleveland | 14 | 3 | Pending |
| Dallas | 15 | 2 | Pending |
| Denver | 14 | 3 | Official two-way signing reports only; final full list pending |
| Detroit | 15 | 3 | Pending |
| Golden State | 15 | 3 | Official list: 15 + 3; previously parent-checked |
| Houston | 14 | 3 | Secondary report: 14 + 3; full list pending |
| Indiana | 14 | 3 | October 17 independent report: 14 + 3; parent-checked |
| LA Clippers | 15 | 3 | Pending; training-camp roster is not opening evidence |
| LA Lakers | 15 | 3 | Secondary report: 15 + 3; official full list pending |
| Memphis | 15 | 3 | Official list: 15 + 3; researcher inspected |
| Miami | 14 | 3 | Pending |
| Milwaukee | 15 | 2 | Official list: 15 + 3; Pete Nance absent from PDF |
| Minnesota | 14 | 2 | Official linked PDF: 14 + 2; parent-checked November 13 |
| New Orleans | 15 | 3 | Official list: 15 + 3; researcher inspected |
| New York | 14 | 3 | Pending |
| Oklahoma City | 14 | 3 | Game-notes lead only; final full list pending |
| Orlando | 14 | 3 | Official October 16 named list: 14 + 3; parent-checked |
| Philadelphia | 15 | 2 | Pending |
| Phoenix | 14 | 3 | Pending |
| Portland | 15 | 2 | Pending |
| Sacramento | 14 | 2 | Official list: 14 + 2; parent-checked this pass |
| San Antonio | 14 | 3 | Secondary report: 14 + 3; official full list pending |
| Toronto | 14 | 2 | Official list: 14 + 2; no publication hour established |
| Utah | 15 | 3 | Pending |
| Washington | 15 | 3 | Official aggregate: 18 total, including 3 two-way; names not verified |

New official-source findings (dates below are publication times, not transaction-effective timestamps):

- **Memphis:** [October 19, 5:00 p.m. CDT release](https://www.nba.com/grizzlies/news/grizzlies-finalize-202627-opening-night-roster), before cutoff. The researcher inspected 18 entries, with Carson Cooper, Jahmai Mashack and Javon Small as two-way players, and reports of waiving Walter Clayton Jr. and Micah Peavy. Retained financial obligations and exact waiver-effective times remain unverified.
- **New Orleans:** [October 19, 4:01 p.m. CDT release](https://www.nba.com/pelicans/news/2026-27-opening-night-roster-pelicans-vs-pacers-nba-season), before cutoff. The researcher inspected 18 entries, with Malik Dia, Jaron Pierre Jr. and Julian Reese explicitly marked two-way.
- **Sacramento:** [October 19, 5:43 p.m. PDT release](https://www.nba.com/kings/news/kings-announce-2026-27-opening-night-roster), before cutoff. Parent inspection confirms 16 entries, with Leaky Black and Jonathan Mogbo marked two-way; Maxime Raynaud and Ben Simmons are unstarred, matching their classification in the PDF's inactive section. The release gives Darius Acuff Jr.'s birthdate as November 16, 2026, after publication: an apparent source error, not an approved biographical value. Do not import unrelated fields blindly.
- **Washington:** [October 19, 4:01 p.m. EDT release](https://washingtonwizards.com/news/wizards-announce-2026-27-opening-night-roster), before cutoff. The researcher retrieved an explicit total of 18, including three two-way players; the retrieved body does not establish the names. This is count corroboration only.

At the end of the November 12 pass, coverage was **30 candidate PDF team lists**, **six teams with inspected official named lists** (GSW, TOR, MIL, MEM, NOP, SAC), and **one further official aggregate** (WAS). Minnesota was then a search-only lead; the November 13 pass below supersedes that status. Public-source retrieval gaps do not prove source nonexistence. The PDF's mixed inactive/two-way sections and main-block stars are material: for example, the Clippers' three two-way players are in the main block, as are two for Oklahoma City and one for Washington.

### Targeted source follow-up, November 13, 2026

Two read-only researchers targeted six Eastern and six Western teams. The parent separately inspected Atlanta reporting and spot-checked Indiana and Minnesota. Matching counts are not full membership reconciliation; publication dates do not establish transaction-effective times.

| Team | Retrieved source and observed date | Evidence level and remaining limits |
| --- | --- | --- |
| Atlanta | [Atlanta News First](https://www.atlantanewsfirst.com/2026/10/20/breaking-down-atlanta-hawks-2026-27-roster/), October 20, 5:03 p.m. EDT, updated 7:21 p.m. | Parent fetched. Post-cutoff reporting calls it a 15-man roster, discusses inactive Henri Veesaar separately, and explicitly names RayJ Dennis, Keshon Gilbert and Jalen Wilson as two-way. Supports classification, not proven continuity to cutoff. |
| Boston | [Sports Illustrated season guide](https://www.si.com/nba/celtics/onsi/2026-27-boston-celtics-season-guide-roster-schedule-storylines-and-key-dates-01m5cry2stzs), October 20, time unknown | Researcher fetched 14 standard + 3 labeled two-way: Dillon Mitchell, Devin Carter, Amari Williams. Secondary evidence; the date alone cannot place publication before cutoff. Prior Boston approximation is not independent validation of this list. |
| New York | [Yahoo/Sporting News lead](https://sports.yahoo.com/articles/knicks-mike-brown-details-why-095828159.html); [RealGM lead](https://basketball.realgm.com/wiretap/287725/Knicks-Waive-Bruce-Brown%3B-James-Wiseman-Set-To-Make-Opening-Night-Roster) | Yahoo fetch yielded no usable roster body; RealGM's indexed October 19, 4:16 p.m. snippet suggests Bruce Brown waived and James Wiseman retained. Snippet-only transaction lead, no fetched full list or contract classification. |
| Philadelphia | [Sixers Wire/Yahoo lead](https://sports.yahoo.com/articles/complete-2026-27-philadelphia-76ers-213029408.html), October 20, time unknown | Fetch yielded title/byline/date, not a usable roster body. No count, names or pre-cutoff proof admitted. |
| Cleveland | [Official live roster](https://www.nba.com/cavaliers/roster) | Retrieved live page is not dated opening evidence; final historical list remains pending. |
| Detroit | [Official live roster](https://www.nba.com/pistons/roster) | Retrieved live page is not dated opening evidence; final historical list remains pending. |
| Indiana | [Fieldhouse Files](https://www.fieldhousefiles.com/p/pacers-waive-james-johnson-opening-night-roster-2026), October 17, time unknown | Parent fetched: 14 standard + 3 two-way (Braden Smith, Jalen Slawson, Kobe Brown). Its depth chart lists 12 standard surnames and separately lists McConnell/Furphy as out, consistent with all 14 candidate standard players. Reports James Johnson, Keba Keita and Rienk Mast waived. Secondary pre-cutoff evidence; later continuity and retained financial obligations remain unverified. |
| Oklahoma City | [Official game-notes lead](https://www.nba.com/gamenotes/thunder.pdf?date=20261015), reportedly dated October 14 | Researcher's fetch could not inspect PDF content. Treat Barnhizer/Dix/Oweh two-way names as an indexed lead, not retrieved proof; the query string does not establish an archived edition. No final standard count corroborated. |
| San Antonio | [Pounding The Rock](https://www.poundingtherock.com/spurs-news/108376/spurs-announce-opening-night-roster-for-the-2026-27-season), October 18, 01:47 UTC | Researcher retrieved secondary report of 14 standard + 3 two-way: David Jones-Garcia, Maliq Brown, Ja'Kobi Gillespie. Official full list and full candidate comparison pending. |
| LA Lakers | [Lakers Nation](https://lakersnation.com/lakers-waive-dalton-knecht-to-get-roster-down-to-15-players/), October 19, time unknown | Researcher reports 15 standard + 3 two-way (Arthur Kaluma, Chris Mañon, AK Okereke), and Dalton Knecht waived. Official list, publication hour and complete membership comparison pending. |
| Denver | Official signing releases: [Bryce Hopkins](https://www.nba.com/nuggets/news/nuggets-sign-bryce-hopkins-to-two-way-contract), September 9; [Cam Whitmore](https://www.nba.com/nuggets/news/nuggets-sign-cam-whitmore-to-two-way-contract), September 22; [Ryan Nembhard](https://www.nba.com/nuggets/news/nuggets-ryan-nembhard-two-way-contract), September 30 | Researcher retrieved individual two-way reports, not a final list or standard count. Signing evidence does not prove unchanged membership through cutoff. An October 20, 3:54 p.m. MDT preview is after cutoff. A Denver Gazette lead returned 403; do not bypass access restrictions. |
| Houston | [Hoops Rumors](https://www.hoopsrumors.com/2026/10/rockets-convert-tshiebwe-phillips-to-two-ways-waive-pedulla.html), October 19, 3:14 p.m., timezone unspecified | Researcher retrieved 14 standard + 3 two-way: Quadir Copeland, Oscar Tshiebwe, Julian Phillips; Sean Pedulla waived. Full standard list and timezone remain pending. |
| Minnesota | [Official announcement](https://www.nba.com/timberwolves/news/timberwolves-finalize-2026-27-opening-night-roster), October 19, 4:53 p.m. CDT (21:53Z), and its [linked roster PDF](https://events.wolveslynx.com/rs/055-RNL-339/images/TW2627-Final-Roster.pdf) | Parent fetched announcement and downloaded/text-extracted linked PDF via its short URL. PDF explicitly says “as of October 19, 2026”, lists 16 names and marks Zyon Pullin/Rocco Zikarsky as two-way. All 14 unmarked players, including Donte DiVincenzo, match the candidate PDF's standard membership. This replaces the prior snippet-only classification. |

**Current coverage:** seven inspected official named lists (GSW, TOR, MIL, MEM, NOP, SAC, MIN), one further official aggregate (WAS), and additional secondary/partial evidence at the levels above. The other 22 teams do not yet have an inspected official opening list or aggregate in this research; some now have useful secondary reporting. No claim that 30 rosters are reconciled or any full payroll is verified.

Next: continue the unresolved teams and late pre-cutoff transaction chains, preserving negative retrieval results to avoid repeating unproductive leads. Then consolidate membership discrepancies, salary/cap-hit evidence, guarantees/options, waived-player obligations and unknown effective times across all 30 before asking for the missing-data decision. No new approximation, financial legality or dataset admission is established.

### Additional unresolved-team probes, November 13, 2026

These probes are completed research attempts, not completed roster reconciliation:

| Team | Source inspected or attempted | Assessment |
| --- | --- | --- |
| Brooklyn | [NetsDaily September 22 preview](https://www.netsdaily.com/nets-news/114101/month-to-go-brooklyn-nets-fans-can-start-2026-27-season-countdown-today) | Anticipates 15 standard and three filled two-way slots; not the final list. Full names, later changes and finances unresolved. |
| Charlotte | [Official live roster](https://www.nba.com/hornets/roster) | No historical opening list established. Candidate counts remain uncorroborated. |
| Chicago | [Official training-camp announcement](https://www.nba.com/bulls/news/bulls-announce-training-camp-roster-4), plus live roster | Training camp does not establish final cuts or cutoff continuity. No final named list admitted. |
| Cleveland | [September 24 official training-camp announcement](https://cavs.com/news/releases-training-camp-roster-260924) | Parent fetched: 21 names, including four marked camp invites and three explicit two-way players (Tristan Enaruna, Riley Minix, Ernest Udeh Jr.). Excluding invites yields the candidate 14+3 membership, but exclusion is not proof the four were actually cut or no other moves occurred. Final transaction chain and finances unresolved. |
| Dallas | [October 17 Yahoo/DMN lead](https://sports.yahoo.com/articles/dallas-mavericks-waive-two-guards-232956100.html); [October 19 fan-site report](https://thedallasmavericksnews.com/news/dallas-mavericks-waive-dwight-powell-finalize-roster-season) | First body unavailable; second claims 15 standard but lacks a complete list and corroborated financial evidence. Neither establishes the final full roster or two-way names. |
| Detroit | [October 18 Yahoo/MLive lead](https://sports.yahoo.com/articles/pistons-two-cuts-roster-following-014421826.html) | Title/date/preview only, not usable full roster evidence. Final cuts, full membership and finances unresolved. |
| LA Clippers | [Official live roster](https://www.nba.com/clippers/roster) | No historical opening list established; candidate main-block stars must not be mistaken for standard players. |

Parent's direct public download of the Oklahoma City game-notes lead returned HTTP 403. No retry with different identity or access bypass was attempted; neither indexed text nor the URL's date query is admitted as a dated retrieved roster.

### All-team assessment closure

The [consolidated 30-team assessment](OPENING_ROSTER_ANALYSIS.md) supersedes the interim coverage totals above. It records eight dated official named lists, one official aggregate, five secondary opening reports, three post-cutoff/time-uncertain reports and thirteen partial/unresolved cases. Research coverage is 30/30; complete roster/financial reconciliation is not claimed. In particular, Philadelphia and Portland have contract-classification discrepancies, and Utah has a post-cutoff transaction to resolve.

### Composition reconciliation follow-up, November 13, 2026

This pass observes public sources on November 13; source publication and reported transaction effectiveness remain separate. It does not admit a snapshot or certify finances.

**Washington:** the parent retrieved the [official October 19 release](https://washingtonwizards.com/news/wizards-announce-2026-27-opening-night-roster) again and directly inspected its [linked roster artwork](https://cdn.nba.com/teams/uploads/sites/1610612764/2026/10/image.png?imwidth=482), a legible 482×624 PNG. The release is published at 4:01 p.m. EDT (`2026-10-19T20:01:00Z`), before cutoff. The image explicitly marks Reece Beekman, Felix Okpara and Jamir Watkins as two-way. Its 15 unstarred names are Deandre Ayton, Bub Carrington, Justin Champagnie, Bilal Coulibaly, Anthony Davis, AJ Dybantsa, Kyshawn George, Anthony Gill, Tre Johnson, Tre Mann, Khris Middleton, Will Riley, Alex Sarr, Tristan Vukcevic and Trae Young. This resolves the earlier **names not retrieved** gap, not later continuity or retained salary obligations. Text-only extraction had omitted the image's contents.

A [Maryland Sports Blog report dated October 19](https://marylandsportsblog.com/washington-wizards-announce-2026-27-opening-night-roster-as-new-era-begins-in-d-c/) was also retrieved and lists the same 18 names without contract markers. Its publication hour is unknown; the official image, not this secondary list or a current roster, supports classification. The parent downloaded/text-extracted the candidate PDF again and compared all 18 Washington names/classes to the official artwork: they match, including unstarred inactive Tristan Vukcevic and main-block starred Felix Okpara.

#### Milwaukee: roster omission resolved, financial effects not resolved

The researcher re-fetched the [official finalized opening-roster release](https://www.nba.com/bucks/news/milwaukee-bucks-finalize-2026-27-opening-night-roster), dated October 19, 2026 at 10:36 p.m. CDT (`2026-10-20T03:36:00Z`). It reports a finalized 18-player list, Pete Nance's two-way signing and the request for waivers on Kevin Porter Jr. Publication is 24 minutes before cutoff. This supports **15 standard + 3 two-way including Nance**, superseding the candidate's omission. Parent PDF reinspection confirms Nance and Porter are both absent from that earlier candidate.

The release reports completed signing/finalization by publication, but does not supply an exact signing-effective or waiver-clearance timestamp. Porter's roster departure must not delete his financial row: guarantees, possible claims, offsets and retained cap obligations remain unverified. No payroll value is admitted here.

#### Philadelphia: three two-way classifications, not two

The researcher retrieved these official pre-cutoff bodies:

| Source | Publication evidence | Reported event/classification |
| --- | --- | --- |
| [Rupert signing](https://www.nba.com/sixers/news/philadelphia-76erssign-rayan-rupert-to-two-way-contract) | July 8, 2026, 9:06 p.m. EDT (`2026-07-09T01:06:00Z`) | “the team has signed Rayan Rupert to a two-way contract.” Parent independently retrieved the full release and its July 8 dateline. |
| [Fall conversion](https://www.nba.com/sixers/news/philadelphia-76ers-convert-tacko-fall-to-two-way-contract) | October 17, 2026, 11:32 a.m. EDT (`2026-10-17T15:32:00Z`) | Fall converted to a two-way contract; no exact transaction-effective clock supplied. |
| [October 19 All-Access discussion](https://www.nba.com/sixers/news/sixers-all-access-nick-nurse-and-mike-gansey-discuss-lebron-james-jaylen-brown-and-the-new-look-76ers) | October 19, 2026, 11:22 a.m. EDT (`2026-10-19T15:22:00Z`) | Calls Love and Rupert two-way players near cutoff. |

Reinspection of the [October 20 Sixers Wire/Yahoo body](https://sports.yahoo.com/articles/complete-2026-27-philadelphia-76ers-213029408.html) finds **Fall, Love and Rupert** labeled two-way. This corrects the earlier incomplete extraction above, which mentioned Love/Rupert without recording Fall. It does **not** show Fall being replaced by Rupert. Parent re-extracted the candidate PDF: Fall/Love are starred; Rupert is unstarred. Correcting Rupert's class changes that candidate from **15+2 to 14+3** without changing its names.

The official sources support the classification correction, but are not a complete final named list with a proven transaction chain through cutoff. Yahoo's displayed date has no established publication hour; the digits in its URL are not admitted time evidence. Do not certify full cutoff membership or term continuity from it. A guessed official final-list URL returned 404. Parent's separate standard-library fetch of the Fall URL returned HTTP 403; the researcher's successful body retrieval remains identified as such, not a parent success. No access bypass was attempted.

#### Portland: Youngblood transition still unavailable

The researcher retrieved the [official September 27, 2026 training-camp roster](https://blazers.com/news/trail-blazers-announce-2026-27-training-camp-roster): Kent, Tonje and Youngblood are starred, with the explicit legend “Player on a two-way contract.” Parent reinspection of the October 19 candidate PDF confirms Kent/Tonje starred but Youngblood unstarred. Camp classification plus a later missing marker is not proof of conversion.

The retrieved [ESPN Portland transaction page](https://www.espn.com/nba/team/transactions/_/name/por/portland-trail-blazers) includes October 16 Houstan and October 17 Sochan waivers, but no Youngblood transition. This partial feed cannot prove that none occurred. No dated conversion/cut/continued two-way evidence through cutoff was retrieved in the bounded pass. Keep Youngblood's cutoff class **unresolved**, not silently standard or two-way.

#### Utah: later first-game change must not replace cutoff state

The researcher retrieved [KSL's October 21, 2026, 10:37 a.m. report](https://sports.ksl.com/nba/utah-jazz/blake-hinson-kobe-bufkin/578337), which says the Jazz **plan to waive** Hinson and sign Bufkin two-way; publication timezone was not established. The parent independently retrieved [SI's October 21 report](https://www.si.com/nba/jazz/onsi/utah-jazz-sign-former-first-round-pick-right-before-opening-night), including the embedded October 21 Fischer report: “The Jazz are signing Kobe Bufkin … to Utah's newly-opened two-way slot.” SI also describes Hinson waived to create space, and Alexander/Ingram as the other two-way players. Exact transaction-effective times remain unspecified.

These post-cutoff reports explain a **later** first-game roster change, not Bufkin's presence at `2026-10-20T04:00:00Z`. Parent PDF reinspection confirms Alexander/Hinson/Ingram starred in the candidate. Keep that candidate provisional; neither source independently proves those occupants remained through cutoff. ESPN's Utah transactions body returned “No Data Available”; an indexed October 17 Ingram conversion is only a lead. Parent's direct standard-library KSL fetch returned HTTP 403; no bypass or retry with altered identity was attempted.

Targeted follow-up advances the Ingram lead: the researcher and parent retrieved [his NBA.com player-news page](https://www.nba.com/jazz/player/1631127/harrison-ingram). Its dated **October 17, 2026** RotoWire update says “Ingram was converted to a two-way contract by the Jazz on Saturday, Keith Smith of Spotrac.com reports.” This is retrieved, dated reporting of a **completed** pre-cutoff conversion, not a Jazz-issued release and not a current-roster inference. It supersedes the snippet-only status for this specific event. The [July 25 SI signing report](https://www.si.com/nba/jazz/onsi/jazz-sign-former-spurs-f-harrison-ingram-here-s-what-you-need-to-know) leaves his original deal type undisclosed and discusses then-current Hinson/Bates/Alexander slots; it is not proof of October occupants. The researcher also read [Hinson's dated player-news entries](https://www.nba.com/jazz/player/1642396/blake-hinson): October 17/20 injury entries do not specify his cutoff contract class, while October 21 reports Utah “will waive” him from his two-way deal. None closes the entire pre-cutoff continuity chain.

The further Portland search retrieved only a [March 13, 2026 official game preview](https://www.nba.com/blazers/news/three-game-homestand-finishes-friday-versus-jazz) labeling Youngblood “G League Two-Way” in **2025-26**. This wrong-season evidence is excluded from the October 2026 classification decision. No new usable 2026-27 Youngblood transition or final-list artifact was obtained.

The researcher's PDF fetch failed because its tool rejected `application/pdf`; this was not a source absence. Parent's public curl download and `pdftotext -layout` succeeded, resolving that inspection limitation for the four sections and Washington without authenticating the publisher.

Current coverage totals are maintained in the [consolidated assessment](OPENING_ROSTER_ANALYSIS.md); earlier totals above describe earlier passes.

#### Remaining-team composition pass

Two read-only researchers followed the remaining 18 teams; the parent independently retrieved Dallas's release and Charlotte's article, and inspected the OKC/Phoenix artifacts below. No team was promoted to “cutoff reconciled” from a count or search result.

| Team | Additional source evidence observed November 13 | Disposition and limits |
| --- | --- | --- |
| Atlanta | October 20 ANF report already linked above; no new earlier list retrieved. | After cutoff; full candidate-name comparison and continuity still pending. |
| Boston | [NESN/Yahoo October 17 lead](https://sports.yahoo.com/articles/celtics-final-roster-looks-ahead-213447123.html) exposes wrapper/title/date, not a complete article body. | Researcher's initial full-comparison claim was withdrawn on recheck. October 20 SI evidence above remains time-uncertain; no new pre-cutoff full list admitted. |
| Brooklyn | Targeted opening-roster queries yielded no usable final list beyond the September 22 forecast already linked above. | Later/current search results do not close historical membership. |
| Charlotte | [SI October 20 full season guide](https://www.si.com/nba/hornets/onsi/2026-27-charlotte-hornets-season-guide-roster-schedule-storylines-and-key-dates), parent-fetched; [October 18 Rookie Wire cut report](https://therookiewire.usatoday.com/story/sports/nba/rookie/2026/10/18/hornets-finalize-18-man-roster-following-final-preseason-game/92315985007/). | SI body lists 15 standard and Hall/Ajayi/Boswell two-way, matching all 18 candidate names/classes (normalizing name variants). Displayed publication has no hour. Rookie Wire text supplies count/cuts (Joiner/Wrightsell), not an independently inspected full list. |
| Chicago | [Yahoo cut lead](https://sports.yahoo.com/articles/chicago-bulls-waive-four-exhibit-193024502.html); [SI lead](https://www.si.com/nba/bulls/onsi/bulls-roster-update-team-appears-set-after-multiple-camp-invites-waived-19). | Search-only Hawkins/Sellers/Awaka names are leads, not admitted full-body historical proof. Full final body/list still missing. |
| Cleveland | [Cavaliers Nation report](https://cavaliersnation.com/2026/10/18/report-cavs-waive-4-players-ahead-of-the-regular-season/), updated October 18, 3:58 p.m., timezone unspecified, citing an October 17 Keith Smith post. | Reports Exhibit 10 cuts of Rashaun Agee, Zack Austin, Tre'Von Spillers and Noam Yaacov, leaving 14+3. Narrows camp uncertainty, but full final-name/class comparison and continuity remain pending. Yahoo copy returned wrapper only. |
| Dallas | [Official Powell waiver release](https://www.nba.com/mavs/news/mavericks-waive-dwight-powell), October 19, 9:30 a.m. CDT (`14:30Z`), parent-fetched. | Says “roster now stands at 17 players, including two Two-Way players.” Supports 15+2 by publication, not the unlisted identities, later continuity or waiver financial effects. |
| Denver | Official signing releases above remain partial. Researcher found a later November 5 game-notes edition; a media-guide lead returned 404 (exact failed URL not retained). | No inspected final pre-cutoff full list. Search-index dates are not edition proof. |
| Detroit | October 18 MLive/Yahoo lead above names John Ukomadu and Brice Williams cuts; indexed ESPN transaction date October 17 is only a lead. | No complete final body/list with two-way identities retrieved. Reported cuts do not independently settle effectiveness or liabilities. |
| Houston | [Hoops Wire October 19 report](https://hoopswire.com/rockets-make-multiple-roster-moves), hour/timezone unspecified. | Reports Tshiebwe/Phillips two-way conversions, Pedulla waived, Copeland as other two-way, 14+3. Corroborates earlier count/class reporting, not complete standard membership. |
| Indiana | Earlier October 17 Fieldhouse Files body remains the useful depth chart/count evidence. | No newly completed all-name comparison or later-move chain. |
| LA Clippers | [InfanityTV October 18 report](https://infanitytv.com/clippers-opening-night-roster-set-cameron-christie-blake-wesley-waived-isaiah-jackson). | Reports 15+3, Christie two-way, Wesley/Mensah/Oni/Telfort cuts. Discusses uncertainty between agreement/officialization and the transaction wire; complete names and primary transaction corroboration remain missing. |
| LA Lakers | Earlier October 19 Lakers Nation body supplies a secondary 15+3 list and Knecht cut; hour unknown. | No completed all-name candidate comparison or official opening list in this pass. |
| New York | [Yahoo final-slot lead](https://sports.yahoo.com/articles/york-knicks-decision-final-roster-161645912.html) remains snippet-only. | Akins/McCullar/Nickel agree with parent-inspected candidate markings. Researcher's initial conflict claim was erroneous and retracted; no body or historical timing proof added. League-wide article's `12:01 a.m.` label has unknown timezone and links live rosters, not archived names. |
| Oklahoma City | Official guide downloaded/inspected below. | Full name/class match; edition/publication timing still unverified. |
| Phoenix | Roster artwork inspected below. | Full name match; image does not classify contracts. |
| Miami | Earlier October 17 Hot Hot Hoops report additionally names Ausar/Kelley/Madsen/Mbeng cuts and the three two-way players. | No full standard-name comparison or complete continuity proof; no financial effects inferred. |
| San Antonio | Earlier Pounding The Rock list is published October 18, `01:47 UTC` (October 17, 8:47 p.m. CDT). | 14+3 secondary evidence before cutoff; no completed all-name comparison or official list in this pass. |

**Oklahoma City artifact:** the parent publicly downloaded the [exact official 2026-27 media guide](https://cdn.nba.com/teams/uploads/sites/1610612760/2026/10/ThunderMediaGuide202627WEB.pdf), a 204-page PDF, and extracted its roster on printed page 11. It explicitly marks Brooks Barnhizer, Josh Dix and Otega Oweh with `** Two-Way Contract`. The other 14 names are Alex Caruso, Shai Gilgeous-Alexander, Isaiah Hartenstein, Chet Holmgren, Aday Mara, Jared McCain, Ajay Mitchell, Thomas Sorber, Bennett Stirtz, Nikola Topić, Cason Wallace, Jalen Williams, Jaylin Williams and Kenrich Williams. All 17 names/classes match the candidate PDF, allowing diacritic normalization. The roster page has no authenticated historical as-of/publication timestamp. Embedded creation/modification dates and the guide's calendar entry for the October 19 roster deadline are **not publication or cutoff-continuity proof**. Native research fetches failed/timed out; the parent curl/PDF extraction succeeded without credentials or identity alteration.

**Phoenix artifact:** the [October 19 Burn City Sports report](https://burncitysports.com/2026/10/19/phoenix-suns-pick-up-drew-time-round/) links [roster artwork credited to Phoenix Suns Media](https://i0.wp.com/burncitysports.com/wp-content/uploads/2026/10/Screen-Shot-2026-10-19-at-4.09.10-PM.png?resize=300%2C164&ssl=1). Parent public downloads and image inspection succeeded at 300×164 and, with the resize query removed, 747×408. The header says **“PHOENIX SUNS, 2026-27 ROSTER (as of October 19)”**. It lists Devin Booker, Jamaree Bouyea, Miles Bridges, Dillon Brooks, Ryan Dunn, Rasheer Fleming, Collin Gillespie, Jordan Goodwin, Jalen Green, Oso Ighodaro, Luke Kennard, Khaman Maluach, Koa Peat, Duop Reath, Pat Spencer, Drew Timme and Mark Williams: all 17 candidate names match. There are **no contract markers or legend**. The retrieved article reports Reath converted two-way; the image does not establish Timme/Spencer's classes. This is a dated secondary-hosted artwork copy, not an authenticated NBA-hosted original; its filename clock is not admitted publication time. Continuity and financial terms remain open.

These attempts advance composition only. The cutoff requires sufficient historical bounds, not an invented exact clock: an official pre-cutoff statement that a transaction **has completed** can bound it by publication; a proposed action or later list cannot. Remaining unsupported continuity/classes stay unknown. Contracts follow composition reconciliation; no new approximation decision is requested or inferred from this pass.

### Cleveland and Indiana name comparison, November 16, 2026

The parent downloaded and text-extracted the same Tucson candidate PDF successfully, then independently retrieved the Cleveland camp release and Indiana article bodies linked above. The research worker's PDF tool rejected its content type; that was an inspection limitation, not missing source evidence. Neither team is admitted at the cutoff.

| Team | Candidate standard contracts (14 each) | Candidate two-way contracts (3 each) |
| --- | --- | --- |
| Cleveland | Jarrett Allen; Thomas Bryant; Khalifa Diop; James Harden; Mario Hezonja; Sam Merrill; Donovan Mitchell; Evan Mobley; Craig Porter Jr.; Tyrese Proctor; Meleek Thomas; Nae'Qwan Tomlin; Jaylon Tyson; Peyton Watson | Tristan Enaruna; Riley Minix; Ernest Udeh Jr. |
| Indiana | Tyrese Haliburton; Jay Huff; Quenton Jackson; T.J. McConnell; Larry Nance Jr.; Andrew Nembhard; Aaron Nesmith; Kelly Oubre Jr.; Ben Sheppard; Pascal Siakam; Obi Toppin; Jarace Walker; Ivica Zubac; Johnny Furphy | Kobe Brown; Jalen Slawson; Braden Smith |

**Cleveland:** the official September 24 release is published at 12:22 p.m. EDT (`2026-09-24T16:22:00Z`). All 17 non-invite names and all three explicit two-way markers match the candidate, normalizing Tomlin's apostrophe. Its four camp invites are **Agee, Austin, Curtis Jones and Kadary Richmond**. These are not the same four as the October cut report (**Agee, Austin, Spillers and Yaacov**). The worker retrieved the latter report (updated October 18, 3:58 p.m., timezone unspecified), which also describes intervening camp moves, including Jones/Richmond waivers and Robinson/Yaacov signings. Do not subtract the October four from the September list as though no intervening moves occurred. The name/class comparison is complete against the camp list; the full intervening transaction chain and final continuity remain unproved.

**Indiana:** the October 17 Fieldhouse Files article supplies 12 depth-chart surnames plus McConnell/Furphy as out, covering every candidate standard surname; its three explicitly named two-way players match the candidate. **Johnny Furphy remains standard despite appearing in the PDF's inactive/two-way block.** The chart says only “Jackson” at point guard: Quenton Jackson is the candidate identity, not an independently spelled-out identity in this article. The worker's initial “Isaiah Jackson” expansion was unsupported and is not admitted; the PDF places Isaiah on the Clippers. Full first-name identity is therefore not independently verified by this surname-only chart, despite the 17-slot correspondence. The article reports Johnson/Keita/Mast waived, but does not establish the complete later transaction chain or financial effects. Publication hour is unavailable.

**Disposition:** Cleveland's 17 candidate names/classes now have an explicit camp-list comparison; Indiana's 17 candidate slots match the secondary depth chart/out/two-way accounting, with surname-expansion limits retained. No name discrepancy was identified at these comparison levels. No new cutoff-continuity proof was found in the bounded research; current rosters and a post-cutoff Cleveland opener article do not supply it. Evidence classes stay E/C respectively, rather than upgrading a camp comparison to an official final list. Next proof is a dated final list or sufficient intervening transaction evidence through `2026-10-20T04:00:00Z`. Contracts and waived-player liabilities remain unresearched in this pass.

### Lakers, Miami and San Antonio comparison, November 16, 2026

A read-only researcher retrieved the three full secondary opening-list bodies below. The parent downloaded/text-extracted the Tucson PDF and compared all 52 candidate entries, then independently retrieved the Spurs article. All names and standard/two-way classes match, with diacritic/punctuation normalization (including Chris Mañon and David Jones-Garcia). This closes the missing full-list comparison, not source authentication or all cutoff-continuity questions.

| Team | Standard contracts | Two-way contracts |
| --- | --- | --- |
| LA Lakers (15+3) | Cameron Carr; Luka Doncic; Quentin Grimes; Jaden Hardy; Bronny James; Walker Kessler; Jake LaRavia; Kevon Looney; Sandro Mamukelashvili; Austin Reaves; Collin Sexton; Adou Thiero; Matisse Thybulle; Jarred Vanderbilt; Ziaire Williams | Arthur Kaluma; Chris Mañon; AK Okereke |
| Miami (14+3) | Bam Adebayo; Giannis Antetokounmpo; Ryan Conwell; Simone Fontecchio; Myron Gardner; Tim Hardaway Jr.; Nikola Jovic; Pelle Larsson; Davion Mitchell; Bobby Portis Jr.; Nick Richards; Dru Smith; Klay Thompson; Andrew Wiggins | Tre Donaldson; Vladislav Goldin; Keshad Johnson |
| San Antonio (14+3) | Harrison Barnes; Carter Bryant; Stephon Castle; Julian Champagnie; De'Aaron Fox; Dylan Harper; Keldon Johnson; Luke Kornet; Jordan McLaughlin; Tarris Reed Jr.; Devin Vassell; Victor Wembanyama; Tobias Harris; Jayden Quaintance | Maliq Brown; Ja'Kobi Gillespie; David Jones-Garcia |

- **Lakers:** [Lakers Nation, October 19](https://lakersnation.com/lakers-waive-dalton-knecht-to-get-roster-down-to-15-players/) reports Knecht waived and enumerates all 18 names/classes. Publication hour is unknown. October 19 precedes the October 20 midnight New York cutoff by calendar date as displayed, but no precise publication bound/timezone or transaction-effective clock is established.
- **Miami:** [Hot Hot Hoops, October 17](https://hothothoops.com/2026/10/17/miami-heat-release-4-players-finalize-roster-ahead-opening-night/) enumerates all 17 names/classes and reports Ezra Ausar, Kylor Kelley, Gabe Madsen and Bez Mbeng cut. Publication hour is unavailable; it is dated before cutoff. No financial effect or waiver-clearance time is inferred.
- **San Antonio:** [Pounding The Rock, October 18, 01:47 UTC](https://www.poundingtherock.com/spurs-news/108376/spurs-announce-opening-night-roster-for-the-2026-27-season) (October 17, 20:47 CDT) explicitly enumerates 14 standard and three two-way players, saying the team announced the opening list. Parent confirmed the body and displayed UTC timestamp. Harris and Quaintance appear unstarred in the PDF's inactive block and are included among the article's standard players; they must not be dropped or reclassified.

No new official dated final-list source was retrieved. All three remain level C secondary opening lists; absence of additional retrieved moves is not proof of no later change. Prioritize dated final-list corroboration or specific contradictory transactions, rather than treating every possible move as a new research requirement. No financial terms, new approximations or dataset admission were established. The worker's PDF webfetch rejected `application/pdf`; parent public curl/`pdftotext` inspection succeeded without credentials or bypass.

### Lakers, Miami and San Antonio contract leads, November 16, 2026

**Current salary evidence is available for all 43 candidate standard players; historical contract admission remains pending.** A researcher retrieved the three Basketball-Reference payroll tables; the parent retrieved their HTML and checked salary cells, guarantee totals and option classes. These mutable pages say “Salaries are updated monthly.” They do not identify a frozen October 20 edition. The figures below are observed values, **not an approved opening payroll**.

Sources: [Lakers payroll](https://www.basketball-reference.com/contracts/LAL.html), [Miami payroll](https://www.basketball-reference.com/contracts/MIA.html), [Spurs payroll](https://www.basketball-reference.com/contracts/SAS.html).

Reading the tables:

- Amounts are USD. Future amounts run consecutively from **2027-28**, not prorated remaining-season obligations. An absent amount means unavailable, never zero or proof of contract expiration.
- `PO` / `TO` reproduce HTML classes `salary-pl` / `salary-tm`, whose legend identifies player/team options. They do **not** establish whether an option was already exercised at the opening cutoff. `partial` reproduces the source's italic “not fully guaranteed” marker.
- `G` is the source's separate **Guaranteed** column (`remain_gtd`), across the listed contract, **not the guaranteed portion of the 2026-27 salary**. It must not be subtracted from a season salary or read as an annual guarantee.
- These tables do not separately establish opening cap hits, tax/apron allocations, bonus treatment, guarantee deadlines, trade kickers, or waiver/offset liabilities. Salary and cap charge remain distinct. Dates of signing, extension and option exercise require dated corroboration.

#### Lakers — current table observations

| Player | 2026-27 salary | Subsequent listed salaries from 2027-28 | G |
| --- | --- | --- | --- |
| Luka Dončić | 49,800,000 | 53,784,000; 57,768,000 PO | 103,584,000 |
| Austin Reaves | 41,240,250 | 44,539,470; 47,838,690; 51,137,910 PO | 133,618,410 |
| Walker Kessler | 30,232,558 | 31,744,186; 33,255,814; 34,767,442 PO | 95,232,558 |
| Quentin Grimes | 13,953,489 | 14,651,163; 15,348,837; 16,046,511 PO | 43,953,489 |
| Sandro Mamukelashvili | 13,000,000 | 12,350,000; 13,000,000; 13,650,000 PO | 38,350,000 |
| Jarred Vanderbilt | 12,428,571 | 13,285,714 PO | 12,428,571 |
| Collin Sexton | 9,366,000 | 9,834,300 | 19,200,300 |
| Jaden Hardy | 6,000,000 | 6,000,000 TO | 6,000,000 |
| Jake LaRavia | 6,000,000 | Not displayed | 6,000,000 |
| Cameron Carr | 3,315,360 | 3,481,080; 3,646,800 TO; 6,378,253 TO | 6,796,440 |
| Kevon Looney | 2,449,421 | Not displayed | 2,449,421 |
| Ziaire Williams | 2,449,421 | Not displayed | 2,449,421 |
| Matisse Thybulle | 2,449,421 | Not displayed | 2,449,421 |
| Bronny James | 2,296,271 partial | 2,486,995 TO | Not displayed |
| Adou Thiero | 2,150,917 | 2,525,901 TO | 2,150,917 |

The table also lists names outside the opening candidate, including Knecht, Smith, Cooper and Lovering. Such payroll rows are not automatically active roster members; their presence does not itself prove a post-cutoff signing. Do not adopt its team total as opening payroll. Amounts/terms for candidate two-way players **Arthur Kaluma, Chris Mañon and AK Okereke** remain unestablished; blank cells or absence from a particular extracted table do not mean zero.

#### Miami — current table observations

| Player | 2026-27 salary | Subsequent listed salaries from 2027-28 | G |
| --- | --- | --- | --- |
| Giannis Antetokounmpo | 58,456,566 | 62,786,682 PO | 58,456,566 |
| Bam Adebayo | 49,800,000 | 53,784,000; 57,768,000 PO | 103,584,000 |
| Andrew Wiggins | 30,169,644 PO | 16,346,154; 17,653,846 PO | 46,515,798 |
| Nikola Jović | 16,200,000 | 14,904,000; 15,096,000; 16,200,000 | 62,400,000 |
| Bobby Portis | 14,521,414 | 15,597,074 PO | 14,521,414 |
| Davion Mitchell | 12,400,000 | Not displayed | 12,400,000 |
| Tim Hardaway Jr. | 6,500,000 | Not displayed | 6,500,000 |
| Klay Thompson | 5,600,000 | 5,880,000 PO | 5,600,000 |
| Dru Smith | 2,584,539 partial | 2,934,742 TO | Not displayed |
| Simone Fontecchio | 2,449,421 | Not displayed | 2,449,421 |
| Nick Richards | 2,449,421 | Not displayed | 2,449,421 |
| Pelle Larsson | 2,296,271 TO | 13,392,857; 14,464,286; 15,535,714; 16,607,143 partial | 45,689,128 |
| Myron Gardner | 2,150,917 partial | 2,525,901 partial | Not displayed |
| Ryan Conwell | 1,357,763 | 2,294,370; 2,694,363 TO | 3,652,133 |

Candidate two-way players **Tre Donaldson, Vladislav Goldin and Keshad Johnson** have no salary amount established by this retrieval. Jahmir Young also appears in the mutable payroll page but is not added to the opening candidate. Wiggins/Larsson option and future-term dates need corroboration before initialization.

#### San Antonio — current table observations

| Player | 2026-27 salary | Subsequent listed salaries from 2027-28 | G |
| --- | --- | --- | --- |
| De'Aaron Fox | 49,800,000 | 53,784,000; 57,768,000; 61,752,000 | 223,104,000 |
| Devin Vassell | 27,000,000 | 24,652,174; 27,000,000 | 78,652,174 |
| Keldon Johnson | 17,500,000 | Not displayed | 17,500,000 |
| Victor Wembanyama | 16,868,246 TO | 43,500,000; 46,980,000; 50,460,000; 53,940,000; 57,420,000 PO | 211,748,246 |
| Tobias Harris | 15,044,000 | 15,796,200 | 30,840,200 |
| Julian Champagnie | 13,888,889 | 15,000,000; 16,111,111 | 45,000,000 |
| Dylan Harper | 12,989,040 | 13,607,760 TO; 17,172,994 TO | 26,596,800 |
| Luke Kornet | 10,450,000 | 9,900,000; 9,350,000 TO | 13,000,000 |
| Stephon Castle | 10,015,920 TO | 12,670,139 TO | 22,686,059 |
| Harrison Barnes | 8,000,000 | Not displayed | 8,000,000 |
| Carter Bryant | 5,145,360 | 5,390,640 TO; 7,983,539 TO | 10,536,000 |
| Jayden Quaintance | 3,902,760 | 4,097,880; 4,292,880 TO; 6,619,621 TO | 8,000,640 |
| Tarris Reed Jr. | 3,076,920 | 3,230,520; 3,384,480 TO; 6,102,218 TO | 6,307,440 |
| Jordan McLaughlin | 2,449,421 | Not displayed | 2,449,421 |

Candidate two-way players **Maliq Brown, Ja'Kobi Gillespie and David Jones-Garcia** have no salary amount established by this table. Wembanyama's future terms and option-exercise dates need dated corroboration. A displayed future amount or guarantee sum is not proof that the same terms had been agreed by October 20.

**Retrieval limits:** the researcher's text fetch lost option colors; parent HTML inspection recovered their explicit classes. A first shell probe used unavailable `python` (exit 127); `python3` public HTTP reads succeeded without source changes, credentials or bypass. No cap-hit ledger, contract dataset or opening team totals were admitted.

#### Dated contract follow-up — three temporal checks

The supplemental researcher retrieved the bodies below; the parent independently retrieved Larsson's ESPN body and publication timestamp. All were observed November 16. These establish pre-cutoff announcements/agreements, not every exact annual amount in the current tables.

| Player | Dated evidence | Supported conclusion and remaining limit |
| --- | --- | --- |
| Victor Wembanyama | [Official Spurs release, July 10, 2026](https://spurs.com/news/spurs-sign-victor-wembanyama-to-multi-year-contract-extension); [NBA.com/AP, updated July 12](https://www.nba.com/news/spurs-sign-victor-wembanyama-to-multi-year-contract-extension) | Spurs says signed multi-year extension, terms undisclosed. AP reports five years and a conditional value potentially exceeding $250m with final player option. Extension predates cutoff; exact annual schedule, guarantee total, escalator conditions and option-exercise dates remain unverified. Do not label the current future amounts a post-cutoff extension, or assume the reported maximum is a fixed guarantee. |
| Pelle Larsson | [ESPN, September 18, 2026, 17:46 ET](https://www.espn.com/nba/story/_/id/49975177/heat-pelle-larsson-agree-4-year-60m-extension) | Reports agreed four-year $60m extension, “mutual option for the 2030-31 season” and “fully guarantees $60 million.” The current B-Ref future schedule totals $60m but marks its final $16,607,143 as not fully guaranteed; its $45,689,128 G spans listed seasons and is not the same scope as a future-extension-only total. The guarantee/option wording is unresolved, not an approved $60m or $45.7m guarantee. No exact annual schedule in ESPN. |
| Andrew Wiggins | [ESPN, June 29, 2026](https://www.espn.com/nba/story/_/id/49216841/heat-andrew-wiggins-reach-3-year-64m-deal-sources-say) | Reports three years/$64m, third-year player option and exercise of the $30.2m 2026-27 option as part of the agreement. This supports exercise before cutoff despite a PO marker remaining in B-Ref. The rounded report does not independently verify the exact $30,169,644 or subsequent annual amounts. |

The next useful contract work is to resolve Larsson's actual guarantee/option structure, date the other players' terms, and obtain missing two-way/cap-charge/retained-obligation evidence. A pre-cutoff agreement is meaningful progress; it is not full financial certification for any team.

### Larsson and nine two-way contracts follow-up, November 16, 2026

**All nine two-way candidates now have reported one-year terms and $91,000 initial protection; their exact vested protection at the cutoff remains unverified. Larsson's guarantee and annual schedule remain disputed.** The following evidence supersedes the earlier blank-table-only two-way assessment, not the historical limitations on standard-player salaries.

#### Two-way terms and source bounds

All sources were observed November 16. Team announcements commonly withhold financial terms. The researcher retrieved the linked bodies; the parent independently checked the Miami offseason summary. Dates identify publication/reporting, not exact signing clocks.

| Team / player | Signing evidence | Reported duration and initial protection | Later protection condition |
| --- | --- | --- | --- |
| LAL / Arthur Kaluma | [Lakers, July 21](https://www.nba.com/lakers/news/lakers-sign-forward-arthur-kaluma-to-two-way-contract); [Hoops Rumors, August 15](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-los-angeles-lakers.html) | One year; $91,000 partial guarantee | Reported increase to $339,441 at start of regular season; exact trigger/vesting at cutoff not established |
| LAL / Chris Mañon | [Lakers, July 4](https://www.nba.com/lakers/news/lakers-re-sign-guard-chris-manon); [Hoops Rumors, July 3](https://www.hoopsrumors.com/2026/07/chris-manon-re-signs-with-lakers-on-two-way-contract.html); August 15 summary above | One year; $91,000 partial guarantee | Reported increase to $339,441 at start of regular season; exact cutoff vesting unverified |
| LAL / AK Okereke | [Cornell, June 25](https://cornellbigred.com/news/2026/6/25/mens-basketball-ak-okereke-25-signs-two-way-nba-contract-with-los-angeles-lakers.aspx); [Lakers, July 6](https://www.lakers.com/news/lakers-sign-ak-okereke-to-two-way-contract); August 15 summary above | One year; $91,000 partial guarantee | No additional increase identified in retrieved summary; not proof that no other condition exists |
| MIA / Tre Donaldson | [Heat, July 3](https://www.nba.com/heat/news/heat-sign-tre-donaldson-to-two-way-contract); [Hoops Rumors, September 11](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-miami-heat.html) | One year; $91,000 partial guarantee | No additional increase identified in retrieved summary |
| MIA / Vladislav Goldin | [Hoops Rumors, July 16](https://www.hoopsrumors.com/2026/07/heat-re-sign-vladislav-goldin-to-two-way-contract.html); September 11 summary above | One-year qualifying-offer acceptance; $91,000 partial guarantee | No additional increase identified in retrieved summary |
| MIA / Keshad Johnson | [Heat, August 27](https://www.nba.com/heat/news/heat-sign-keshad-johnson-to-two-way-contract-2); September 11 summary above | One year; $91,000 partial guarantee | Summary explicitly reports increase to $339,441 at start of regular season; exact cutoff vesting unverified |
| SAS / Maliq Brown | [Spurs draft-class release, July 6](https://www.nba.com/spurs/news/spurs-sign-2026-draft-class); [Hoops Rumors, August 23](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-san-antonio-spurs.html) | One year; $91,000 partial guarantee | Reported increase to $339,441 at start of regular season; exact cutoff vesting unverified |
| SAS / Ja'Kobi Gillespie | Same July 6 release and August 23 summary as Brown | One year; $91,000 partial guarantee | Reported increase to $339,441 at start of regular season; exact cutoff vesting unverified |
| SAS / David Jones-Garcia | [Hoops Rumors, July 22](https://www.hoopsrumors.com/2026/07/spurs-to-re-sign-david-jones-garcia-to-two-way-deal.html); [current Spotrac detail](https://www.spotrac.com/nba/player/_/id/100548/david-jones-garcia) | One-year qualifying-offer equivalent; $91,000 partial guarantee | Spotrac reports 50% protection if waivers not requested by first regular-season day; mutable observation, exact cutoff satisfaction unproved |

The researcher's **$678,882 full-season salary basis** is rule-derived, not nine separately disclosed contract salaries: half the [reported 2026-27 zero-service minimum](https://www.hoopsrumors.com/2026/07/nba-minimum-salaries-for-2026-27.html), $1,357,763, is $678,881.50 before whole-dollar rounding. The researcher retrieved the [official NBA-hosted 2023 CBA](https://ak-static.cms.nba.com/wp-content/uploads/sites/4/2024/06/2023-NBA-Collective-Bargaining-Agreement-Final.pdf), Article II, §11(a)(ii), printed page 50: two-way salary “shall equal fifty percent (50%)” of the zero-service minimum, multiplied by remaining regular-season days at entry divided by total regular-season days. This provides a primary rule basis; the season-specific minimum and whole-dollar presentation remain reported/derived values. All nine signing reports precede the regular season, but this does not establish each player's salary actually earned, protection, or treatment after later waiver/conversion. The initial $91,000 and possible $339,441 protection are not full-season salaries. No individually disclosed exact cents, rounding convention or cap charge is admitted from this calculation.

“Start of regular season” is not an authenticated hour. Do not automatically vest protection at `2026-10-20T04:00:00Z`, use a later observation to prove no earlier waiver request, or treat absence of a reported increase as its contractual exclusion. A current game-notes PDF is not a frozen historical edition.

#### Larsson: better bounded, not reconciled

- The parent retrieved [AP via Bay News 9, September 18, 17:29 ET](https://baynews9.com/fl/tampa/ap-online/2026/09/18/heat-larsson-agree-on-4-year-extension-worth-up-to-60-million-ap-source-says). It reports **up to $60m if the final year is included**, a **$13.5m starting salary in 2027-28**, and a **2030-31 mutual option**. At publication the contract was described as **unsigned**: evidence of agreement, not completed execution at that instant.
- The researcher retrieved the [September 22 NBA.com/Heat signing report](https://www.nba.com/news/pelle-larsson-extension-heat), with terms undisclosed and an “up to $60 million” headline, and AP's [Washington Post republication](https://www.washingtonpost.com/sports/nba/2026/09/18/miami-heat-pelle-larsson/223cc2ee-b3a8-11f1-92c2-5c918f4a6127_story.html). The two AP republications are **one report**, not independent confirmations.
- ESPN's previously retrieved “fully guarantees $60 million” wording remains incompatible with simply treating the option year as excluded from protection. Current Spotrac reportedly lists $13.5m / $14.58m / $15.66m / $16.26m with a mutual option and $60m guaranteed; B-Ref lists a different annual schedule and partial final-year protection. Neither mutable tracker settles the signed guarantee/option mechanics.

**Supported:** pre-cutoff agreement and reported signing, four-year extension, final mutual option and conditional headline maximum. **Not resolved:** exact enforceable guarantee, option mechanics and exact annual amounts. Do not choose between the schedules or add $60m as guaranteed opening obligations.

#### Additional discrepancies surfaced, not resolved in this pass

The parent-checked September 11 Miami summary reports Hardaway **$6,065,000** (versus the current B-Ref $6,500,000), Wiggins' two-year extension **$33,830,356** (versus $34m across B-Ref future cells), Richards non-guaranteed until opening night, and Gardner **$500,000** initial protection. These are concrete follow-up leads, not permission to replace previously observed values or certify current guarantees at the historical cutoff. Klay's reported 15% trade kicker also prevents treating salary-only rows as exhaustive contract terms.

**Retrieval limits:** direct AP returned 403 to the researcher; public republication succeeded without bypass. No signed contract instruments were inspected, no historical complete payroll was admitted, and no approximation was authorized.

### Contract reconciliation: new tracker evidence, November 16, 2026

The parent retrieved the actual SalarySwish player tables below, not search snippets. They are **current observations**, including purported signing dates and conditional terms, not archived October 20 captures or inspected contracts. Common upstream sourcing between trackers is unknown; agreement is not automatically independent confirmation.

| Case | Newly retrieved evidence | Disposition at cutoff |
| --- | --- | --- |
| [Hardaway](https://www.salaryswish.com/players/tim-hardawayjr) | One year, signed July 6, 2026; $6,065,000 base salary, cap hit and guarantee; explicit zero likely/unlikely incentives. | Agrees with September 11 summary, conflicts with B-Ref $6.5m. The [June 30 report, updated July 6](https://www.hoopsrumors.com/2026/06/heat-to-sign-tim-hardaway-jr-to-one-year-contract.html), retrieved by parent, still quotes Shams' $6.5m agreement and reports later official signing without revised financial terms. No retrieved evidence explains the $435,000 difference; do not invent incentives or a renegotiation. |
| [Wiggins](https://www.salaryswish.com/players/andrew-wiggins) | Extension signed July 6: $16,510,000 in 2027-28; $17,320,356 player option in 2028-29; total $33,830,356. Current 2026-27 base/cap $30,169,644. | Exact extension total agrees with September summary; differs from B-Ref $16,346,154/$17,653,846. Tracker gives option exercise June 29, **2025**, conflicting with the dated June 29, **2026** ESPN agreement context. Preserve that apparent date error; current tracker cannot settle chronology. |
| [Larsson](https://www.salaryswish.com/players/pelle-larsson) | Extension dated September 22; $13.5m/$14.58m/$15.66m/$16.26m, $60m displayed guarantee, final “Team Player” option. Its guarantee notes also say final-year “$0 Player Option [Decision Pending] (Both player or team option).” Original 2026-27 option shown exercised June 24, with $0 protection until first regular-season game. | Corroborates AP's first extension-year amount, but tracker guarantee headline/option note do not resolve enforceable protection; original-year vesting is a separate uncertainty. B-Ref's alternative annual schedule remains disputed. No $60m guarantee admitted. |
| [Richards](https://www.salaryswish.com/players/nick-richards) | One year, August 27; base $3,066,143 versus $2,449,421 cap hit; current guarantee $0 with January 10, 2027 full-protection condition. | Separates salary from cap hit, but January condition conflicts with September summary's opening-night guarantee. Neither deadline nor cutoff protection selected. |
| [Gardner](https://www.salaryswish.com/players/myron-gardner) | Three-year February 18, 2026 contract including prior season; 2026-27 $2,150,917 base/cap and $500,000 protection; January 10, 2027 increase condition. 2027-28 $2,525,901 with $0 initially and July 15, 2027 increase condition. | Supports September report's $500,000 initial protection, not a full guarantee. Future deadlines are tracker observations, not proof of cutoff vesting or waiver-notice mechanics. |
| [Thompson](https://www.salaryswish.com/players/klay-thompson) | August 23 two-year $11.48m contract; $5.6m/$5.88m, final player option, 15% remaining-base-salary trade kicker. | Corroborates reported structure, not a kicker payment already owed. Dallas buyout/retained charges still require separate evidence. |

#### Salary versus cap-hit correction

The earlier B-Ref tables reproduce that source's displayed salary/Guaranteed columns; they must **not** be interpreted as individually verified cash salary or protection. In particular, these newly retrieved one-year minimum-contract tables distinguish the following amounts:

| Player / current tracker | 2026-27 base salary | Cap hit | Displayed guarantee |
| --- | ---: | ---: | ---: |
| [LAL / Kevon Looney](https://www.salaryswish.com/players/kevon-looney) | 3,876,529 | 2,449,421 | 3,876,529 |
| [LAL / Ziaire Williams](https://www.salaryswish.com/players/ziaire-williams) | 2,845,883 | 2,449,421 | 0 |
| [LAL / Matisse Thybulle](https://www.salaryswish.com/players/matisse-thybulle) | 3,286,399 | 2,449,421 | 3,286,399 |
| [MIA / Simone Fontecchio](https://www.salaryswish.com/players/simone-fontecchio) | 2,625,627 | 2,449,421 | 2,625,627 |
| MIA / Nick Richards (above) | 3,066,143 | 2,449,421 | 0 |
| [SAS / Jordan McLaughlin](https://www.salaryswish.com/players/jordan-mclaughlin) | 3,286,399 | 2,449,421 | 3,286,399 |

Zeros here are **explicit tracker entries**, not inferred blanks, and are not certified historical guarantees. No annual cash or guarantee sum is recalculated from the old B-Ref columns. McLaughlin's table also reports player trade consent; it is not authority to enable trades in the application.

Retrieval limits: direct ordinary HTTP for the NBA.com Hardaway overview returned 403; the public Hoops Rumors body succeeded. No identity change, credentials, contract instruments or historical archive was used. These bounded probes narrow the conflicts but do not resolve all signed terms.

### Opening schedule evidence, November 16, 2026

The parent retrieved the [official August 13, 2026 schedule release](https://www.nba.com/news/2026-27-nba-regular-season-schedule), displayed at 4:15 p.m. (timezone not established). It explicitly states:

- Regular season begins October 20: Boston at Detroit **15:00 ET / 19:00Z**, Philadelphia at New York **19:00 ET / 23:00Z**, Oklahoma City at San Antonio **21:30 ET / October 21 01:30Z**. All occur after the approved cutoff.
- Only **80 of 82 games per team** have defined dates/opponents initially. Two per team in December 4–10 depend on NBA Cup Group Play. The initial fixed portion therefore implies **1,200 unique games**, derived as 30 × 80 ÷ 2, not an observed payload row count.
- Cup Group Play includes 60 games; knockout dates and the December 11 championship are identified. The release alone does not enumerate every fixture's regular-season eligibility.

This is stronger primary support for **no regular-season results before opening cutoff**. Exact final-buzzer timestamps are not a blocker for this opening-only empty result set; they remain a separate deferred Today issue. The fixed fixture inventory still needs actual source rows, unique game/team IDs, UTC times, phase classification, and reconciliation of postponements/revisions. A current full-season schedule must not insert later Cup-dependent opponents into a historical opening edition.

An ordinary public request to `https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json` returned **403** in this pass (earlier November 12 attempt timed out). No JSON payload rows were retrieved or counted; no bypass attempted. The release's links to the current schedule are not a downloaded historical inventory.

**A useful public PDF was subsequently recovered:** [NBA regular-season schedule by date](https://cdn.nba.com/manage/2026/08/2026-27-NBA-Regular-Season-Schedule-By-Date.pdf), NBA-controlled host, 23 pages, explicitly **“AS OF AUGUST 13, 2026 | SUBJECT TO CHANGE”**. Parent ordinary curl download and `pdftotext -layout` succeeded. Observed artifact SHA-256: `5e82e37ef1b19e226dee57be69958b95b5694516280d3034aa7c1d64292b3570`. This is actual fixture inventory, not merely a schedule announcement.

Parent structural extraction verified **1,200 unique numbered rows**, **30 teams with 80 appearances each**, **60 `C` Group Play markers**, no defined December 4–10 games, and earliest ET-derived UTC tip `2026-10-20T19:00:00Z`. The initial parser found only 1,197 rows because three neutral-site games use `vs`, not `at`; after including both connectors, all counts reconcile. The three `vs` rows are Denver–Indiana in Mexico City November 7, New Orleans–San Antonio in Paris January 14, and San Antonio–New Orleans in Manchester January 17. Do not infer their designated home/away identity solely from printed team order.

The PDF's numbered **GAME** column is not yet mapped to authoritative NBA game IDs or local team UUIDs. Its August edition does not prove absence of revisions before October 20. Remaining schedule evidence is therefore the revision/continuity check, game-ID/home-away mapping (especially neutral sites), and explicit handling of unassigned Cup slots—not source nonexistence or missing exact completion times for the opening empty result set. Choosing that slot representation requires a later explicit product decision; no placeholders, inferred opponents or model changes are authorized here.

### League-wide contractual research pass, November 16, 2026

Two read-only researchers retrieved the actual dated Hoops Rumors offseason-summary bodies below; parent independently spot-checked Cleveland and Houston, including the source error and traded-player attribution. These are **reported contract samples for every successfully retrieved team**, not full opening payrolls. Dates are publication dates; timestamps without an identified timezone are not converted to UTC. Current observation is November 16. Summary sourcing is not automatically independent of its underlying reporters or other trackers.

`PO` = player option, `TO` = team option. Contract totals are not annual salaries; “minimum” is not an exact dollar amount. Only an explicitly identified starting season establishes that an extension belongs in 2026-27. Guarantees refer to the reported scope, not inferred opening-day vesting.

| Team | Retrieved source / publication | Additional reported terms and concrete limits |
| --- | --- | --- |
| Atlanta | [September 9](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-atlanta-hawks.html) | Jock Landale one year/$14.1m fully guaranteed. Remaining individual schedules, bonus treatment and retained charges not established. |
| Boston | [August 20](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-boston-celtics.html) | Mitchell Robinson three years/$47,388,600, third-year PO. New reported sample does not amend the separately approved Boston approximation or certify its ledger. |
| Brooklyn | [August 16](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-brooklyn-nets.html) | Day'Ron Sharpe two years/$20m, second-year TO; Moritz Wagner two years/$18.45m, second-year mutual option. Annual schedules/option mechanics unresolved. |
| Charlotte | [September 20](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-charlotte-hornets.html) | Coby White three years/$74m fully guaranteed. Houston's August summary separately reports Finney-Smith traded to Charlotte and approximately $14.2m salary after a trade bonus; the October candidate places him in Atlanta. Summer destination is not cutoff ownership: intervening assignment/bonus allocation unresolved, not a Houston opening salary. |
| Chicago | [September 3](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-chicago-bulls.html) | Norman Powell two years/$44.075m, second-year TO; no full annual ledger. |
| Cleveland | [September 17](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-cleveland-cavaliers.html) | James Harden three years/$96.54m, third-year PO/15% kicker. Peyton Watson four years/$88m, fourth-year PO/**7.5% kicker** (parent read). Thomas Bryant one-year minimum fully guaranteed, Hezonja one-year minimum non-guaranteed at publication. Meleek Thomas four years/$9,264,648, first three guaranteed/fourth-year TO. Later vesting and individual cap charges unverified. |
| Dallas | [September 11, 22:19](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-dallas-mavericks.html) | Moussa Cisse two years/minimum, first-year $1,092,558 partial guarantee and second non-guaranteed; Tarik Biberovic two years/$6m, second-year TO. Klay reportedly surrendered $9.8m of $17,460,317 in buyout; retained accounting/offsets not established by simple subtraction. |
| Denver | [September 13, 16:55](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-denver-nuggets.html) | Spencer Jones two years/$11.75m fully guaranteed, reported $6m first year. Valančiūnas $2m partial guarantee reportedly stretched over three seasons; no complete annual retained-charge ledger. |
| Detroit | [September 27](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-detroit-pistons.html) | John Collins three years/$51m, years two/three non-guaranteed. Unknown future guarantee triggers are not zero future cap charges. |
| Golden State | [September 12, 15:34](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-golden-state-warriors.html) | Draymond Green one year/$27,678,571 fully guaranteed/15% kicker; Horford two years/$13,985,100 and Melton two years/$12,431,200, each final PO. Porziņģis two-year/$40m extension begins 2026-27; final PO partially guaranteed $3m. Earlier Niang/Williams samples still apply as reported, not complete payroll. |
| Houston | [August 14, 21:56](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-houston-rockets.html) | Eason five years/$81,509,460, final PO/10% kicker; Tate minimum with $1,039,669 partial protection. Smart table literally says **“$12,4321,200”**; narrative says rounded $12.4m over two years/final PO. Exact total unresolved; do not silently repair the printed number. Earlier summer Phillips/Tshiebwe Exhibit 10 terms are not their later opening two-way contracts. |
| Indiana | [August 13](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-indiana-pacers.html) | Oubre two years/$16.5m fully guaranteed; Nance one-year minimum fully guaranteed. Brown/Slawson one-year two-way with $91,000 partial protection; Brown reportedly rises to $339,441 at regular-season start, exact cutoff vesting unknown. Potter non-guaranteed before waiver is not an active opening IND salary. |
| LA Clippers | [September 20, 16:11](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-los-angeles-clippers.html) | Beal two years/$13,170,840, final PO with $3,373,020 partial guarantee/15% kicker; Jordan Miller three years/$15.3m, second non-guaranteed/third TO/3% kicker. Nick Martinelli two-year two-way, $91,000 initial protection with reported $339,441 season-start increase; cutoff vesting unknown. |
| Memphis | [September 10, 10:35](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-memphis-grizzlies.html) | Quinten Post three years/$26.1m, first guaranteed/second non-guaranteed/third TO; $3.915m unlikely incentives reportedly counted toward apron. Caldwell-Pope reportedly surrendered $3,876,529 of $21,621,500 buyout salary; residual charge and offsets remain separate unknowns. |
| Milwaukee | [September 7](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-milwaukee-bucks.html) | Gary Trent Jr. four years/$64m fully guaranteed. Report mentions investigation of deal; no investigation outcome inferred. Porter's later waiver liability remains separate. |
| Minnesota | [September 18, 14:58](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-minnesota-timberwolves.html) | Dosunmu five years/$112m/final PO; Kuminga two years/$12,431,200/final PO; Clark three years/$10m fully guaranteed. Konchar $6,165,000 reportedly stretched over three seasons. No complete season ledger or offset reconciliation. |
| New Orleans | [September 24, 09:06](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-new-orleans-pelicans.html) | Mathurin two years/$15,375,000/final PO; Watford one-year minimum/$250,000 partial protection. Jordan two-year minimum, rounded $3.9m/$4.1m; first-year cap hit reportedly $1.45m higher than one-year veteran-minimum treatment. Bey three-year/$55.5m fully guaranteed extension starts **2027-28**, not opening-season salary. |
| New York | [August 30](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-new-york-knicks.html) | Shamet four years/$23,978,467, partial guarantees/final PO; exact annual protection and trigger dates still needed. |
| Oklahoma City | [August 28, 10:50](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-oklahoma-city-thunder.html) | Hartenstein three years/$75m, final mutual option/15% kicker; Kenrich Williams one year/$5m guaranteed plus $500,000 unlikely incentives. Salary alone is not an apron ledger. |
| Orlando | [August 25](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-orlando-magic.html) | Carter, Isaac, Vučević one-year minimum deals. Isaac's previous contract waived/replaced: do not count both as active salaries or assume old retained obligations disappeared. |
| Philadelphia | [August 29](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-philadelphia-76ers.html) | Dean Wade four years/$38.7m, final partially guaranteed; LeBron James two-year minimum/final PO. Annual salary/cap-hit distinction and other obligations incomplete. |
| Phoenix | [August 19, 10:28](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-phoenix-suns.html) | Gillespie four years/$48m and Mark Williams three years/$38m fully guaranteed; Goodwin three years/$19m/final PO. Brooks $72,999,999 fully guaranteed extension begins **2027-28**, not 2026-27. |
| Portland | [September 4, 16:01](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-portland-trail-blazers.html) | Robert Williams three-year/$43.5m extension starts 2026-27, second-year $5m partial guarantee/third non-guaranteed; Potter $2,801,346 non-guaranteed expiring salary. Morant reported $87m guaranteed over next two seasons, not a single-year amount. Youngblood classification still separate. |
| Sacramento | [September 15, 16:07](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-sacramento-kings.html) | Achiuwa two years/$11,227,850 fully guaranteed; Emanuel Sharp three years/$6,346,496, first two guaranteed/final TO. DeRozan $10m partial guarantee reportedly stretched across three seasons; annual retained-charge/offset proof still missing. |
| Toronto | [September 22](https://www.hoopsrumors.com/2026/09/nba-2026-offseason-check-in-toronto-raptors.html) | Leonard two-year/$115m extension begins **2027-28**; no 2026-27 amount derived from it. Earlier Anderson/Shead reported samples remain partial. |
| Utah | [August 27, 16:39](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-utah-jazz.html) | Nurkić two years/$22m fully guaranteed; Hayes and Okogie each two years/$12m/final TO; Bamba two-year minimum, first-year $200,000 partial protection/second-year TO. Cutoff composition/vesting still unresolved. |
| Washington | [August 24](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-washington-wizards.html) | Trae Young four years/$212,799,690, PO/7.5% kicker; Middleton three years/$17,612,204, second-year $908,878 partial guarantee/third non-guaranteed. Okpara/Watkins two-way partial-protection reports do not settle every opening guarantee; annual schedules and PO year require further itemization. |

Indiana and Washington's first predicted check-in URLs returned 404 to the researcher; exact failed spellings were not retained in its first handoff, so those are **unreproducible attempt details**, not precise URL-level failure records or proof a source does not exist. A scoped follow-up recovered their August bodies above, superseding the source-availability gap. Historical Spotrac cap pages exposed premium-gated content; no access bypass attempted and no historical ledger admitted.

Miami, Lakers and San Antonio remain covered by the detailed observations and dated reports above. This pass extends **contract-source research** league-wide, not full player-by-player verification. Every team's untouched annual schedules, annual versus total guarantees, option status/deadlines, incentives, kicker treatment and retained obligations remain explicit work, not zeroes. Reported summer transactions do not by themselves prove opening roster membership or unchanged financial terms.

#### Retained charges and guarantee follow-up

| Case / source | Supported report | Remaining cutoff uncertainty |
| --- | --- | --- |
| [Porter waiver, October 19, 15:59](https://www.hoopsrumors.com/2026/10/bucks-cut-kevin-porter-jr.html), parent-fetched | Bucks placed Porter on waivers; reported **$5.39m cap hit if unclaimed**. Official 03:36Z release already bounds waiver request before cutoff. | Claim/clearance status at cutoff and exact annual charge/offsets not established. Researcher retrieved [October 22 clearance report](https://whynba.com/nba-waiver-results-porter-powell-knecht-pedulla-peavy-clear-two-way-spots/); later clearance must not be moved earlier. Do not delete the liability. |
| [Klay buyout, August 22, 15:57](https://www.hoopsrumors.com/2026/08/mavericks-notes-thompson-buyout-schmitz-biberovic.html), parent-fetched | Reports **approximately $9.8m surrendered from $17.5m**. Researcher also retrieved [August 21 official buyout release](https://www.nba.com/mavs/news/dallas-mavericks-and-klay-thompson-reach-buyout-agreement), terms undisclosed. | Parent body does **not** explicitly state $7.7m retained: that is approximate subtraction, correcting the worker's overstatement. Exact executed buyout, offsets and cap allocation remain unverified. That report also estimates new Miami deal around $13m, conflicting with later $11.48m reporting. |
| [Richards protection report, October 21](https://www.hoopsrumors.com/2026/10/nick-richards-2026-27-salary-becomes-guaranteed.html), researcher-fetched | Reports remained through opening night, salary $3,066,143/cap hit $2,449,421 and guarantee becoming full. | Publication is after cutoff; effective opening-night hour is not supplied. Supports the earlier trigger report but does not resolve SalarySwish's January deadline or protection exactly at midnight. |
| [Guarantee-date tracker](https://www.hoopsrumors.com/2026/05/early-nba-salary-guarantee-dates-for-2026-27.html), parent-fetched; published May 21, mutable | Explains January 7 retention versus January 10 league guarantee/waiver-clearance distinction, and explicitly calls its early deadlines tentative because dates may be moved privately. | Calendar passage alone is not definitive individual-contract proof. A tracker's January 10 field must not be used as the last safe waiver-request date. |
| [Non-guaranteed contracts tracker](https://www.hoopsrumors.com/2026/07/2026-27-non-guaranteed-contracts-by-team.html), researcher-fetched; updated November 14 | Gardner still listed $500,000 partial protection; Richards no longer among remaining non-fully-guaranteed contracts. | Current list cannot retrospectively prove cutoff state; absence is not an independently disclosed guarantee amount. |

Later reporting is not excluded merely because it is later: it may retrospectively establish an earlier event when its effective bound is explicit. Here the unresolved question is **which event/time/condition it establishes**, not whether every source was available to the public at the cutoff.

#### Primary season thresholds and archive limits

Parent retrieved the [NBA's June 30, 2026 official cap release](https://www.nba.com/news/nba-salary-cap-2026-27-season), displayed 22:05 (publication timezone unspecified). It explicitly makes cap/tax effective **July 1, 00:01 ET**, before cutoff: cap **$164,961,000**, tax **$200,428,000**, minimum team salary **$148,465,000**, first apron **$209,015,000**, second apron **$221,686,000**; non-taxpayer/taxpayer/room MLE **$15,044,000 / $6,064,000 / $9,366,000**. These disclosed season thresholds are stronger than rounded offseason summaries, but do not prove any particular team's hard-cap trigger or financial legality. No application constants changed.

Public Internet Archive CDX requests returned empty JSON arrays for [Miami payroll October 1–20 captures](https://web.archive.org/cdx/search/cdx?url=basketball-reference.com/contracts/MIA.html&output=json&filter=statuscode:200&from=20261001&to=20261020&collapse=timestamp:8) and the [bounded contracts-page wildcard](https://web.archive.org/cdx/search/cdx?url=basketball-reference.com/contracts/*.html&output=json&filter=statuscode:200&from=20261001&to=20261020&collapse=urlkey&fl=timestamp,original&limit=100). This is a negative index result for these queries, not proof no historical payroll exists elsewhere. No archived body was retrieved or admitted.

### Further composition evidence and bounded dispositions, November 16, 2026

The researcher retrieved the new bodies below. Parent re-downloaded/text-extracted the Tucson candidate PDF and directly compared its Detroit, New York and Utah columns. Detroit's 18 names/classes and Utah's 18 projected names/classes match. New York accounts for 17 compatible slots/classes, but a subsequent parent body check found garbled transcription, not independently spelled canonical identities. Publication versus observation/effectiveness remains distinct.

| Team / new source | Retrieved evidence | Disposition |
| --- | --- | --- |
| [Detroit / MLive, October 17, 21:43 ET](https://www.mlive.com/pistons/2026/10/pistons-make-two-cuts-to-roster-following-final-preseason-game.html) (`October 18 01:43Z`) | Standard: Cunningham, Jenkins, Joe, Lanier, Okorie, Robinson, Green, Holland, Huerter, Prince, Thompson, Collins, Duren, Reed, Smith; two-way Elijah Harkless, Isaac Jones, Ugonna Onyenso. Full first names in retrieved body match candidate, including Tolu Smith/Paul Reed and Javonte Green. Ukomadu/Williams cut. | Upgrade E→C for full secondary opening list; no official-list or final continuity certification. Parent's separate ordinary HTTP body check returned 403; researcher body remains the identified evidence, not a claimed parent retrieval. |
| [New York / October 19 podcast transcript](https://exa.ai/library/podcast/h4936km5x9z/episode/rf9z7mqkq63); researcher reports 19:10Z, parent body exposes date only | Accounts for 14 standard and three two-way slots corresponding to candidate Brunson/Hart/Towns/Bridges/Anunoby/Shamet/McBride/Drummond/Alvarado/Clarkson/Diawara/Kolek/Wiseman/Dadiet and McCullar/Nickel/Akins. Canonical spellings are from candidate, **not verbatim transcript**: retrieved text includes “Carl Anthony Towns,” “Mikhail Bridges,” “Bakom Dadie,” “Kevin McCullers Jr.” and other transcription errors. | Upgrade E→C for retrieved dated secondary opening commentary/list, not exact spelling/identity certification. Parent directly retrieved body; source says transcript data provided by Particle and podcast is unaffiliated with NBA. Full-list completeness is slot-level, with identity/provenance limits. |
| [Utah / SI, October 19](https://www.si.com/nba/jazz/onsi/utah-jazz-opening-night-roster-takes-shape-after-final-cuts-what-to-know), hour unavailable | **Projection:** Keyonte George, Darryn Peterson, Lauri Markkanen, Jaren Jackson Jr., Jusuf Nurkić, Isaiah Collier, Brice Sensabaugh, Ace Bailey, Kyle Filipowski, Jaxson Hayes, Svi Mykhailiuk, Josh Okogie, Josh Green, Mo Bamba, Tony Bradley; Alexander/Hinson/Ingram two-way. | Full candidate comparison improves, but projection is not finality/continuity proof. Remains E; later Bufkin move not backdated. |
| [Boston / Hardwood Houdini, October 18](https://hardwoodhoudini.com/dont-expect-celtics-fill-their-final-roster-spot-any-time-soon) | Carter final two-way slot; Uzan/McGlothan/DeVries/Gray waived; reports 14+3, without full final names. | Earlier count/cut evidence, not complete pre-cutoff list. Remains D for best full-list timing. |
| [Dallas / DMN, October 19, 10:00 CDT](https://www.dallasnews.com/sports/mavericks/article/mavs-waive-dwight-powell-22483639.php) (`15:00Z`) | Powell cut, 15 standard; no complete named standard/two-way list. | Corroborates count, not names; remains B. |
| [Portland / Sport News Africa](https://sportnewsafrica.com/en/news/nba-trail-blazers-the-keys-to-a-2026-2027-season-built-around-morant-lillard-and-avdija) | Published October 18 but body says roster updated October 20; 17 names, Kent/Tonje two-way, Youngblood availability “to be monitored.” | Internal timing inconsistency and no decisive Youngblood class. Remains E, no selection of standard versus two-way. |

Additional bounded searches for **Brooklyn, Chicago, Cleveland, Denver, Houston, Clippers, Atlanta, Charlotte and Oklahoma City** produced no new usable pre-cutoff final named list. Chicago's surfaced game-notes edition was November 11; CLE current/post-cutoff RealGM list, DEN October 20 preview and later/current roster results were excluded. Phoenix's already-inspected artwork and known Reath conversion were not new evidence; Timme/Spencer classes remain unsupported by the artwork. Exact unsuccessful query strings/URLs were not all retained in the worker handoff: these are bounded negative findings, not reproducible URL-level failures. Do not repeat those same broad opening-roster probes without a new artifact lead.

Parent also re-fetched the [NBA league-wide roster article](https://www.nba.com/news/nba-rosters-set-for-2026-27-regular-season): body displays October 20, 00:01 (timezone unavailable), whereas search displayed October 19, 17:01. It links current team rosters rather than preserving named historical lists. It **does not authenticate the Tucson PDF** or settle cutoff membership. A further exact-season NBA-hosted roster-PDF search returned no results; that is not proof no original exists.

**Current composition coverage:** A9/B1/C9/D4/E7. All 30 teams have an assessment and some reported contract evidence, but **0/30 complete financial ledgers** and no fully admitted initial snapshot. No new approximation approved.

## Point 2: Boston financial reconciliation at the November 1 cutoff

**Cutoff:** `2026-11-01T04:00:00Z` (00:00 EDT). **Research observed:** November 23, 2026. Boston's **$198,722,406** is a reproducible subtotal of published active-contract figures, not a cash payroll, verified Apron Team Salary, or spending limit. The [opening-cutoff pilot](HARD_CAP_EVIDENCE.md#boston-pilot-opening-cutoff-reconciliation) provides historical evidence, not authority to apply its October 20 approximation to November 1.

### Active Boston rows: historical figure cross-check

The [accepted roster candidate](../data/real-scenarios/2026-27/2026-11-01/roster-candidate.json) supplies the Boston NBA IDs. All 14 standard names match one row each in the [September 2, 07:56:46Z B-Ref team archive](https://web.archive.org/web/20260902075646/https://www.basketball-reference.com/contracts/BOS.html) and the [November 17 B-Ref global capture](../data/real-scenarios/2026-27/2026-11-17/contracts-players.json) (observed at `09:27:29.884Z`). All 14 figures agree. The two snapshots bracket the cutoff but do not prove uninterrupted financial terms; they are versions of the same source. The [October 7 report, archived October 10](https://web.archive.org/web/20261010155839/https://www.celticscrew.com/news/tatum-george-cap-sheet) already reported the matching subtotal, without a complete ledger or demonstrated independent sourcing.

| NBA person ID | Boston standard player | Published 2026–27 figure |
| --- | --- | ---: |
| `1628369` | Jayson Tatum | $58,456,566 |
| `202331` | Paul George | $54,126,380 |
| `1628401` | Derrick White | $30,348,000 |
| `1629011` | Mitchell Robinson | $15,044,000 |
| `1630573` | Sam Hauser | $10,848,215 |
| `1630202` | Payton Pritchard | $7,767,857 |
| `1631199` | Ron Harper Jr. | $3,150,752 |
| `1643416` | Chris Cenac Jr. | $2,988,120 |
| `1642864` | Hugo González | $2,923,560 |
| `1630568` | Luka Garza | $2,801,346 |
| `1631248` | Baylor Scheierman | $2,744,040 |
| `1629674` | Neemias Queta | $2,667,944 |
| `201144` | Mike Conley | $2,449,421 |
| `1641775` | Jordan Walsh | $2,406,205 |
| | **Subtotal of 14 figures** | **$198,722,406** |

The September table's $201,437,932 includes $1,357,763 each for Milos Uzan and Tucker DeVries. Neither is an active candidate. Removing those rows from the active subtotal does not determine their retained obligations. Devin Carter, Dillon Mitchell and Amari Williams are the three two-way candidates and are not missing standard rows; this subtotal does not assign them salary, proration or guarantee terms.

### Split the financial fields before using the subtotal

| Player | 2026–27 base salary | 2026–27 cap charge | Guarantee and options |
| --- | ---: | ---: | --- |
| Mike Conley | **$3,876,529** | **$2,449,421** | 2026–27 guarantee **unresolved**: dated reporting says fully guaranteed; the live individual tracker lists **$0**. Reported one-year term; no future option in the reviewed deal. |
| Mitchell Robinson | **$15,044,000** | **$15,044,000** | Live individual tracker reports **$15,044,000** guaranteed in 2026–27. Dated reporting supports a **2028–29 player option**; the tracker shows **$16,548,400** for that season. The option is not treated as exercised, and the $47,388,600 contract headline is not the current-year guarantee. |

- **Conley:** The [team's July 7 release](https://celtics.com/news/press-release-20260707-celtics-sign-mike-conley-jr) confirms the signing and 19 prior seasons but does not disclose terms. The [August 20 report](https://www.hoopsrumors.com/2026/08/nba-2026-offseason-check-in-boston-celtics.html) identifies a one-year veteran-minimum deal using the minimum salary exception. The [July 1 salary scale](https://www.hoopsrumors.com/2026/07/nba-minimum-salaries-for-2026-27.html), [CBA Article VII §3(f), p. 210](https://ak-static.cms.nba.com/wp-content/uploads/sites/4/2024/06/2023-NBA-Collective-Bargaining-Agreement-Final.pdf) and [SalarySwish's separate base and cap fields](https://www.salaryswish.com/players/mike-conley) support the split. The **$1,427,108** difference is the veteran-minimum reimbursement difference, not another Boston cap charge or a retained obligation. B-Ref's guarantee display uses the lower payroll figure and does not resolve the conflicting guarantee reports.
- **Robinson:** [NBA signing coverage](https://www.nba.com/news/mitchell-robinson-celtics-free-agency-2026) says the deal became official July 6. The [July 16 exception tracker](https://www.hoopsrumors.com/2026/07/how-teams-are-using-2026-27-mid-level-exceptions.html) lists $15,044,000 of non-taxpayer MLE used, and the August 20 report identifies the third-year player option. The [SalarySwish annual table](https://www.salaryswish.com/players/mitchell-robinson) corroborates base/cap and is the source for the reported annual guarantee, not a dated contract instrument. The reported exception use supports the **$209,015,000 first-apron restriction**; it does not verify Boston's exact apron salary.
- **Cutoff-sensitive options:** [October 30 reporting](https://www.hoopsrumors.com/2026/10/celtics-exercise-options-on-scheierman-gonzalez.html), citing the transaction log, says Boston had exercised both **2027–28** rookie-scale team options before cutoff. The [November 3 recap](https://www.hoopsrumors.com/2026/11/recap-of-2027-28-rookie-scale-option-decisions.html) lists **$3,062,640** for González (also in B-Ref) and **$4,952,992** for Scheierman versus B-Ref's **$4,952,993**. Keep Scheierman's exact future-year amount disputed; neither option changes the 2026–27 subtotal.

### Retained obligations and remaining proof

The earlier camp-cut reports support individual **zero guarantees**, not zero retained charges for Boston. The known Jackson/Yabusele stretches ended before 2026–27; Exhibit 10 affiliation bonuses are excluded from Team Salary, not added as dead money. The dated no-cap-hit report for Banton still conflicts with a live dead-money listing. No complete cutoff ledger shows which retained charges, if any, survived or how offsets and other apron adjustments were treated. A dash or blank on a live team sheet does not resolve that.

**Remaining Boston evidence gaps:** the other 12 standard rows still lack a complete field-by-field cash/cap review; individual guarantees, incentives and two-way terms remain incomplete. Do not publish a team cash total, Apron Team Salary or exact spending room from the working subtotal.

The [30-team November 1 finance reconciliation](REAL_SNAPSHOT_FINANCES_2026-11-01.md#point-2-working-financial-baseline-accepted) records the Banton follow-up, separates Milwaukee's clearing date from the earlier opening cutoff, and closes Point 2 as an accepted working baseline. The broader T6 snapshot work remains open; there is no database, Settings or scenario activation change.

## Checks

Run the focused projection regression tests with `bun run test -- tests/application/games/prepareRealSchedule.test.ts`. They cover strict cutoff behavior, aligned standings, unknown completion times, invalid/mismatched records, and unchanged input after rejection.

Track feature status and remaining work in `odd/tasks/boston-financial-core.md`.

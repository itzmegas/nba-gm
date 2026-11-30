# NBA 2026–27: path to the first playable snapshot

**Status as of November 18, 2026:** Start Today is the first target. We have versioned source captures, schedule classification, and a tested results/standings projection. We do not yet have a validated league snapshot at a single cutoff or a creation flow that can load it.

```mermaid
flowchart TD
    CUT["Monthly cutoff: first day at midnight in New York"]
    CUT --> ROS["Rosters: reconcile standard players and official two-ways"]
    ROS --> FIN["Contracts: separate active pay, cap hits, and retained charges"]
    CUT --> CAL["Schedule: bind NBA IDs and resolve unassigned Cup fixtures"]
    CAL --> RES["Results: prove Final before cutoff and derive standings"]
    ROS --> SNAP["One validated, versioned snapshot for all 30 teams"]
    FIN --> SNAP
    RES --> SNAP
    SNAP --> SAVE["Initialize an isolated save and activate only on success"]
    SAVE --> BOS["Next financial milestone: Boston signings and releases"]
```

## Decisions already made

| Area | Decision |
| --- | --- |
| Modern game settings | Offer only **Today** and **Season start**. Both use dated NBA data, not a date change over live rosters or a synthetic schedule. Historical creation and existing saves stay unchanged. Fantasy draft and disabling the cap are out of scope. |
| Priority and cutoff | **Today first**, using monthly snapshots for the MVP. The cutoff is the first day of the month at `00:00 America/New_York`; the first candidate is `2026-11-01T04:00:00Z`. [Basketball-Reference](https://www.basketball-reference.com/contracts/BOS.html) says it updates salaries monthly but gives no day or hour. The first-of-month cutoff is our convention, not a claim about the source. Season start remains separate (`2026-10-20T04:00:00Z` for 2026–27). |
| Rosters and freshness | Prioritize standard rosters. Use the official NBA G League tracker for Today two-way membership as an accepted approximation; keep discrepancies visible. Compare dated official moves and other sources when needed. Publication, observation, and effective time are different; the Atlanta/Utah cases do not establish a provider-wide refresh delay. |
| Standard contracts | Basketball-Reference first; ESPN Core only for a genuine gap after confirming identity, season, and the financial measure. Do not treat ESPN roster and Core as independent confirmation. Base salary, cap hit, guarantees, and options are distinct. |
| Two-way contracts | For the MVP, model one year at 50% of the rookie minimum ($678,882 full-season reference for 2026–27), with $0 cap charge while two-way. Do not model individual proration or guarantee schedules. This policy is documented, not wired into scenario creation. |
| Retained charges | Separate active contracts from obligations left with a team after a waiver or buyout, by team and season. Check one more dated source for discrepancies of at least $2M or those affecting a financial decision. Use a labeled estimate only with evidence; otherwise leave the charge pending. Never substitute zero or show exact cap room when it depends on a material unknown or estimate. |
| Fixtures, results, and standings | Include regular-season games, including Cup games that count toward the regular season. Exclude preseason, playoffs, and the Cup championship. Count only games proven final **strictly before** the cutoff. An observation of Final can prove completion by that time; it cannot stand in for the exact finish time. Derive standings from the same admitted results. |
| Financial gameplay | Boston's opening approximation is Boston-only: first-apron hard cap, known amounts counted once, and unproven minor initial residuals disclosed as omitted. Never zero an active standard salary or erase obligations generated in the save. Unknown financial inputs block only operations that need them. Check free agency at offer and execution; player trades stay blocked. The CBA is authoritative; Fanspo is a reference, and passing the trade preview is not server approval. |

## What still blocks the snapshot

| Gate | What exists | What is missing |
| --- | --- | --- |
| **1. Verify evidence for the monthly cutoff** | November 1 is the first candidate; November 17 captures are research inputs. | Verify roster and contract facts at November 1 and prove which games were already Final. A later capture cannot be relabeled as a November 1 edition. |
| **2. Reconcile all 30 rosters** | NBA/ESPN roster observations, official two-way membership, and a dated follow-up for Atlanta/Utah. | Establish membership at the selected cutoff, map stable player/team IDs, and resolve aliases and conflicting assignments. Do not treat an announced plan as a completed move. |
| **3. Apply the MVP contract policy** | A November 17 diagnostic found 19 exceptions: eight name variants, six multiple-payroll cases, and five missing rows. ESPN Core was sampled, not adopted as a bulk source. | Resolve or explicitly classify those exceptions for the selected cutoff; record active salaries, retained obligations, and material unknowns separately. Confirmed two-way classification must take precedence over a conflicting payroll row (e.g. Pete Nance); the live fallback checks salary first. |
| **4. Complete the schedule and results evidence** | The November 17 capture has 1,200 defined regular-season games (80 per team), six unresolved Cup entries, and 205 observed regular-season Finals. The cutoff projection is tested. | Map provider IDs to local IDs, choose how to handle still-unassigned fixtures without inventing matchups, and cover every candidate result with evidence before the cutoff. The 205 Finals were observed after that day's midnight, so the count is not an admitted result set. |
| **5. Validate and load one version** | The start selector and schedule projection exist in isolation. Modern creation still refreshes live rosters and runs the existing schedule initializer. | Bind the selected version to a new save and initialize its roster, contracts, schedule, scores, and standings together. Keep initial state tied to the same cutoff and prove that an initialization failure cannot leave an active partial save. |

**Season start is a separate backlog item.** The 30-team opening roster has been surveyed, but no full opening financial ledger has been validated. There were no regular-season results before opening midnight; the remaining schedule work is fixture revisions, ID/home-away mapping, and unresolved Cup slots. November observations are not proof of October membership or terms.

## First local milestone

Produce a single offline reconciliation report for November 1 from the existing captures plus targeted dated evidence. Review only gaps that affect roster identity, a pre-cutoff result, or a financial decision. If the evidence cannot support that cutoff, report the exact failures instead of filling them with live values or guesses.

- [ ] One version records season, cutoff, provenance, approximations, and unresolved facts.
- [ ] All 30 teams have reconciled rosters and no duplicated player ownership; no missing standard salary is silently zeroed.
- [ ] Every projected win and loss traces to an admitted score; no result after the cutoff leaks in.
- [ ] An isolated local creation test loads the version without live roster substitution, and a failure does not activate a partial game.

Afterward, continue with Boston's shared financial calculation and authoritative offer/signing and release checks. Do not make full CBA coverage, trade enablement, or public redistribution part of the first local snapshot.

Evidence and tracking: [real scenario sources](REAL_GAME_SCENARIOS.md) · [opening roster analysis](OPENING_ROSTER_ANALYSIS.md) · [hard cap evidence](HARD_CAP_EVIDENCE.md) · [Trade Rulebook](NBA_BUSINESS_RULES.md#trade-rulebook) · [task log](../odd/tasks/boston-financial-core.md).

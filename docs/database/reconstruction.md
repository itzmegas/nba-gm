# Database reconstruction findings

**2026-12-16 · `develop` at `9eee4ff` · repository and historical evidence only.**
The [roadmap](roadmap.md) describes the target. No live catalog comparison or
complete clean installation was performed for this assessment.

## What a fresh installation needs

| Layer | Evidence | Consequence |
|---|---|---|
| Schema | [Ten migrations](../../supabase/migrations/) cover the original schema and RLS, reconciliation through 056, contract compatibility, trades, NBA Cup and NBA Today. | Use the resulting behavior as the comparison point, not the contents of any single file. |
| Security | The [recovered baseline](../../supabase/baseline/README.md) reproduces observed permissions and omits historical data backfills. | Review policies, grants and privileged functions before adopting them. Do not replay reconciliation SQL on production. |
| Game data | [Seeding is disabled](../../supabase/config.toml). [Roster loading](../../src/application/hooks/roster/useRoster.ts) combines global players, game state and contracts. | An empty schema cannot prove that a new game is playable. |
| Dated scenarios | The [December migration](../../supabase/migrations/20261203100000_nba_today_december.sql) pins allowed hashes but does not insert December's snapshot. | Preserve source data, identity mappings and snapshot provenance separately from schema definitions. |

### Why not start from `scripts/schema.sql`?

A static count of distinct `CREATE` names found 42 tables in the [legacy schema](../../scripts/schema.sql)
and 45 in the migration files. The latter also define `game_today_contracts`,
`game_today_snapshots` and `nba_today_internal.admitted_starts`. These counts
are not a catalog diff: they cannot establish effective grants, overloads or final definitions.
Some SQL tests still read the legacy schema, including the [trade runner](../../scripts/test-supabase-step31.py).
Retire that copy only after those tests exercise the replacement.

### Same migration version, different trade behavior

Historical TEST deployment records point to `38e3548` for `20261110100000`.
That version rejected player trades with `HARD_CAP_UNKNOWN`. The [develop version](../../supabase/migrations/20261110100000_authoritative_trade_boundary.sql)
adds opt-in request checks and delegates transfers to the existing transactional RPC.
Matching version numbers do not prove matching functions. Preserve valid player,
pick and mixed trades, ownership checks, rollback and existing error contracts.
Do not assume the live project still matches the historical record.

## What to preserve before retiring anything

- **Reference data:** inventory teams, player identities, rosters, salaries, agreements,
  schedules and historical eras. Trace `scripts/seed-teams.ts`, `scripts/ingest_data.py`,
  `scripts/seed_contracts.py` and the historical loaders. Their minimum subset,
  order and dependence on external feeds are not yet verified.
- **Per-game behavior:** preserve game creation, simulation, finances, trades,
  standings, playoffs and offseason transitions. Existing saves are separate
  from reference data; decide explicitly which to keep.
- **Scenario work:** comparing `feat/real-game-scenarios` at `21d8267` with
  `9eee4ff`, only the trade file differs under `supabase/migrations/`. The branch
  also changes 33 files under `src/` relative to the common ancestor. Preserve
  NBA Today starts, Cup scheduling and real contract data as compatibility targets;
  the SQL overlap does not establish that the UI or imports work on `develop`.
- **Platform dependencies:** inventory uses of `auth.users`, `auth.uid()`,
  `auth.role()`, role grants, RLS and direct client construction. Keep equivalent
  ownership enforcement when moving any operation behind a future API.

Keep the original SQL, verification reports and source datasets until a clean
rebuild proves what can be regenerated. The [historical runbook](deployment-runbook.md)
documents the earlier evidence, not permission to reset either hosted project.

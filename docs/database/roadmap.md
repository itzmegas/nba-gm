# Database and infrastructure roadmap

**Direction agreed 2026-12-16 · planning only.** Target one reproducible local
environment and one hosted Supabase project for the MVP. Keep PostgreSQL.
Do not replace the backend now. See the [diagnosis](reconstruction.md) for
the current gaps and the two versions of the trade migration.

## 1. Consolidate the schema

Use `supabase/migrations/` as the single source for new schema changes.
Build a clean starting schema in isolation, not by concatenating old SQL.
Compare its tables, constraints, indexes, functions, triggers, RLS policies and
grants against a disposable replay of the ten migrations. Explain intentional
differences, especially security corrections. Keep seed data separate.

**Done when:** a fresh database reproduces the required behavior, including
authorized and denied operations. Existing tests no longer need a separate
schema mirror before it is retired. Never rewrite a deployed history in place.

## 2. Make local development reproducible

Document a local Docker-based Supabase setup, required inputs and repeatable
data loading. Distinguish a small deterministic test fixture from the catalog
needed for a real season. Include a way to verify snapshot identity and dates.

**Done when:** from a clean checkout without hosted credentials, a developer
can rebuild twice, sign in, create a game, inspect rosters and contracts,
trade players and picks, and simulate through the offseason. Verify that a
second user cannot access the first user's save.

**Scenario scope:** reuse compatible parts of `feat/real-game-scenarios`.
Check November and December NBA Today starts, Cup progression and financial
data against their reference snapshots. If a feature needs substantial new
work, record the gap and estimate it separately rather than merging the entire
branch or silently dropping its data.

## 3. Move to one hosted project

Choose the destination only after local verification. Inventory unique data,
export what must survive and test restoration before any retirement. Reassess
the TEST-only workflow in PR #22 for the single-target model; do not redirect
it to another database by changing a secret.

**Done when:** the approved hosted target passes the same game and access
checks, with a tested recovery path. Provisioning, deployment and removal of
either existing project require separate explicit authorization.

## 4. Measure cost per save

Record database and index size after loading the catalog, creating a save,
simulating a full season and adding subsequent seasons. Compare multiple saves
and measure outbound traffic separately. Check current provider quotas then.

**Done when:** measured growth supports an estimate of seasons and simultaneous
saves the hosted project can sustain, with assumptions documented.

## 5. Continue the MVP

Keep shipping gameplay. Route new persistence work through repository
interfaces and keep provider-specific code out of domain rules. Track the
remaining direct SDK calls and authentication dependencies.

**Done when:** the MVP gameplay flows run locally and remotely and the remaining
provider dependencies are known. A backend rewrite is not an MVP prerequisite.

## 6. Evaluate a self-hosted API after the MVP

Try one complete use case through an application-owned API backed by PostgreSQL.
Compare it with the existing path for authorization, consistency, performance
and operating cost. Include backups and recovery in the comparison.

**Decision point:** if the trial justifies migration, expand incrementally toward
a frontend, API and PostgreSQL running together under Docker Compose. Otherwise
keep the current stack. No API framework or hosting provider is selected yet.

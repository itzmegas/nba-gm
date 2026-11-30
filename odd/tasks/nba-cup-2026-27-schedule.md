# 2026–27 NBA Cup-dependent calendar
Branch: `feat/real-game-scenarios` · Baseline: `e17a951` · Delivery: `exception-ok` for the coherent local change, no publishing
Checks: Bun/Vitest, isolated PostgreSQL 17, TypeScript, Biome

## Specs

- S1 — “Usá como especificación `docs/REAL_SNAPSHOT_CALENDAR_2026-27.md` y el commit `e17a951`. El punto 1 ya está verificado en producción: para resolver un equipo, buscá por `teams.nba_id` y usá `teams.id` como UUID local. No hardcodees UUIDs ni vuelvas a consultar producción para este trabajo.”
- S2 — “Partí de los 1.200 partidos base, que ya incluyen la fase de grupos. Generá los pendientes según los resultados de la partida:” / “Al cerrar grupos: 4 cuartos de final (4–5 dic.) y 22 partidos de los equipos no clasificados (6–7 o 9–10 dic.).” / “Al cerrar cuartos: 2 semifinales (8 y/o 9 dic.) y 2 partidos entre perdedores de cuartos (7, 9 o 10 dic.).”
- S3 — “Usá las reglas de la Cup para definir cruces y localías. Para las horas que asigne el simulador, usá franjas ET de partidos comparables y marcalas como simuladas. No reutilices los seis placeholders ni les asignes cruces o IDs oficiales a los partidos simulados.”
- S4 — “Agregá pruebas que verifiquen cuándo se generan los partidos, que no se dupliquen si se vuelve a procesar una fase y que los 30 equipos terminen con exactamente 82 partidos de temporada regular. La final de la Cup no cuenta.”
- S5 — “No cambies el snapshot inicial del 1 de noviembre de 2026 a las 04:00 UTC ni incorpores retroactivamente resultados o anuncios reales posteriores.”
- S6 — “Trabajá y probá en local. No modifiques producción, no hagas push y preservá los cambios locales ajenos.”

## Tasks

- [x] T1 · S1–S6 · inline (one dependent behavior) · Functional and independent verification passed; implementation is in the work-unit commit containing this entry. Risk: item 4 (phase-close writes share the simulation transaction).

## Log

### L1 — User request

Implementá el punto 2 del calendario NBA 2026–27: la programación en el simulador de los 30 partidos de temporada regular que dependen de la NBA Cup.

Usá como especificación `docs/REAL_SNAPSHOT_CALENDAR_2026-27.md` y el commit `e17a951`. El punto 1 ya está verificado en producción: para resolver un equipo, buscá por `teams.nba_id` y usá `teams.id` como UUID local. No hardcodees UUIDs ni vuelvas a consultar producción para este trabajo.

Partí de los 1.200 partidos base, que ya incluyen la fase de grupos. Generá los pendientes según los resultados de la partida:
- Al cerrar grupos: 4 cuartos de final (4–5 dic.) y 22 partidos de los equipos no clasificados (6–7 o 9–10 dic.).
- Al cerrar cuartos: 2 semifinales (8 y/o 9 dic.) y 2 partidos entre perdedores de cuartos (7, 9 o 10 dic.).

Usá las reglas de la Cup para definir cruces y localías. Para las horas que asigne el simulador, usá franjas ET de partidos comparables y marcalas como simuladas. No reutilices los seis placeholders ni les asignes cruces o IDs oficiales a los partidos simulados.

Agregá pruebas que verifiquen cuándo se generan los partidos, que no se dupliquen si se vuelve a procesar una fase y que los 30 equipos terminen con exactamente 82 partidos de temporada regular. La final de la Cup no cuenta. No cambies el snapshot inicial del 1 de noviembre de 2026 a las 04:00 UTC ni incorpores retroactivamente resultados o anuncios reales posteriores.

Trabajá y probá en local. No modifiques producción, no hagas push y preservá los cambios locales ajenos.

### L2 — Evidence

- The existing live career creation does not admit a real snapshot. Preserve that boundary; attach phase scheduling to a career populated with the actual base schedule rather than changing which scenarios are admitted.
- NBA Cup 101 (October 28) specifies group/seed tiebreaks, regulation-only scoring, higher seed hosting QFs/semis, and 20 intra- plus two interconference games among nonqualifiers. Its matchup formula is not published in full.
- Receipt-driven development is off at clone scope. Local checkout already has unrelated documentation changes.

### L3 — Local proof before independent verification

- RED: isolated PostgreSQL reported missing base loader; three presentation/repository assertions failed against the previous code (missing simulated tip and incomplete pagination).
- GREEN: `bun scripts/test-nba-cup-postgres.ts` covers the 1,200 real base fixtures, rollback and replay, overtime engine parity, and 30 teams with 82 played regular-season games. The first advance now plays any scheduled opening-day fixtures rather than skipping the calendar date at the midnight cutoff.
- `bun run test`: 1,296 passed. `bun run typecheck`: passed. Changed TypeScript and TSX pass Biome. Global `bun biome check` reports 84 errors; the archived `e17a951` baseline reports the same count.
- Size forecast exceeded 400 authored lines. The SQL migration contains the existing sandboxed possession engine and daily transaction bodies with minimal changes; splitting their tests or keeping two deployment paths would not simplify the feature.

### L4 — Verification handoff

- Independent verifier found no reproduced blocker but its isolated harness failed before behavioral assertions. No independent PASS is claimed; concurrent execution remains independently unverified.
- Added the verifier's four-outcome hosting probe to the maintained SQL test and reran `bun scripts/test-nba-cup-postgres.ts`: passed, including the two-away-wins case.
- All changes remain local, with the unrelated edits untouched and the index empty. Pending decision: authorize another independent run using the maintained runner rather than rebuilding a fresh test harness.

### L5 — Independent verification completed

- User: “Si, repeti la verificacion por favor, luego commiteamos.”
- Maintained PostgreSQL runner and typecheck passed independently. Concurrent same-game phase closes applied results exactly once with 26 and then 30 unique slots. Replay preserved the state digest; legacy behavior matched `e17a951`.
- Fixed the supplemental probe's scratch fixture date to isolate the intended slot collision. Targeted rerun confirmed no state change across games, fixtures, standings, and box scores.

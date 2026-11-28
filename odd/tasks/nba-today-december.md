# NBA Today December offline snapshot
Branch: `feat/real-game-scenarios`; baseline `16a6107`; delivery: ask-on-risk (local only).
Runner: `bun run --no-env-file test`; forecast: ~400 authored lines for the offline unit, no dataset fabrication.

## Specs

- S1: “Ahora Usá la evidencia reunida para el corte 2026-12-01T05:00:00Z y extendé el comando local de NBA Today para construir un paquete reproducible de diciembre. El comando debe recibir el corte explícito, generar los bytes exactos del payload y reportar su SHA-256 y los faltantes. Si falta evidencia indispensable, no emitas un paquete listo para admitir ni uses noviembre como fallback.”
- S2: “Verificá identidades, conferencias por equipo (15 East / 15 West), calendario, resultados demostrados como Final estrictamente antes del corte, posiciones y estado de la Copa. Dejá explícitos los importes financieros desconocidos.”
- S3: “Agregá pruebas que preserven el hash exacto de noviembre y demuestren que diciembre incompleto se rechaza sin emitir payload.”
- S4: “Mostrame qué evidencia usaste, qué pruebas pasaron y qué queda bloqueado. Dejá la programación mensual y la admisión de diciembre para pasos separados. No cambies las guardas de admisión, no escribas en Supabase y no hagas push.”

## Tasks

- T1 — S1–S4 — inline; one offline behavior, no parallel writer reason — verified — work-unit commit: `feat: build December NBA Today snapshots offline`.
- T2 — S1–S2, S4 — inline — blocked pending cutoff evidence — no commit; build and verify the real artifact offline once the indispensable inputs exist.

## Log

### L1 — Original request

Ahora Usá la evidencia reunida para el corte 2026-12-01T05:00:00Z y extendé el comando local de NBA Today para construir un paquete reproducible de diciembre. El comando debe recibir el corte explícito, generar los bytes exactos del payload y reportar su SHA-256 y los faltantes. Si falta evidencia indispensable, no emitas un paquete listo para admitir ni uses noviembre como fallback.

Verificá identidades, conferencias por equipo (15 East / 15 West), calendario, resultados demostrados como Final estrictamente antes del corte, posiciones y estado de la Copa. Dejá explícitos los importes financieros desconocidos. Agregá pruebas que preserven el hash exacto de noviembre y demuestren que diciembre incompleto se rechaza sin emitir payload.

Mostrame qué evidencia usaste, qué pruebas pasaron y qué queda bloqueado. Dejá la programación mensual y la admisión de diciembre para pasos separados. No cambies las guardas de admisión, no escribas en Supabase y no hagas push.

### L2 — Starting evidence

The local clock is still November 28. No December input set was found in the worktree; Engram #3847 and #3848 record the manual capture plan, not cutoff evidence. November's existing offline pilot and admission remain unchanged.

### L3 — Implementation and local verification

Risk: item 3 (the December preflight reuses the identity-binding logic already called by the November audit).
The single offline work unit exceeds the planning estimate: it keeps the validation rules, command regressions and evidence format together rather than splitting unproven stages. This does not change delivery scope.

- RED: the old CLI returned usage/unsupported cutoff instead of a December blocker report, and the initial test scaffold could not emit a validated candidate or diagnose invalid inputs.
- GREEN: 20 focused tests passed, including synthetic December reproduction, raw capture hash mismatch, a finish exactly at cutoff, incomplete inputs, and the pinned November digest. Scoped Biome, TypeScript and `git diff --check` passed; repository-wide Biome still reports 101 existing diagnostics.
- The baseline differential compared stdout, stderr and exit code for November and another unsupported cutoff; both matched byte-for-byte. The default December path returned exit 1, seven missing sections, `sha256: null` and zero stdout bytes.
- December reuses three hash-pinned historical inputs: November roster for movement replay, November 17 base fixture identities and Cup draw, and final 2025–26 tiebreaker records. No historical December data or hash claimed.

### L4 — Independent verification and correction

- Full offline Vitest before the correction: 1,374 tests in 159 files, no failures; the database integration runner was not invoked.
- Independent verification preserved the legacy November bytes but reproduced four blockers: unsupported backdating of Final observations, invalid Cup seeds/reserved IDs/dates, discarded ordinary-game regulation scores, and changed November misuse diagnostics.
- Seven regression probes failed before the correction and passed afterward. The correction requires a same-time capture for observation-only game status, verifies assigned Cup seeds/hosts, known round IDs and windows, rejects regulation scores outside Cup group play, and retains the baseline usage error for November. After the correction: 27 focused tests, TypeScript, scoped Biome and whitespace passed.
- Corrected full offline Vitest: 1,381 tests in 159 files, no failures.
- Independent recheck: seven rejection probes and five positive controls passed; all four blockers closed. November matched the baseline bytes, stderr and exit status. Clone-local receipt-driven review is disabled.
- T2 remains blocked until the real cutoff evidence index and original captures, plus a private local catalog with conferences, are available. Re-run the documented command and validate the real sources against the normalized evidence; no admission or scheduler work in this feature.

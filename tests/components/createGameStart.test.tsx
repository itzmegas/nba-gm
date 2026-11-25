// @vitest-environment happy-dom

import { spawnSync } from "node:child_process";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { z } from "zod";
import NewGamePage from "@/app/(protected)/games/new/page";
import { useGame } from "@/application/hooks/games/useGame";
import { useAdvanceDay } from "@/application/hooks/simulation/useAdvanceDay";
import { I18nProvider } from "@/application/providers/I18nProvider";
import { useGameStore } from "@/application/stores/useGameStore";
import { CapSpaceWidget } from "@/components/dashboard/cap-space-widget";

const { rpc, from, legacyCreate, push } = vi.hoisted(() => ({
  rpc: vi.fn(),
  from: vi.fn(),
  legacyCreate: vi.fn(),
  push: vi.fn(),
}));
const cutoff = "2026-11-01T04:00:00+00:00";
const gameId = "00000000-0000-4000-8000-000000000001";
const teamId = process.env.NBA_TODAY_TEST_TEAM ?? "00000000-0000-4000-8000-000000000002";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh: vi.fn() }) }));
vi.mock("@/app/ui-preview/fonts", () => ({ display: { className: "barlow-condensed" } }));
vi.mock("@/infrastructure/supabase/client", () => ({ createClient: () => ({ from, rpc }) }));
vi.mock("@/application/hooks/games/useCreateGame", () => ({
  useCreateGame: () => ({ mutateAsync: legacyCreate }),
}));
vi.mock("@/application/hooks/teams/useTeams", () => ({
  useTeams: () => ({
    data: [{ id: teamId, name: "Boston Celtics", city: "Boston", abbreviation: "BOS" }],
  }),
}));

beforeEach(() => {
  vi.resetAllMocks();
  useGameStore.getState().resetCreateFlow();
  legacyCreate.mockResolvedValue({ id: gameId });
});
afterEach(cleanup);

function renderForm() {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <I18nProvider locale="es">
        <NewGamePage />
      </I18nProvider>
    </QueryClientProvider>
  );
  fireEvent.click(screen.getByText("Boston Celtics", { selector: "h3" }));
  return screen.getByRole<HTMLButtonElement>("button", { name: "Crear partida" });
}

it("creates and opens a Today save using only its admitted cutoff", async () => {
  rpc.mockResolvedValueOnce({ data: { cutoff, available: true }, error: null });
  rpc.mockResolvedValueOnce({ data: gameId, error: null });
  const create = renderForm();
  expect(screen.getByRole<HTMLInputElement>("radio", { name: "Inicio de temporada" }).checked).toBe(
    true
  );
  fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
  await screen.findByText(/2026-11-01/);
  await waitFor(() => expect(create.disabled).toBe(false));
  fireEvent.click(create);
  await waitFor(() => expect(push).toHaveBeenCalledWith(`/games/${gameId}/dashboard`));
  expect(rpc.mock.calls).toEqual([
    ["get_nba_today_start"],
    [
      "start_nba_today_game",
      { p_name: "Boston Celtics Franchise Save", p_selected_team_id: teamId, p_cutoff: cutoff },
    ],
  ]);
  expect(legacyCreate).not.toHaveBeenCalled();
});

it("shows why an unavailable cutoff cannot create a game", async () => {
  rpc.mockResolvedValue({
    data: { cutoff: "2026-12-01T05:00:00+00:00", available: false },
    error: null,
  });
  const create = renderForm();
  fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
  expect(await screen.findByText(/No hay un snapshot admitido.*2026-12-01/)).toBeTruthy();
  expect(create.disabled).toBe(true);
  fireEvent.click(create);
  expect(rpc.mock.calls).toEqual([["get_nba_today_start"]]);
  expect(legacyCreate).not.toHaveBeenCalled();
  expect(push).not.toHaveBeenCalled();
});

it("does not try the old flow when the admitted cutoff changes before submit", async () => {
  rpc
    .mockResolvedValueOnce({ data: { cutoff, available: true }, error: null })
    .mockResolvedValueOnce({ data: null, error: { code: "PT409" } })
    .mockResolvedValueOnce({
      data: { cutoff: "2026-12-01T05:00:00+00:00", available: false },
      error: null,
    });
  const create = renderForm();
  fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
  await waitFor(() => expect(create.disabled).toBe(false));
  fireEvent.click(create);
  expect(await screen.findByText(/No se creó la partida/)).toBeTruthy();
  await screen.findByText(/No hay un snapshot admitido.*2026-12-01/);
  expect(legacyCreate).not.toHaveBeenCalled();
  expect(push).not.toHaveBeenCalled();
  expect(create.disabled).toBe(true);
});

it("keeps the opening-day submission unchanged", async () => {
  fireEvent.click(renderForm());
  await waitFor(() =>
    expect(legacyCreate).toHaveBeenCalledExactlyOnceWith({
      name: "Boston Celtics Franchise Save",
      selectedTeamId: teamId,
      seasonYear: 2026,
      seasonEraId: "modern",
      simulationDate: new Date("2026-10-15T00:00:00.000Z"),
    })
  );
  expect(rpc).not.toHaveBeenCalled();
});

it("uses historical inputs even after selecting Today", async () => {
  rpc.mockResolvedValue({ data: { cutoff, available: true }, error: null });
  const create = renderForm();
  fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
  await screen.findByText(/2026-11-01/);
  fireEvent.click(screen.getByRole("button", { name: /Base era LeBron/ }));
  expect(screen.queryByRole("radio")).toBeNull();
  fireEvent.click(create);
  await waitFor(() =>
    expect(legacyCreate).toHaveBeenCalledExactlyOnceWith({
      name: "Boston Celtics Franchise Save",
      selectedTeamId: teamId,
      seasonYear: 2010,
      seasonEraId: "lebron",
      simulationDate: new Date("2010-10-26T00:00:00.000Z"),
    })
  );
  expect(rpc.mock.calls).toEqual([["get_nba_today_start"]]);
});

it("fails closed on malformed availability and still allows a Jordan start", async () => {
  rpc.mockResolvedValue({ data: { cutoff: "2026-11-01", available: true }, error: null });
  const create = renderForm();
  fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
  expect(await screen.findByText(/No se pudo comprobar la disponibilidad/)).toBeTruthy();
  expect(create.disabled).toBe(true);
  expect(legacyCreate).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: /Base era Jordan/ }));
  expect(screen.queryByRole("radio")).toBeNull();
  fireEvent.click(create);
  await waitFor(() =>
    expect(legacyCreate).toHaveBeenCalledExactlyOnceWith({
      name: "Boston Celtics Franchise Save",
      selectedTeamId: teamId,
      seasonYear: 1995,
      seasonEraId: "jordan",
      simulationDate: new Date("1995-11-03T00:00:00.000Z"),
    })
  );
  expect(rpc.mock.calls).toEqual([["get_nba_today_start"]]);
});

const container = process.env.NBA_TODAY_TEST_CONTAINER;
if (container) {
  it("plays the isolated Today pilot through the form, saved game query and simulation hook", async () => {
    // Only the Supabase transport is substituted. PostgreSQL applies the same authenticated role and RLS.
    function authenticated(query: string): { data: unknown; error: null } {
      if (!/^[a-f0-9]{64}$/.test(container ?? ""))
        throw new Error("Expected a disposable container ID");
      const { status, stdout, stderr } = spawnSync(
        "docker",
        [
          "--host",
          "unix:///var/run/docker.sock",
          "exec",
          "-i",
          container ?? "",
          "psql",
          "-XqAt",
          "-v",
          "ON_ERROR_STOP=1",
          "-U",
          "postgres",
        ],
        {
          encoding: "utf8",
          input: `BEGIN; SET LOCAL ROLE authenticated;
            SET LOCAL request.jwt.claim.sub = '${gameId}';
            SET LOCAL request.jwt.claim.role = 'authenticated';
            ${query}
            COMMIT;`,
        }
      );
      if (status !== 0) throw new Error(stderr);
      return { data: JSON.parse(stdout), error: null };
    }
    const literal = (value: string) => `'${value.replaceAll("'", "''")}'`;
    rpc.mockImplementation((name, args) => {
      switch (name) {
        case "get_nba_today_start":
          return authenticated("SELECT public.get_nba_today_start();");
        case "start_nba_today_game":
          expect(args).toEqual({
            p_name: "Boston Celtics Franchise Save",
            p_selected_team_id: teamId,
            p_cutoff: cutoff,
          });
          return authenticated(`SELECT to_json(public.start_nba_today_game(
            ${literal(args.p_name)},${literal(args.p_selected_team_id)},${literal(args.p_cutoff)}));`);
        case "advance_simulation_day":
          expect(args.p_expected_date).toBe("2026-11-01");
          return authenticated(`SELECT jsonb_agg(r) FROM public.advance_simulation_day(
            ${literal(z.uuid().parse(args.p_game_id))},'2026-11-01') r;`);
        case "is_nba_today_game":
          return authenticated(
            `SELECT to_json(public.is_nba_today_game(${literal(z.uuid().parse(args.p_game_id))}));`
          );
        default:
          throw new Error(`Unexpected RPC: ${name}`);
      }
    });
    from.mockImplementation((table) => {
      expect(table).toBe("games");
      return {
        select: () => ({
          eq: (column: string, id: string) => ({
            single: () => {
              expect(column).toBe("id");
              return authenticated(
                `SELECT to_json(g) FROM public.games g WHERE id=${literal(z.uuid().parse(id))};`
              );
            },
          }),
        }),
      };
    });
    const create = renderForm();
    fireEvent.click(screen.getByRole("radio", { name: "Comenzar hoy" }));
    await waitFor(() => expect(create.disabled).toBe(false));
    fireEvent.click(create);
    await waitFor(() => expect(push).toHaveBeenCalledOnce());
    expect(legacyCreate).not.toHaveBeenCalled();
    const href = String(push.mock.calls[0][0]);
    expect(href).toMatch(/^\/games\/[-a-f0-9]+\/dashboard$/);
    const id = z.uuid().parse(href.split("/")[2]);

    function OpenedSave() {
      const { data: game } = useGame(id);
      const advance = useAdvanceDay();
      if (!game) return null;
      return (
        <>
          <h1>{game.name}</h1>
          <output>
            {game.status} {game.simulationDate.toISOString().slice(0, 10)}
          </output>
          <CapSpaceWidget gameId={id} teamId={game.selectedTeamId} />
          <button
            type="button"
            onClick={() => advance.mutate({ gameId: id, simulationDate: game.simulationDate })}
          >
            Advance
          </button>
        </>
      );
    }
    cleanup();
    render(
      <QueryClientProvider client={new QueryClient()}>
        <I18nProvider locale="en">
          <OpenedSave />
        </I18nProvider>
      </QueryClientProvider>
    );
    await screen.findByRole("heading", { name: "Boston Celtics Franchise Save" });
    expect(screen.getByText("active 2026-11-01")).toBeTruthy();
    expect(await screen.findByText(/Payroll and cap room are unavailable/)).toBeTruthy();
    expect(screen.queryByText("available cap room")).toBeNull();
    expect(screen.queryByText("$0")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Advance" }));
    expect(await screen.findByText("active 2026-11-02")).toBeTruthy();
  }, 20_000);
}

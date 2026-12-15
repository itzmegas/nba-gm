// @vitest-environment happy-dom

import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import {
  act,
  cleanup,
  fireEvent,
  render,
  renderHook,
  screen,
  within,
} from "@testing-library/react";
import type { ReactNode } from "react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import LeagueLeadersPage from "@/app/(protected)/games/[gameId]/dashboard/league/leaders/page";
import { useAdvanceDay } from "@/application/hooks/simulation/useAdvanceDay";
import { useAdvanceRange } from "@/application/hooks/simulation/useAdvanceRange";
import { I18nProvider } from "@/application/providers/I18nProvider";
import {
  BATCH_SIMULATION_MODE,
  useBatchSimulationStore,
} from "@/application/stores/useBatchSimulationStore";
import { boxScoreFixture } from "@/infrastructure/repositories/boxScore.test-fixture";

const { rpc, useGame } = vi.hoisted(() => ({ rpc: vi.fn(), useGame: vi.fn() }));
vi.mock("@/infrastructure/supabase/client", () => ({ createClient: () => ({ rpc }) }));
vi.mock("@/application/hooks/games/useGame", () => ({ useGame }));
vi.mock("@/app/ui-preview/fonts", () => ({ display: { className: "barlow-condensed" } }));

const gameId = "11111111-1111-4111-8111-111111111111";
const seasonYear = 2026;
const statisticsArgs = { p_game_id: gameId, p_season_year: seasonYear, p_phase: "regular_season" };

function player(index: number, gamesPlayed: number, points: number, rebounds = 0, assists = 0) {
  const box = boxScoreFixture().players[index];
  return {
    playerId: box.playerId,
    playerName: box.playerName,
    gamesPlayed,
    totals: { ...box, points, offensiveRebounds: rebounds, assists },
  };
}

async function show(locale: "en" | "es" = "en") {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const params = Promise.resolve({ gameId });
  function wrapper({ children }: { children: ReactNode }) {
    return (
      <QueryClientProvider client={queryClient}>
        <I18nProvider locale={locale}>{children}</I18nProvider>
      </QueryClientProvider>
    );
  }
  await act(async () => {
    render(<LeagueLeadersPage params={params} />, { wrapper });
  });
  return wrapper;
}

function playerOrder() {
  return screen.getAllByRole("rowheader").map((cell) => cell.textContent);
}

beforeEach(() => {
  rpc.mockReset();
  useGame.mockReset();
  useGame.mockReturnValue({ data: { seasonYear } });
});
afterEach(cleanup);

it("ranks unrounded regular-season averages, breaks ties by appearances then ID, and switches metrics", async () => {
  rpc.mockResolvedValue({
    data: {
      completedGames: 32,
      coveredGames: 30,
      players: [
        player(4, 1, 20, 0, 8),
        player(0, 1, 20),
        player(2, 30, 600, 150),
        player(1, 24, 481, 48),
        player(3, 2, 10, 20, 4),
      ],
    },
    error: null,
  });
  await show();

  const table = await screen.findByRole("table");
  expect(useGame).toHaveBeenCalledWith(gameId);
  expect(rpc).toHaveBeenCalledExactlyOnceWith("get_player_season_statistics", statisticsArgs);
  expect(screen.getByText("26-27 · Regular season · Per game")).toBeTruthy();
  expect(screen.getByText("30 of 32 completed games with player stats")).toBeTruthy();
  expect(screen.getByText(/Partial coverage/)).toBeTruthy();
  expect(playerOrder()).toEqual(["Player 2", "Player 3", "Player 1", "Player 5", "Player 4"]);
  expect(
    within(table).getByRole("columnheader", { name: "Points" }).getAttribute("aria-sort")
  ).toBe("descending");
  const firstTwo = within(table).getAllByRole("row").slice(1, 3);
  expect(firstTwo.map((row) => within(row).getAllByRole("cell")[2].textContent)).toEqual([
    "20.0",
    "20.0",
  ]);

  fireEvent.click(within(table).getByRole("button", { name: "Total rebounds" }));
  expect(playerOrder()[0]).toBe("Player 4");
  fireEvent.click(within(table).getByRole("button", { name: "Assists" }));
  expect(playerOrder()[0]).toBe("Player 5");
  const firstRow = within(table).getAllByRole("row")[1];
  expect(
    within(firstRow)
      .getAllByRole("cell")
      .map((cell) => cell.textContent)
  ).toEqual(["1", "1", "20.0", "0.0", "8.0"]);
});

it.each([
  [0, false],
  [20, true],
])("does not fabricate player rows when there are %i completed games without statistics", async (completedGames, partial) => {
  rpc.mockResolvedValue({ data: { completedGames, coveredGames: 0, players: [] }, error: null });
  await show("es");

  expect(
    await screen.findByText(
      `0 de ${completedGames} partidos finalizados con estadísticas individuales`
    )
  ).toBeTruthy();
  expect(Boolean(screen.queryByText(/Cobertura parcial/))).toBe(partial);
  expect(screen.getByText(/Todavía no hay participaciones/)).toBeTruthy();
  expect(screen.queryByRole("table")).toBeNull();
});

it("retries a failed statistics read without treating it as empty data", async () => {
  rpc
    .mockResolvedValueOnce({ data: null, error: { message: "Unavailable" } })
    .mockResolvedValueOnce({
      data: { completedGames: 1, coveredGames: 1, players: [player(0, 1, 21)] },
      error: null,
    });
  await show();
  expect((await screen.findByRole("alert")).textContent).toContain("Unable to load league leaders");
  expect(screen.queryByText(/No recorded appearances/)).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Retry" }));
  expect(await screen.findByRole("rowheader", { name: "Player 1" })).toBeTruthy();
  expect(screen.queryByText(/Partial coverage/)).toBeNull();
});

it("does not request statistics for an unavailable save", async () => {
  useGame.mockReturnValue({ data: null });
  await show();
  expect(await screen.findByText("This save is unavailable.")).toBeTruthy();
  expect(rpc).not.toHaveBeenCalled();
});

it.each([
  "day",
  "range",
] as const)("refreshes the visible leaders after advancing by %s", async (kind) => {
  useBatchSimulationStore.setState({ isActive: false, mode: null, stopRequested: false });
  let advanced = false;
  rpc.mockImplementation(async (name: string) => {
    if (name === "advance_simulation_day") {
      advanced = true;
      return { data: [{ new_date: "2026-10-16", season_complete: true }], error: null };
    }
    const players = [player(0, 1, 22), player(1, 1, 10)];
    if (advanced) players[1] = player(1, 2, 52);
    const games = advanced ? 2 : 1;
    return { data: { completedGames: games, coveredGames: games, players }, error: null };
  });

  const wrapper = await show();
  const { result } = renderHook(() => ({ day: useAdvanceDay(), range: useAdvanceRange() }), {
    wrapper,
  });
  expect(await screen.findByRole("table")).toBeTruthy();
  expect(playerOrder()).toEqual(["Player 1", "Player 2"]);
  const input = { gameId, simulationDate: new Date("2026-10-15T00:00:00Z") };
  await act(async () => {
    if (kind === "day") {
      await result.current.day.mutateAsync(input);
    } else {
      const mode = BATCH_SIMULATION_MODE.SEASON;
      useBatchSimulationStore.getState().startBatch(mode, null);
      await result.current.range.mutateAsync({ ...input, seasonYear, mode });
    }
  });

  expect(await screen.findByText("2 of 2 completed games with player stats")).toBeTruthy();
  expect(playerOrder()).toEqual(["Player 2", "Player 1"]);
});

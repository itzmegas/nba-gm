import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { createClient } from "@/infrastructure/supabase/client";

/** A positive result is an explicit incomplete-ledger marker, not an estimate from empty rows. */
export function useTodayLedgerStatus(gameId: string) {
  return useQuery({
    queryKey: ["nba-today-ledger", gameId],
    staleTime: Infinity,
    queryFn: async () => {
      const { data, error } = await createClient().rpc("is_nba_today_game", { p_game_id: gameId });
      if (error) throw new Error(error.message);
      return z.boolean().parse(data);
    },
  });
}

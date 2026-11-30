import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { createClient } from "@/infrastructure/supabase/client";

const startKey = ["nba-today-start"] as const;
const todayStart = z.object({ cutoff: z.iso.datetime({ offset: true }), available: z.boolean() });

export class TodayCutoffUnavailableError extends Error {}

export function useTodayGameStart(enabled: boolean) {
  const queryClient = useQueryClient();
  const availability = useQuery({
    queryKey: startKey,
    enabled,
    retry: false,
    queryFn: async () => {
      const { data, error } = await createClient().rpc("get_nba_today_start");
      if (error) throw new Error(error.message);
      return todayStart.parse(data);
    },
  });
  const create = useMutation({
    mutationFn: async (input: { name: string; selectedTeamId: string; cutoff: string }) => {
      const { data, error } = await createClient().rpc("start_nba_today_game", {
        p_name: input.name,
        p_selected_team_id: input.selectedTeamId,
        p_cutoff: input.cutoff,
      });
      if (error?.code === "PT409") throw new TodayCutoffUnavailableError();
      if (error) throw new Error(error.message);
      return z.uuid().parse(data);
    },
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ["games"] }),
  });
  return { availability, create };
}

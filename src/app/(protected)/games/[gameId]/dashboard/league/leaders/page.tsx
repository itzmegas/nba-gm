"use client";

import { use, useState } from "react";
import { display } from "@/app/ui-preview/fonts";
import { useGame } from "@/application/hooks/games/useGame";
import { useSeasonStatistics } from "@/application/hooks/schedule/useSeasonStatistics";
import { useLocale, useT } from "@/application/providers/I18nProvider";
import { playerStatisticsValues } from "@/application/statistics/playerStatisticsValues";
import {
  AppTable,
  AppTableCell,
  AppTableHead,
  AppTableHeader,
  AppTableRow,
} from "@/components/ui/app-table";
import { Button } from "@/components/ui/button";
import { SortableTableHeader } from "@/components/ui/sortable-table-header";
import { formatSeasonLabel } from "@/domain/entities/Season";

const metrics = ["points", "rebounds", "assists"] as const;
type Metric = (typeof metrics)[number];

export default function LeagueLeadersPage({ params }: { params: Promise<{ gameId: string }> }) {
  const { gameId } = use(params);
  const t = useT();
  const game = useGame(gameId);

  return (
    <section className="min-w-0 space-y-4" aria-labelledby="league-leaders-title">
      <header className="space-y-1">
        <h2
          id="league-leaders-title"
          className={`${display.className} text-[34px] leading-none font-semibold uppercase`}
        >
          {t("league", "leaders")}
        </h2>
        {game.data && (
          <p className="text-sm text-muted-foreground">
            {formatSeasonLabel(game.data.seasonYear)} · {t("seasonStats", "regularSeason")} ·{" "}
            {t("seasonStats", "perGame")}
          </p>
        )}
      </header>
      {game.isPending ? (
        <output>{t("common", "loading")}</output>
      ) : game.isError ? (
        <div role="alert" className="space-y-3">
          <p>{t("league", "leadersLoadFailed")}</p>
          <Button variant="outline" onClick={() => game.refetch()}>
            {t("league", "retry")}
          </Button>
        </div>
      ) : game.data ? (
        <LeadersTable gameId={gameId} seasonYear={game.data.seasonYear} />
      ) : (
        <p>{t("league", "leadersGameUnavailable")}</p>
      )}
    </section>
  );
}

function LeadersTable({ gameId, seasonYear }: { gameId: string; seasonYear: number }) {
  const t = useT();
  const locale = useLocale();
  const [metric, setMetric] = useState<Metric>("points");
  const query = useSeasonStatistics(gameId, seasonYear);

  if (query.isPending) return <output>{t("common", "loading")}</output>;
  if (query.isError) {
    return (
      <div role="alert" className="space-y-3">
        <p>{t("league", "leadersLoadFailed")}</p>
        <Button variant="outline" onClick={() => query.refetch()}>
          {t("league", "retry")}
        </Button>
      </div>
    );
  }

  const { players, coveredGames, completedGames } = query.data;
  const integer = new Intl.NumberFormat(locale);
  const average = new Intl.NumberFormat(locale, {
    minimumFractionDigits: 1,
    maximumFractionDigits: 1,
  });
  const coverage = t("league", "leadersCoverage")
    .replace("{covered}", integer.format(coveredGames))
    .replace("{completed}", integer.format(completedGames));
  const rows = players
    .map((player) => ({ ...player, averages: playerStatisticsValues(player, true) }))
    .sort(
      (a, b) =>
        b.averages[metric] - a.averages[metric] ||
        b.gamesPlayed - a.gamesPlayed ||
        a.playerId.localeCompare(b.playerId)
    );

  return (
    <>
      <div className="space-y-1 text-sm text-muted-foreground">
        <p>{coverage}</p>
        {coveredGames < completedGames && <p>{t("league", "leadersPartialCoverage")}</p>}
        {rows.length > 0 && <p>{t("seasonStats", "participation")}</p>}
      </div>
      {rows.length === 0 ? (
        <p>{t("seasonStats", "empty")}</p>
      ) : (
        <AppTable className="tabular-nums">
          <caption className="sr-only">
            {t("league", "leaders")} · {t("seasonStats", "regularSeason")} ·{" "}
            {t("seasonStats", "perGame")}
          </caption>
          <AppTableHeader>
            <AppTableRow>
              <AppTableHead>{t("standings", "rank")}</AppTableHead>
              <AppTableHead>{t("boxScore", "player")}</AppTableHead>
              <AppTableHead className="text-center">{t("seasonStats", "gamesPlayed")}</AppTableHead>
              {metrics.map((key) => (
                <SortableTableHeader
                  key={key}
                  ascending={key === metric ? false : undefined}
                  onSort={() => setMetric(key)}
                >
                  {t("seasonStats", key)}
                </SortableTableHeader>
              ))}
            </AppTableRow>
          </AppTableHeader>
          <tbody>
            {rows.map(({ playerId, playerName, gamesPlayed, averages }, index) => (
              <AppTableRow key={playerId}>
                <AppTableCell>{integer.format(index + 1)}</AppTableCell>
                <AppTableHead scope="row" className="font-semibold text-foreground">
                  {playerName}
                </AppTableHead>
                <AppTableCell className="text-center">{integer.format(gamesPlayed)}</AppTableCell>
                {metrics.map((key) => (
                  <AppTableCell key={key} className="text-center">
                    {average.format(averages[key])}
                  </AppTableCell>
                ))}
              </AppTableRow>
            ))}
          </tbody>
        </AppTable>
      )}
    </>
  );
}

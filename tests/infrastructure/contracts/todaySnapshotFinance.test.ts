import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { prepareTodaySnapshotFinance } from "@/infrastructure/contracts/todaySnapshotFinance";

const data = new URL("../../../data/real-scenarios/2026-27/", import.meta.url);
const read = (path: string): unknown => JSON.parse(readFileSync(new URL(path, data), "utf8"));
const roster = () => read("2026-11-01/roster-candidate.json");
const capture = () => read("2026-11-17/contracts-players.json");
const facts = () => read("2026-11-01/finance-facts.json");
const prepare = () => prepareTodaySnapshotFinance(roster(), capture(), facts());

describe("November 1 working financial baseline", () => {
  it("leaves distinct-key same-team payroll ambiguity unknown in either order", () => {
    const rawCapture = capture() as { payload: string };
    const row = [...rawCapture.payload.matchAll(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi)]
      .map(([value]) => value)
      .find((value) => value.includes('data-append-csv="tatumja01"'));
    if (!row) throw new Error("Pinned Tatum payroll row missing");
    const other = row
      .replaceAll("tatumja01", "tatumja02")
      .replaceAll("58456566", "49456566")
      .replace("58,456,566", "49,456,566");
    for (const rows of [row + other, other + row]) {
      const output = prepareTodaySnapshotFinance(
        roster(),
        { ...rawCapture, payload: rawCapture.payload.replace(row, () => rows) },
        facts()
      );
      expect(
        output.activeContracts.find((player) => player.nbaPersonId === "1628369")
      ).toMatchObject({
        sourcePlayerId: null,
        publishedFigure: { status: "unknown", amountUsd: null },
      });
    }
  });

  it("rejects direct finance attribution through swapped NBA team IDs", () => {
    const rawRoster = roster() as { teamEvidence: Record<string, { nbaTeamId: number }> };
    const { BOS, LAL } = rawRoster.teamEvidence;
    [BOS.nbaTeamId, LAL.nbaTeamId] = [LAL.nbaTeamId, BOS.nbaTeamId];
    expect(() => prepareTodaySnapshotFinance(rawRoster, capture(), facts())).toThrow(
      "Finance NBA team ID mismatch: BOS"
    );
  });

  it("covers all accepted players and teams without claiming spending room", () => {
    const finance = prepare();
    expect(finance).toMatchObject({
      version: "nba-today-2026-11-01",
      cutoffAt: "2026-11-01T04:00:00Z",
      status: "working-baseline",
    });
    expect(finance.teams).toHaveLength(30);
    expect(finance.teams.every((team) => team.availableRoomUsd === null)).toBe(true);
    expect(finance.activeContracts).toHaveLength(523);
    expect(finance.activeContracts.filter((row) => row.rosterClass === "standard")).toHaveLength(
      433
    );
    expect(
      finance.activeContracts.filter((row) => row.publishedFigure.amountUsd !== null)
    ).toHaveLength(422);
    expect(
      finance.activeContracts.find((row) => row.nbaPersonId === "1643515")?.sourcePlayerId
    ).toBe("anderch02");
    expect(finance.activeContracts.find((row) => row.nbaPersonId === "1642363")).toMatchObject({
      team: "SAC",
      sourcePlayerId: null,
      publishedFigure: { amountUsd: null },
    });
  });

  it("keeps source figures separate from actual salary, cap charge and protection", () => {
    const finance = prepare();
    const conley = finance.activeContracts.find((row) => row.nbaPersonId === "201144");
    expect(conley).toMatchObject({
      baseSalary: { amountUsd: 3_876_529, status: "supported" },
      capCharge: { amountUsd: 2_449_421, status: "supported" },
      guarantee: { amountUsd: null, status: "unknown" },
    });
    const white = finance.activeContracts.find((row) => row.name === "Coby White");
    expect(white).toMatchObject({
      publishedFigure: { amountUsd: 22_839_506, status: "provisional" },
      baseSalary: { amountUsd: null, status: "unknown" },
      capCharge: { amountUsd: 26_800_000, status: "provisional" },
      otherPublishedFigures: [{ amountUsd: 26_811_593 }],
    });
  });

  it("distinguishes a two-way policy zero from unknown cash and the separate hardship deal", () => {
    const finance = prepare();
    const twoWays = finance.activeContracts.filter((row) => row.rosterClass === "two-way");
    expect(twoWays).toHaveLength(89);
    expect(twoWays.every((row) => row.baseSalary.amountUsd === null)).toBe(true);
    expect(twoWays.every((row) => row.guarantee.amountUsd === null)).toBe(true);
    expect(twoWays.every((row) => row.capCharge.amountUsd === 0)).toBe(true);
    expect(finance.activeContracts.find((row) => row.nbaPersonId === "1631104")).toMatchObject({
      rosterClass: "hardship",
      baseSalary: { amountUsd: 150_898, status: "supported" },
      capCharge: { amountUsd: 140_771, status: "supported" },
    });
  });

  it("preserves retained obligations without mixing them into active salaries", () => {
    const finance = prepare();
    expect(finance.retainedObligations).toEqual(
      expect.arrayContaining([
        expect.objectContaining({
          team: "MIL",
          subject: "Kevin Porter Jr.",
          charge: expect.objectContaining({ amountUsd: 5_390_700, status: "supported" }),
        }),
        expect.objectContaining({
          team: "MIL",
          subject: "Damian Lillard",
          charge: expect.objectContaining({
            amountUsd: null,
            status: "unknown",
            alternatives: expect.arrayContaining([
              expect.objectContaining({ amountUsd: 22_516_603 }),
              expect.objectContaining({ amountUsd: 21_311_053 }),
            ]),
          }),
        }),
        expect.objectContaining({
          team: "ORL",
          subject: "Jonathan Isaac",
          charge: expect.objectContaining({ amountUsd: 8_000_000, status: "supported" }),
        }),
      ])
    );
    expect(finance.activeContracts.find((row) => row.name === "Jonathan Isaac")).toMatchObject({
      team: "ORL",
      capCharge: { amountUsd: 2_450_000, status: "provisional" },
    });
  });
});

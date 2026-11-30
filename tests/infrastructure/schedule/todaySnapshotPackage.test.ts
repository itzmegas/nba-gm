import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { validateTodaySnapshotPackage } from "@/infrastructure/schedule/todaySnapshotPackage";

const root = new URL("../../../", import.meta.url);
const season = "data/real-scenarios/2026-27";
const cutoff = "2026-11-01T04:00:00Z";
const read = (path: string) => readFileSync(new URL(path, root));
const digest = (bytes: Buffer) => createHash("sha256").update(bytes).digest("hex");

function fixture() {
  const manifest: {
    schemaVersion: number;
    version: string;
    cutoffAt: string;
    nbaTeamIds: number[];
    inputs: Record<
      "roster" | "schedule" | "results" | "financeEvidence" | "contractCapture" | "financeFacts",
      { sha256: string }
    >;
  } = JSON.parse(read(`${season}/2026-11-01/manifest.json`).toString());
  // The real working report stays untracked. Use independent bytes for this test dependency.
  const financeEvidence = Buffer.from("Offline finance evidence fixture, not a ledger.");
  manifest.inputs.financeEvidence.sha256 = digest(financeEvidence);
  return {
    manifest,
    inputs: {
      roster: read(`${season}/2026-11-01/roster-candidate.json`),
      schedule: read(`${season}/2026-11-17/stats-schedule.json`),
      results: read(`${season}/2026-11-01/result-evidence.json`),
      financeEvidence,
      contractCapture: read(`${season}/2026-11-17/contracts-players.json`),
      financeFacts: read(`${season}/2026-11-01/finance-facts.json`),
    },
  };
}

describe("November 1 Today snapshot package", () => {
  it("accepts the pinned JSON files and reports the package as not admitted", () => {
    const { manifest, inputs } = fixture();
    expect(validateTodaySnapshotPackage(manifest, inputs)).toMatchObject({
      version: "nba-today-2026-11-01",
      schemaVersion: 2,
      cutoffAt: cutoff,
      status: "candidate",
      nbaTeamIds: manifest.nbaTeamIds,
    });
  });

  it("preserves validation of a legacy manifest that does not claim normalized finance", () => {
    const { manifest, inputs } = fixture();
    const { contractCapture: _capture, financeFacts: _facts, ...legacyPins } = manifest.inputs;
    const { contractCapture: _bytes, financeFacts: _factsBytes, ...legacyBytes } = inputs;
    const legacy = { ...manifest, schemaVersion: 1, inputs: legacyPins };
    expect(validateTodaySnapshotPackage(legacy, legacyBytes)).toEqual(legacy);
    expect(() =>
      validateTodaySnapshotPackage(legacy, { ...legacyBytes, results: Buffer.from("") })
    ).toThrow("Snapshot input digest mismatch: results");
  });

  it("rejects swapped finance team IDs even when the roster digest matches", () => {
    const { manifest, inputs } = fixture();
    const roster: { teamEvidence: Record<string, { nbaTeamId: number }> } = JSON.parse(
      inputs.roster.toString()
    );
    const { BOS, LAL } = roster.teamEvidence;
    [BOS.nbaTeamId, LAL.nbaTeamId] = [LAL.nbaTeamId, BOS.nbaTeamId];
    inputs.roster = Buffer.from(JSON.stringify(roster));
    manifest.inputs.roster.sha256 = digest(inputs.roster);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Finance NBA team ID mismatch: BOS"
    );
  });

  it.each([
    "roster",
    "schedule",
    "results",
    "financeEvidence",
    "contractCapture",
    "financeFacts",
  ] as const)("rejects altered bytes in %s", (key) => {
    const { manifest, inputs } = fixture();
    inputs[key] = Buffer.concat([inputs[key], Buffer.from("\n")]);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      `Snapshot input digest mismatch: ${key}`
    );
  });

  it("requires the normalized-finance pins for schema version 2", () => {
    const { manifest, inputs } = fixture();
    const { financeFacts: _pin, ...incompletePins } = manifest.inputs;
    expect(() =>
      validateTodaySnapshotPackage({ ...manifest, inputs: incompletePins }, inputs)
    ).toThrow(/financeFacts/);
  });

  it("rejects a finance facts cutoff mismatch even when the digest matches", () => {
    const { manifest, inputs } = fixture();
    const facts: { cutoffAt: string } = JSON.parse(inputs.financeFacts.toString());
    facts.cutoffAt = "2026-11-01T05:00:00Z";
    inputs.financeFacts = Buffer.from(JSON.stringify(facts));
    manifest.inputs.financeFacts.sha256 = digest(inputs.financeFacts);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(/cutoffAt/);
  });

  it("rejects missing finance evidence without substituting normalized data", () => {
    const { manifest, inputs } = fixture();
    const { financeEvidence: _omitted, ...incomplete } = inputs;
    expect(() => validateTodaySnapshotPackage(manifest, incomplete)).toThrow(
      "Missing snapshot input: financeEvidence"
    );
  });

  it("rejects a different manifest cutoff even if the input bytes have not changed", () => {
    const { manifest, inputs } = fixture();
    manifest.cutoffAt = "2026-11-01T05:00:00Z";
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(/cutoffAt/);
  });

  it.each([
    "roster",
    "results",
  ] as const)("rejects a different %s cutoff even with a matching digest", (key) => {
    const { manifest, inputs } = fixture();
    const data: { cutoffAt: string } = JSON.parse(inputs[key].toString());
    data.cutoffAt = "2026-11-01T05:00:00Z";
    inputs[key] = Buffer.from(JSON.stringify(data));
    manifest.inputs[key].sha256 = digest(inputs[key]);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      `Snapshot cutoff mismatch: ${key}`
    );
  });

  it("rejects a roster team missing from the expected 30 even with a matching digest", () => {
    const { manifest, inputs } = fixture();
    const roster: { teamEvidence: Record<string, unknown> } = JSON.parse(inputs.roster.toString());
    delete roster.teamEvidence.ATL;
    inputs.roster = Buffer.from(JSON.stringify(roster));
    manifest.inputs.roster.sha256 = digest(inputs.roster);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Snapshot team set mismatch: roster"
    );
  });

  it("rejects a team with no roster players even if its team evidence is present", () => {
    const { manifest, inputs } = fixture();
    const roster: { playersByNbaPersonId: Record<string, { team: string }> } = JSON.parse(
      inputs.roster.toString()
    );
    for (const [id, player] of Object.entries(roster.playersByNbaPersonId)) {
      if (player.team === "ATL") delete roster.playersByNbaPersonId[id];
    }
    inputs.roster = Buffer.from(JSON.stringify(roster));
    manifest.inputs.roster.sha256 = digest(inputs.roster);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Snapshot team set mismatch: roster players"
    );
  });

  it("rejects a standings team missing from the results even with a matching digest", () => {
    const { manifest, inputs } = fixture();
    const results: { latestBoxScoreRecords: { nbaTeamId: number }[] } = JSON.parse(
      inputs.results.toString()
    );
    results.latestBoxScoreRecords[0].nbaTeamId = results.latestBoxScoreRecords[1].nbaTeamId;
    inputs.results = Buffer.from(JSON.stringify(results));
    manifest.inputs.results.sha256 = digest(inputs.results);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Snapshot team set mismatch: results"
    );
  });

  it("rejects a team missing from the resolved schedule even with a matching digest", () => {
    const { manifest, inputs } = fixture();
    inputs.schedule = Buffer.from(inputs.schedule.toString().replaceAll("1610612737", "1"));
    manifest.inputs.schedule.sha256 = digest(inputs.schedule);
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Snapshot team set mismatch: schedule"
    );
  });

  it("rejects substituting a different team in the 30-team manifest", () => {
    const { manifest, inputs } = fixture();
    manifest.nbaTeamIds[0] = 1;
    expect(() => validateTodaySnapshotPackage(manifest, inputs)).toThrow(
      "Snapshot team set mismatch: roster"
    );
  });
});

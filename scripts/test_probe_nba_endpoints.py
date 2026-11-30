import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import probe_nba_endpoints as probe


class ProbeTests(unittest.TestCase):
    def test_schedule_summary_checks_season_and_exposes_sample(self):
        payload = {
            "leagueSchedule": {
                "seasonYear": "2026-27",
                "gameDates": [{"games": [
                    {"gameId": "0022600001", "gameStatus": 3},
                    {"gameId": "0022600002", "gameStatus": 1},
                ]}],
            }
        }
        summary = probe.summarize(payload, "schedule", "2026-27", None)
        self.assertEqual(summary["games"], 2)
        self.assertEqual(summary["finalGames"], 1)
        self.assertEqual(summary["sampleGameId"], "0022600001")
        with self.assertRaises(ValueError):
            probe.summarize(payload, "schedule", "2025-26", None)

    def test_boxscore_requires_requested_identity_and_scores(self):
        payload = {"game": {
            "gameId": "0022600001", "gameStatus": 3,
            "gameTimeUTC": "2026-10-20T23:00:00Z",
            "homeTeam": {"teamId": 1, "score": 100},
            "awayTeam": {"teamId": 2, "score": 90},
        }}
        summary = probe.summarize(payload, "boxscore", "2026-27", "0022600001")
        self.assertEqual(summary["homeScore"], 100)
        self.assertFalse(summary["hasExplicitCompletionTime"])
        with self.assertRaises(ValueError):
            probe.summarize(payload, "boxscore", "2026-27", "0022600002")
        del payload["game"]["homeTeam"]["score"]
        with self.assertRaises(ValueError):
            probe.summarize(payload, "boxscore", "2026-27", "0022600001")

    def test_invalid_payload_and_bounded_http_request(self):
        with self.assertRaises(ValueError):
            probe.summarize({}, "schedule", "2026-27", None)
        response = unittest.mock.MagicMock()
        response.read.return_value = b'{"leagueSchedule": {}}'
        with patch.object(probe, "urlopen") as opened:
            opened.return_value.__enter__.return_value = response
            self.assertEqual(probe.fetch_json("https://cdn.nba.com/test", 2),
                             {"leagueSchedule": {}})
            self.assertEqual(opened.call_args.kwargs["timeout"], 2)
            response.read.assert_called_once_with(probe.MAX_BYTES + 1)
        response.read.return_value = b"<html>Not JSON</html>"
        with patch.object(probe, "urlopen") as opened:
            opened.return_value.__enter__.return_value = response
            with self.assertRaises(ValueError):
                probe.fetch_json("https://cdn.nba.com/test", 2)

    def test_network_failure_is_reported_once_per_endpoint(self):
        output = io.StringIO()
        with patch.object(probe, "fetch_json", side_effect=TimeoutError("timed out")) as fetch:
            with contextlib.redirect_stdout(output):
                code = probe.main(["--game-id", "0022000181", "--timeout", "1"])
        rows = [json.loads(line) for line in output.getvalue().splitlines()]
        self.assertEqual(code, 1)
        self.assertEqual(fetch.call_count, 3)
        self.assertEqual([row["status"] for row in rows], ["failed"] * 3)
        self.assertTrue(all("observedAt" in row for row in rows))

    def test_success_uses_retrieved_game_id_without_writing_files(self):
        schedule = {"leagueSchedule": {
            "seasonYear": "2026-27",
            "gameDates": [{"games": [{"gameId": "0022600001", "gameStatus": 3}]}],
        }}
        boxscore = {"game": {
            "gameId": "0022600001", "gameStatus": 3, "gameTimeUTC": "2026-10-20T23:00:00Z",
            "homeTeam": {"teamId": 1, "score": 100},
            "awayTeam": {"teamId": 2, "score": 90},
        }}
        output = io.StringIO()
        with patch.object(probe, "fetch_json", side_effect=[schedule, schedule, boxscore]) as fetch:
            with contextlib.redirect_stdout(output):
                code = probe.main([])
        self.assertEqual(code, 0)
        self.assertTrue(fetch.call_args_list[-1].args[0].endswith("boxscore_0022600001.json"))
        self.assertEqual([json.loads(line)["status"] for line in output.getvalue().splitlines()],
                         ["ok"] * 3)

    def test_sdk_mode_uses_existing_client_without_raw_http(self):
        schedule = {"leagueSchedule": {
            "seasonYear": "2026-27",
            "gameDates": [{"games": [{"gameId": "0022600001", "gameStatus": 3}]}],
        }}
        boxscore = {"game": {
            "gameId": "0022600001", "gameStatus": 3, "gameTimeUTC": "2026-10-20T23:00:00Z",
            "homeTeam": {"teamId": 1, "score": 100},
            "awayTeam": {"teamId": 2, "score": 90},
        }}
        output = io.StringIO()
        with patch.object(probe, "fetch_sdk", create=True, side_effect=[schedule, boxscore]) as sdk:
            with patch.object(probe, "fetch_json") as raw:
                with contextlib.redirect_stdout(output):
                    code = probe.main(["--sdk"])
        self.assertEqual(code, 0)
        raw.assert_not_called()
        self.assertEqual(sdk.call_count, 2)
        self.assertEqual(sdk.call_args.args, ("boxscore", "2026-27", "0022600001", 10))
        self.assertEqual(len(output.getvalue().splitlines()), 2)

    def test_optional_capture_preserves_payload_and_refuses_overwrite(self):
        schedule = {"leagueSchedule": {
            "seasonYear": "2026-27",
            "gameDates": [{"games": [{"gameId": "0022600001", "gameStatus": 3}]}],
        }}
        boxscore = {"game": {
            "gameId": "0022600001", "gameStatus": 3, "gameTimeUTC": "2026-10-20T23:00:00Z",
            "homeTeam": {"teamId": 1, "score": 100},
            "awayTeam": {"teamId": 2, "score": 90},
        }}
        with tempfile.TemporaryDirectory(prefix="nba-capture-") as directory:
            output = io.StringIO()
            with patch.object(probe, "fetch_sdk", side_effect=[schedule, boxscore]):
                with contextlib.redirect_stdout(output):
                    code = probe.main(["--sdk", "--output-dir", directory])
            self.assertEqual(code, 0)
            rows = [json.loads(line) for line in output.getvalue().splitlines()]
            captures = [json.loads(Path(row["capturePath"]).read_text()) for row in rows]
            self.assertEqual([capture["payload"] for capture in captures], [schedule, boxscore])
            for row, capture in zip(rows, captures):
                self.assertEqual(capture["observedAt"], row["observedAt"])
                self.assertEqual(capture["sourceUrl"], row["url"])
                self.assertEqual(capture["transport"], "nba_api")
                self.assertEqual(capture["schemaVersion"], 1)
                self.assertTrue(capture["sdkVersion"])
            original = {path.name: path.read_bytes() for path in Path(directory).iterdir()}
            with patch.object(probe, "fetch_sdk", side_effect=[schedule, boxscore]):
                with contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(probe.main(["--sdk", "--output-dir", directory]), 1)
            self.assertEqual(original, {path.name: path.read_bytes()
                                        for path in Path(directory).iterdir()})


if __name__ == "__main__":
    unittest.main()

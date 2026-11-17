"""NBA endpoint diagnostics with optional local payload capture; no database access."""

import argparse
import json
import math
import re
from datetime import datetime, timezone
from importlib.metadata import version
from pathlib import Path
from urllib.error import URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

MAX_BYTES = 16 * 1024 * 1024


def fetch_json(url: str, timeout: float) -> dict:
    request = Request(url, headers={"Accept": "application/json"})
    with urlopen(request, timeout=timeout) as response:
        body = response.read(MAX_BYTES + 1)
    if len(body) > MAX_BYTES:
        raise ValueError("Response exceeds 16 MiB")
    payload = json.loads(body)
    if not isinstance(payload, dict):
        raise ValueError("Expected a JSON object")
    return payload


def fetch_sdk(kind: str, season: str, game_id: str | None, timeout: float) -> dict:
    try:
        from nba_api.live.nba.endpoints.boxscore import BoxScore
        from nba_api.stats.endpoints.scheduleleaguev2 import ScheduleLeagueV2
    except ImportError as error:
        raise ValueError("nba_api is unavailable; use .venv/bin/python for --sdk") from error
    if kind == "schedule":
        return ScheduleLeagueV2(season=season, timeout=timeout).get_dict()
    return BoxScore(game_id=game_id, timeout=timeout).get_dict()


def summarize(payload: dict, kind: str, season: str, game_id: str | None) -> dict:
    try:
        if kind == "schedule":
            schedule = payload["leagueSchedule"]
            if schedule["seasonYear"] != season:
                raise ValueError(f"Requested {season}, received {schedule['seasonYear']}")
            games = [game for day in schedule["gameDates"] for game in day["games"]]
            if not games:
                raise ValueError("Schedule contains no games")
            finals = [game for game in games if game["gameStatus"] == 3]
            sample = (finals or games)[0]
            if not re.fullmatch(r"\d{10}", sample["gameId"]):
                raise ValueError("Invalid sample game ID")
            return {
                "season": schedule["seasonYear"], "games": len(games),
                "finalGames": len(finals), "sampleGameId": sample["gameId"],
            }
        game = payload["game"]
        if game["gameId"] != game_id:
            raise ValueError("Boxscore game ID does not match request")
        return {
            "gameId": game["gameId"], "gameStatus": game["gameStatus"],
            "scheduledAt": game["gameTimeUTC"],
            "homeTeamId": game["homeTeam"]["teamId"],
            "awayTeamId": game["awayTeam"]["teamId"],
            "homeScore": game["homeTeam"]["score"],
            "awayScore": game["awayTeam"]["score"],
            # Final status observed now does not establish status at an earlier cutoff.
            "hasExplicitCompletionTime": "completedAt" in game,
        }
    except (KeyError, TypeError) as error:
        raise ValueError(f"Unexpected {kind} response structure: {error}") from error


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Probe NBA stats/CDN endpoints without credentials or database access. "
        "Print one JSON diagnostic per request; exit 1 if any request fails or is skipped. "
        "This checks access and basic shape, not snapshot completeness or financial accuracy."
    )
    parser.add_argument("--season", default="2026-27", help="Season YYYY-YY (default: 2026-27)")
    parser.add_argument("--game-id", help="Ten-digit game ID; otherwise use a retrieved schedule sample")
    parser.add_argument("--timeout", type=float, default=10, help="Socket timeout in seconds per request (default: 10)")
    parser.add_argument("--sdk", action="store_true",
                        help="Use installed nba_api for stats schedule and boxscore; omit raw CDN schedule")
    parser.add_argument("--output-dir", type=Path,
                        help="Save successful payloads with provenance here; existing capture files are never overwritten")
    args = parser.parse_args(argv)
    if not re.fullmatch(r"\d{4}-\d{2}", args.season):
        parser.error("--season must use YYYY-YY")
    if args.game_id and not re.fullmatch(r"\d{10}", args.game_id):
        parser.error("--game-id must contain exactly ten digits")
    if not math.isfinite(args.timeout) or not 0 < args.timeout <= 60:
        parser.error("--timeout must be finite and greater than 0, at most 60")

    query = urlencode({"LeagueID": "00", "Season": args.season})
    endpoints = [
        ("stats-schedule", "schedule", f"https://stats.nba.com/stats/scheduleleaguev2?{query}"),
        ("cdn-schedule", "schedule", "https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json"),
        ("cdn-boxscore", "boxscore", None),
    ]
    game_id = args.game_id
    failed = False
    for name, kind, url in endpoints:
        if args.sdk and name == "cdn-schedule":
            continue
        if kind == "boxscore" and game_id:
            url = f"https://cdn.nba.com/static/json/liveData/boxscore/boxscore_{game_id}.json"
        result = {"endpoint": name, "url": url}
        if url is None:
            result.update(status="skipped", error="No schedule sample; supply --game-id")
            failed = True
        else:
            try:
                payload = (fetch_sdk(kind, args.season, game_id, args.timeout)
                           if args.sdk else fetch_json(url, args.timeout))
                summary = summarize(payload, kind, args.season, game_id)
                result["observedAt"] = datetime.now(timezone.utc).isoformat()
                if args.output_dir:
                    args.output_dir.mkdir(parents=True, exist_ok=True)
                    capture_path = args.output_dir / (
                        f"{name}-{game_id}.json" if kind == "boxscore" else f"{name}.json"
                    )
                    capture = {
                        "schemaVersion": 1,
                        "sourceUrl": url,
                        "observedAt": result["observedAt"],
                        "transport": "nba_api" if args.sdk else "urllib",
                        "sdkVersion": version("nba_api") if args.sdk else None,
                        "payload": payload,
                    }
                    serialized = json.dumps(capture, ensure_ascii=False, indent=2) + "\n"
                    with capture_path.open("x", encoding="utf-8") as output:
                        output.write(serialized)
                    result["capturePath"] = str(capture_path)
                result.update(status="ok", summary=summary)
                if not game_id:
                    game_id = summary.get("sampleGameId")
            except (OSError, URLError, ValueError) as error:
                result.update(status="failed", error=f"{type(error).__name__}: {error}")
                failed = True
        result.setdefault("observedAt", datetime.now(timezone.utc).isoformat())
        print(json.dumps(result), flush=True)
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())

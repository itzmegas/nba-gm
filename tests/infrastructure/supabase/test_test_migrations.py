"""Offline contract of the manual TEST migration runner; no network or credentials."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
RUNNER = ROOT / "scripts/supabase-test-migrations.py"
FIRST = "20260206190001_first.sql"
SECOND = "20261203100000_second.sql"
URL = (
    "postgresql://postgres.wmtezjoitjmjynyvkyke:fixture%40password"
    "@aws-0-eu-central-1.pooler.supabase.com:5432/postgres"
)

FAKE_CLI = f"""#!{sys.executable}
import os, sys
from pathlib import Path

args = sys.argv[1:]
if args == ["--version"]:
    assert "PGPASSWORD" not in os.environ
    print("2.90.0")
    sys.exit(0)
work = Path.cwd()
files = sorted(p.name for p in (work / "supabase/migrations").iterdir())
assert files == { [FIRST, SECOND]!r}
assert (work / "supabase/migrations" / files[-1]).read_text() == "SELECT 2;"
assert not (work / "supabase/.temp").exists() and not (work / ".env").exists()
assert "TEST_DATABASE_URL" not in os.environ and "SUPABASE_YES" not in os.environ
assert os.environ["PGPASSWORD"] == "fixture@password"
assert os.environ["PGSSLMODE"] == "verify-full" and Path(os.environ["PGSSLROOTCERT"]).is_file()
dsn = args[args.index("--db-url") + 1]
assert ":fixture" not in dsn and "sslmode=verify-full" in dsn and "sslrootcert=" in dsn
assert not any(flag in args for flag in ("--yes", "--linked", "--include-all", "--include-roles", "--include-seed"))
disk = Path(__file__).parent
scenario = (disk / "scenario").read_text()
writes = disk / "writes"
with (disk / "calls").open("a") as log:
    log.write(("dry" if "--dry-run" in args else " ".join(args[:2])) + "\\n")
if args[:2] == ["migration", "list"]:
    print("   Local          | Remote         | Time (UTC)")
    print("  ----------------|----------------|---------------------")
    for i, name in enumerate(files):
        version = name[:14]
        remote = version if i == 0 or scenario == "noop" or (writes.exists() and scenario != "postflight") else ""
        print(f"   {{version}} | {{remote:14}} | 2026-01-01 00:00:00")
    if scenario == "history":
        print("                  | 20990101000000 | 2099-01-01 00:00:00")
elif "--dry-run" in args:
    print("DRY RUN: migrations will *not* be pushed to the database.", file=sys.stderr)
    if writes.exists() or scenario == "noop":
        print("Remote database is up to date.")
    else:
        print("Would push these migrations:", " • " + files[-1], sep="\\n", file=sys.stderr)
else:
    assert args[:2] == ["db", "push"] and sys.stdin.isatty() and "--yes=false" in args
    name = files[0] if scenario == "prompt" else files[-1]
    sys.stderr.write("Do you want to push these migrations to the remote database?\\n"
                     f" • {{name}}\\n\\n [Y/n] ")
    sys.stderr.flush()
    if sys.stdin.readline().strip() == "y":
        writes.write_text(name)
"""


class TestMigrations(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        self.cli = self.repo / "supabase-cli"
        self.cli.write_text(FAKE_CLI)
        self.cli.chmod(0o700)
        migrations = self.repo / "supabase/migrations"
        migrations.mkdir(parents=True)
        (migrations / FIRST).write_text("SELECT 1;")
        (migrations / SECOND).write_text("SELECT 2;")
        self.git("init", "--quiet")
        self.git("add", "supabase")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "core.hooksPath=/dev/null", "commit", "--quiet", "-m", "fixture")
        self.commit = self.git("rev-parse", "HEAD").strip()
        (migrations / SECOND).write_text("uncommitted and must not be used")
        (self.repo / ".env").write_text("SUPABASE_YES=true\n")
        (self.repo / "scenario").write_text("pending")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.repo, text=True)

    def invoke(self, *args, url=URL, github=None):
        # The runner takes the independently provisioned CA. The stub never opens a socket.
        ca = Path("/etc/ssl/certs/ISRG_Root_X1.pem").read_text()
        env = {key: value for key, value in os.environ.items() if not key.startswith("GITHUB_")}
        env.update(TEST_DATABASE_URL=url, SUPABASE_TEST_CA_PEM=ca, SUPABASE_YES="true")
        env.update(github or {})
        self.result = subprocess.run(
            [sys.executable, str(RUNNER), "--cli", str(self.cli), *args],
            cwd=self.repo, env=env, text=True, capture_output=True, timeout=12,
        )
        self.assertNotIn("fixture", self.result.stdout + self.result.stderr)
        self.calls = (self.repo / "calls").read_text().splitlines() if (self.repo / "calls").exists() else []
        self.writes = (self.repo / "writes").read_text() if (self.repo / "writes").exists() else ""
        return self.result

    def apply(self, scenario="pending", commit=None, pending=SECOND):
        (self.repo / "scenario").write_text(scenario)
        return self.invoke("--apply", "--reviewed-sha", commit or self.commit, "--reviewed-migrations", pending)

    def test_default_dry_run_and_noop(self):
        for scenario, expected in (("pending", SECOND), ("noop", "(none)")):
            with self.subTest(scenario=scenario):
                (self.repo / "scenario").write_text(scenario)
                result = self.invoke()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"Reviewed SHA: {self.commit}", result.stdout)
                self.assertIn(f"Pending migrations: {expected}", result.stdout)
                self.assertEqual(self.calls[-2:], ["migration list", "dry"])
                self.assertFalse(self.writes)

    def test_wrong_project_or_connection_options_refused_before_cli(self):
        for url in (URL.replace("wmtezjoitjmjynyvkyke", "not_test"), URL + "?sslmode=disable"):
            with self.subTest(url=url):
                self.assertEqual(self.invoke(url=url).returncode, 1)
                self.assertIn("Invalid TEST database URL", self.result.stderr)
                self.assertFalse(self.calls or self.writes)

    def test_wrong_sha_refused_before_cli(self):
        self.assertEqual(self.apply(commit="0" * 40).returncode, 1)
        self.assertIn("Reviewed SHA must match", self.result.stderr)
        self.assertFalse(self.calls or self.writes)

    def test_actions_apply_retry_requires_a_new_dispatch(self):
        result = self.invoke(
            "--apply", f"--reviewed-sha={self.commit}", f"--reviewed-migrations={SECOND}",
            github={"GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_SHA": self.commit,
                    "GITHUB_REF": "refs/heads/main", "GITHUB_RUN_ATTEMPT": "2"},
        )
        self.assertEqual((result.returncode, self.calls, self.writes), (1, [], ""))
        self.assertIn("Apply requires a new workflow dispatch", result.stderr)

    def test_history_drift_refused_without_push(self):
        self.assertEqual(self.apply(scenario="history").returncode, 1)
        self.assertIn("Migration history drift", self.result.stderr)
        self.assertEqual(self.calls, ["migration list"])
        self.assertFalse(self.writes)

    def test_wrong_list_refused_before_push(self):
        self.assertEqual(self.apply(pending=FIRST).returncode, 1)
        self.assertIn("Reviewed migration list does not match", self.result.stderr)
        self.assertEqual(self.calls, ["migration list", "dry"])
        self.assertFalse(self.writes)

    def test_changed_live_prompt_never_confirmed(self):
        self.assertEqual(self.apply(scenario="prompt").returncode, 1)
        self.assertIn("Live migration prompt did not match", self.result.stderr)
        self.assertEqual(self.calls, ["migration list", "dry", "db push"])
        self.assertFalse(self.writes)

    def test_apply_and_postflight(self):
        self.assertEqual(self.apply().returncode, 0, self.result.stderr)
        self.assertIn("Postflight verified", self.result.stdout)
        self.assertEqual(self.calls, ["migration list", "dry", "db push", "migration list", "dry"])
        self.assertEqual(self.writes, SECOND)

    def test_postflight_mismatch_not_reported_as_success(self):
        self.assertEqual(self.apply(scenario="postflight").returncode, 1)
        self.assertIn("Postflight verification failed", self.result.stderr)
        self.assertEqual(self.calls, ["migration list", "dry", "db push", "migration list", "dry"])
        self.assertEqual(self.writes, SECOND)


if __name__ == "__main__":
    unittest.main()

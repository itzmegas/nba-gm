"""Plan or explicitly apply reviewed migrations to the NBA GM Supabase TEST project."""

import argparse
import errno
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote, urlencode


PROJECT = "wmtezjoitjmjynyvkyke"
CLI_VERSION = "2.90.0"
MIGRATION = re.compile(r"[0-9]{14}_[a-z0-9_]+\.sql")
TEST_URL = re.compile(
    rf"postgres(?:ql)?://postgres\.{PROJECT}:((?:[a-zA-Z0-9._~-]|%[0-9a-fA-F]{{2}})+)"
    r"@(aws-[01]-eu-central-1\.pooler\.supabase\.com):5432/postgres"
)
PROMPT = "Do you want to push these migrations to the remote database?\n"
CHOICES = "\n [Y/n] "


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def stage(commit, workdir):
    supabase = workdir / "supabase"
    migrations = supabase / "migrations"
    migrations.mkdir(parents=True)
    # Do not load repository/local CLI settings, seeds, vault, roles, or .env files.
    (supabase / "config.toml").write_text(
        'project_id = "nba-gm-test-migrations"\n[db.migrations]\nenabled = true\n'
        "[db.seed]\nenabled = false\n"
    )
    entries = git("ls-tree", "-z", f"{commit}:supabase/migrations").decode().split("\0")[:-1]
    names = []
    for entry in entries:
        metadata, name = entry.split("\t", 1)
        mode, kind, oid = metadata.split()
        require(mode == "100644" and kind == "blob" and MIGRATION.fullmatch(name),
                "Unexpected file in supabase/migrations.")
        (migrations / name).write_bytes(git("cat-file", "blob", oid))
        names.append(name)
    require(names and len({name[:14] for name in names}) == len(names),
            "Migration versions must be nonempty and unique.")
    return sorted(names)


def run(command, workdir, env, label):
    result = subprocess.run(command, cwd=workdir, env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, timeout=60, check=False)
    require(result.returncode == 0, f"{label} failed; CLI output withheld.")
    return result


def text(raw):
    return re.sub(r"\x1b\[[0-9;]*m", "", raw.decode(errors="replace")).replace("\r\n", "\n")


def expected_pending(output, names):
    local, remote = [], []
    header = False
    for line in text(output).splitlines():
        if not line.strip() or re.fullmatch(r"[\s─┼│|+\-]+", line):
            continue
        row = line.strip()
        if row[0] in "|│" and row[-1] in "|│":
            row = row[1:-1]
        columns = [cell.strip() for cell in re.split(r"[|│]", row)]
        if columns == ["Local", "Remote", "Time (UTC)"] and not header:
            header = True
            continue
        require(header and len(columns) == 3, "Unexpected migration history output.")
        left, right, _ = columns
        require(left and (not right or left == right), "Migration history drift.")
        local.append(left)
        if right:
            remote.append(right)
    versions = [name[:14] for name in names]
    require(header and local == versions and remote == versions[:len(remote)], "Migration history drift.")
    return names[len(remote):]


def check_dry_run(result, pending):
    stdout, stderr = text(result.stdout), text(result.stderr)
    banner = "DRY RUN: migrations will *not* be pushed to the database."
    heading = "Would push these migrations:\n"
    require(banner in stderr.splitlines(), "Missing Supabase dry-run marker.")
    if not pending:
        require(heading not in stderr and "Remote database is up to date." in stdout.splitlines(),
                "Dry run did not confirm an up-to-date database.")
    else:
        expected = [f" • {name}" for name in pending]
        require(stderr.count(heading) == 1 and stderr.split(heading)[1].splitlines()[:len(expected)] == expected
                and [line for line in stderr.splitlines() if line.startswith(" • ")] == expected,
                "Dry-run migration list disagreed with history.")


def confirm_live_push(command, workdir, env, pending):
    # The pinned CLI defaults to Yes on a ~1ms non-TTY timeout. Use a controlling
    # terminal, kill before closing it on failure, and never reach its 10-minute TTY timeout.
    expected = PROMPT + "".join(f" • {name}\n" for name in pending) + CHOICES
    pid, tty = pty.fork()
    if pid == 0:
        try:
            os.chdir(workdir)
            os.execve(command[0], command, env)
        finally:
            os._exit(127)
    output = b""
    approved = False
    deadline = time.monotonic() + 60
    try:
        while select.select([tty], [], [], max(0, deadline - time.monotonic()))[0]:
            try:
                chunk = os.read(tty, 4096)
            except OSError as error:
                if error.errno != errno.EIO:
                    raise
                break
            if not chunk:
                break
            if approved:
                continue
            output += chunk
            require(len(output) < 65536, "Live migration prompt did not match; apply refused.")
            if CHOICES in text(output):
                require(text(output).count(PROMPT) == 1 and text(output).endswith(expected),
                        "Live migration prompt did not match; apply refused.")
                os.write(tty, b"y\n")
                approved = True
                deadline = time.monotonic() + 360
        else:
            raise ValueError("Supabase apply timed out; inspect TEST history before retrying.")
        require(approved, "Live migration prompt did not match; apply refused.")
        _, status = os.waitpid(pid, 0)
        pid = None
        require(status == 0, "Supabase apply failed; inspect TEST history before retrying.")
    finally:
        if pid is not None:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
        os.close(tty)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="supabase", help=f"Supabase CLI {CLI_VERSION} executable")
    parser.add_argument("--apply", action="store_true", help="Apply a nonempty reviewed list (default: dry run)")
    parser.add_argument("--reviewed-sha", help="Full SHA copied from the dry run")
    parser.add_argument("--reviewed-migrations", help="Ordered comma-separated filenames copied from the dry run")
    args = parser.parse_args()
    if args.apply:
        require(os.getenv("GITHUB_RUN_ATTEMPT", "1") == "1",
                "Apply requires a new workflow dispatch; reruns cannot apply migrations.")
    target = TEST_URL.fullmatch(os.environ.pop("TEST_DATABASE_URL", ""))
    require(target, "Invalid TEST database URL; expected the allowed TEST session pooler.")
    password = unquote(target[1], errors="strict")
    require(password and password.isprintable(), "Invalid TEST database password encoding.")
    ca = os.environ.pop("SUPABASE_TEST_CA_PEM", "")
    require(ca.count("-----BEGIN CERTIFICATE-----") == 1, "Missing or invalid Supabase TEST CA certificate.")
    ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT).load_verify_locations(cadata=ca)

    commit = git("rev-parse", "HEAD").decode().strip()
    require(not os.getenv("GITHUB_SHA") or commit == os.environ["GITHUB_SHA"],
            "Checkout SHA differs from the workflow SHA.")
    if args.apply:
        require(args.reviewed_sha == commit, "Reviewed SHA must match the checkout SHA.")
        require(args.reviewed_migrations, "Apply requires a nonempty reviewed migration list.")
    else:
        require(args.reviewed_sha is None and args.reviewed_migrations is None,
                "Reviewed inputs are only accepted with --apply.")
    cli = shutil.which(args.cli)
    require(cli, "Supabase CLI not found.")
    cli = str(Path(cli).resolve())
    with tempfile.TemporaryDirectory(prefix="supabase-test-migrations-") as directory:
        workdir = Path(directory).resolve()
        names = stage(commit, workdir)
        certificate = workdir / "root.pem"
        certificate.write_text(ca)
        query = urlencode({"sslmode": "verify-full", "sslrootcert": str(certificate), "connect_timeout": 10})
        db_url = f"postgresql://postgres.{PROJECT}@{target[2]}:5432/postgres?{query}"
        env = {"HOME": str(workdir), "PATH": os.defpath, "LC_ALL": "C.UTF-8",
               "TERM": "dumb", "NO_COLOR": "1", "SUPABASE_TELEMETRY_DISABLED": "1"}
        version = run([cli, "--version"], workdir, env, "Supabase version").stdout.decode().strip()
        require(version == CLI_VERSION, f"Supabase CLI {CLI_VERSION} is required.")
        # ConnectByConfig rebuilds the URL without its original TLS parameters.
        env.update(PGPASSWORD=password, PGSSLMODE="verify-full", PGSSLROOTCERT=str(certificate))
        connection = ["--db-url", db_url]
        history = [cli, "migration", "list", *connection]
        push = [cli, "db", "push", *connection]
        pending = expected_pending(run(history, workdir, env, "Migration history").stdout, names)
        dry_run = [*push, "--dry-run"]
        check_dry_run(run(dry_run, workdir, env, "Dry run"), pending)
        listing = ",".join(pending)
        plan = f"TEST project: {PROJECT}\nReviewed SHA: {commit}\nPending migrations: {listing or '(none)'}"
        print(plan, flush=True)
        if summary := os.getenv("GITHUB_STEP_SUMMARY"):
            with open(summary, "a", encoding="utf-8") as file:
                file.write(f"### Supabase TEST preflight\n\n```text\n{plan}\n```\n")
        if args.apply:
            require(listing == args.reviewed_migrations, "Reviewed migration list does not match the live dry run.")
            confirm_live_push([*push, "--yes=false"], workdir, env, pending)
            try:
                remaining = expected_pending(run(history, workdir, env, "Migration history").stdout, names)
                check_dry_run(run(dry_run, workdir, env, "Dry run"), [])
                require(not remaining, "Pending migrations remain.")
            except (ValueError, OSError, subprocess.SubprocessError):
                raise ValueError("Postflight verification failed; inspect TEST history before retrying.") from None
            print("Postflight verified: migration history matches the checkout and dry run is clean.")


if __name__ == "__main__":
    try:
        main()
    except (UnicodeError, ssl.SSLError, OSError, subprocess.SubprocessError):
        sys.exit("Supabase TEST migration check failed; sensitive command details withheld.")
    except ValueError as error:
        sys.exit(str(error))

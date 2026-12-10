# Apply reviewed migrations to Supabase TEST

**Supabase TEST migrations** is a manual GitHub Actions workflow. It defaults to a dry run. It uses only `supabase/migrations/` from the dispatched commit and never links a project, runs seeds, repairs history, or admits an NBA Today snapshot. Production is out of scope.

## Before the first dispatch

Publication and credential setup are separate, explicitly authorized actions. An administrator must first verify that the repository's plan and visibility support the required protections:

- Publish the workflow to the protected default branch. The workflow refuses all other refs.
- Create the `supabase-test` environment. Allow deployments only from the protected default branch, require approval by a trusted reviewer, and prevent self-review and bypass where supported. Protect changes to the workflow and runner like other deployment code.
- Set `TEST_DATABASE_URL` **only** as an environment secret. Use the approved TEST project `wmtezjoitjmjynyvkyke` and its `eu-central-1` session pooler on port `5432`: `postgresql://postgres.<project-ref>:<percent-encoded-password>@<session-pooler>:5432/postgres`. Do not include query parameters. Never add a repository-wide copy of the secret or use credentials that also have access to production.
- Set `SUPABASE_TEST_CA_PEM` as an environment variable using the official database CA from the TEST project dashboard. The runner requires `verify-full` with that CA and checks the pooler host, port, database, and TEST routing username before connecting.

If GitHub cannot enforce the environment controls and scope the secret, **do not add it**. Keep migrations on the trusted local CLI instead.

## Plan, review, apply

1. In **Actions → Supabase TEST migrations → Run workflow**, select the default branch and leave **apply** unchecked. After environment approval, read the run summary. Review the full `Reviewed SHA` and every listed migration at that commit. If the list is `(none)`, stop: there is nothing to apply.
2. Dispatch a **new** run on the same branch with **apply** checked. Paste `Reviewed SHA` and the exact comma-separated `Pending migrations` list from the dry run into `reviewed_sha` and `reviewed_migrations`. If the branch advanced, run and review a new dry run.
3. Check that the run reports `Postflight verified`. Before approving the CLI's write, the runner compares history, the current dry run, and the CLI's live pending list. After applying, it verifies the complete version history and repeats the dry run. This checks migration versions, not schema equivalence.

Runs in the repository are serialized without canceling a running apply. Do **not** run local migration commands, change history, or make out-of-band schema changes while a workflow run is active. If an apply fails or is interrupted, inspect TEST history and schema before retrying: some migrations may already have committed. Apply reruns are refused; start with a fresh dry run and a new dispatch.

Offline contract check: `python3 -B tests/infrastructure/supabase/test_test_migrations.py`. The initial hosted smoke should be a no-op dry run if TEST history has not changed; verify a deliberately incorrect approved list fails before any write.

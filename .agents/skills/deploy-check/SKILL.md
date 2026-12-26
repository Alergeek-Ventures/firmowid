---
name: deploy-check
description: Use after a Firmowid PR is merged to main, at the end of full-send, or when asked whether a change reached production. Checks the CI deploy job, /health, the release on the sign-in page, the Gotenberg deploy and Sentry 30 minutes later.
---

# Deploy check

A merge to `main` deploys through the "Deploy production" job of the CI
workflow (`.github/workflows/ci.yml`, which calls `deploy-production.yml`).
You have no account in the production app: besides the public-page checks in
the auth-deploy-check skill, click nothing in production, and say so in the
report.

## 1. Wait for the CI run on main

```bash
sha=$(gh pr view <number> --json mergeCommit -q .mergeCommit.oid)
gh run list --branch main --commit "$sha" --workflow CI --json databaseId,status,conclusion
```

Wait in the background (`gh run watch <id> --exit-status` as a background
command, or an automation), never with sleep or polling. `gh run watch` can
stop early on a GitHub error or rate limit: confirm with
`gh run view <id> --json status,conclusion`.

Judge the deploy by the jobs, not by the run: "Deploy production" needs only
the change detection, translation and Gotenberg image jobs, so it can deploy
while tests or lint fail, and a run can end cancelled or failed after it.

```bash
gh run view <id> --json jobs -q '.jobs[] | select(.name | test("Deploy")) | .name + ": " + .conclusion'
```

- **"Deploy production / deploy" succeeded:** the app was deployed; go on.
- **It failed or was skipped:** the app was not deployed. Find the cause with
  `gh run view <id> --log-failed`. The job has already tried twice when its
  first attempt failed within two minutes of its start, whatever the cause;
  that attempt's error is in the step "Deploy to Coolify"
  (`gh run view <id> --log --job <job-id>`), not in `--log-failed`. If you
  cannot rerun the job, the change goes out with the next merge to `main`;
  do not push empty commits without the user's consent. The merge queue can
  merge several PRs at once, so your commit may have no run of its own: then
  check the run of the newest commit on `main`.
- **It failed at "Hold the deploy during a database upgrade":** the
  pull request it names deploys your commit too when it merges after the upgrade.
  Create an automation for 5:15 in Poland: when production does not contain your
  commit by then, rerun the job.
- **It was cancelled:** usually a newer push's deploy replaced it while it
  waited for the one before. That deploy builds the head of `main`, which
  contains your commit: check that run, then step 3.
- **"Deploy production / Verify the live version" failed:** the deploy job
  succeeded, but for five minutes production gave no three samples in a row in
  which the sign-in page carried this commit, or one that contains it, and
  `/health` was healthy. `gh run view <id> --log-failed` shows what every
  failed sample saw. Do step 3 by hand to see whether the change is live.
- **A Sentry release job under "Deploy production" still runs, failed or was
  cancelled:** the deploy does not wait for it. Until the release is finalized,
  frontend errors of that version reach Sentry without source maps. Rerun a
  failed or cancelled release only while its commit is still the head of
  `main`; otherwise the next code deploy brings its own release. Say in the
  report which of these happened.
- **"Publish translation snapshot" failed** (an outage of the external
  signing service): "Deploy production" is skipped. The change goes out with
  the next merge; say so in the report.
- **"Deploy production" failed with `Coolify deployment failed`:** nothing was
  deployed. Do not revert before you know the cause: get the deployment log
  the way the private wiki's page "Dostawcy" describes.

A merge notification can be false: always confirm with
`gh pr view <number> --json state,mergeCommit`.

## 2. Gotenberg

Only when `deployment/Containerfile.gotenberg` changed, whatever the app
deploy's result: "Deploy Gotenberg" does not depend on it. "Publish main
Gotenberg image" runs only when no image exists yet for that Containerfile,
so `skipped` there is fine. "Deploy Gotenberg" runs only while the repository
variable `COOLIFY_GOTENBERG_UUID` is set; if it was skipped, say in the report
that Gotenberg was not redeployed. When it ran, its log shows the new digest.
Read only the lines you need:

```bash
gh run view <id> --log --job <job-id> | grep -iE 'digest|sha256:|deploy' | head -40
```

## 3. Production runs the new commit

```bash
curl -fsS https://firmowid.pl/health
curl -fsS https://firmowid.pl/zaloguj | grep -o 'data-sentry-release="[^"]*"'
gh api repos/Alergeek-Ventures/firmowid/compare/<merge-sha>...<release-sha> -q .status
```

`/health` answers "healthy" (database, Oban, Gotenberg). The release is often
a later commit than your merge; `ahead` or `identical` means it contains it.
When the sandbox has no network, retry with an automation in 15 minutes; if
it does not come back, say in the report what you did not check.

## 4. Sentry 30 minutes later

Skip this when the user says so, or when the change cannot alter what runs in
production: only agent docs (AGENTS.md, skills), development tooling (for
example `mix check`, `mix dev.*`, devenv), tests, or CI jobs other than the
deploy. What ships in the release does run in production: `lib/` (except Mix
tasks), `config/`, `priv/` including the guides, and `assets/`. When you skip,
say in the report why.

Create an automation for 30 minutes after the last deploy. Then, in the
Sentry MCP (organization `alergeek`, project `firmowid`), with `T` the
deploy time:

- `search_issues`: `environment:production firstSeen:>T` and
  `is:unresolved environment:production lastSeen:>T`;
- when both are empty, also `search_errors` with `timestamp:>T`, and check
  that the release is recorded as a deploy. Skip that last check when no
  release was created: after a content-only deploy (see "Guides, feature and
  help pages" in AGENTS.md), and when the release job failed or was cancelled
  in the run of the commit production runs (step 3). When that job has not
  finished yet, check again once it has.

Open every event and decide whether it relates to the modules the change
touches; never judge by the title alone (`Ash.Error.Unknown` covers many
causes). Known recurring issues and their usual rhythm are on the private
wiki's page "Znane zgłoszenia Sentry": a known issue whose rhythm or cause
changed is a finding. Add what you learn there, with the date.

Two patterns right after a deploy are not regressions:

- a `RuntimeError` without text whose `oban_worker` tag names a worker that the
  event's `release` lacks (`git grep -F <worker> <release> -- lib` is empty).
  Sentry never shows Oban's "unknown worker": `Firmowid.Sentry` blanks exception
  texts. The anonymized production database keeps them for 30 days:
  `SELECT worker, state, count(DISTINCT id) FROM oban.oban_jobs
  CROSS JOIN LATERAL unnest(errors) AS x(err)
  WHERE err->>'error' LIKE '%unknown worker: %'
  OR err->>'error' LIKE '%module is not a worker: %' GROUP BY worker, state`.
  Not a regression when every attempt that failed this way ran before the
  previous release stopped and a later attempt passed, for example when the
  second attempt passed: the old container picked up the job;
- a single `Postgrex.Error` with `sqlstate=42703` (undefined column) from the
  previous release in the second of the deploy, after a migration dropped a
  column the current code no longer uses. CI's migration gate (see "Migrations"
  in AGENTS.md) fails such a drop while main still maps the column, so one of
  two things let it through: an allow comment in the migration file, or a drop
  merged before the deploy that removed the mapping was live. Resolve the
  issue and report which; when it was neither, report that the gate missed it.

When the Sentry tools are missing, count Oban jobs in `discarded` or
`retryable` state since the deploy in the anonymized production database
(see the production-debugging skill) and report that Sentry was not checked.

## 5. Changes that act only on a rare event

Use the anonymized production database: `SELECT` only, and numbers only in
the report.

- **Registration:** count new organizations and `Firmowid.Core.OnboardingDraft`
  records since the deploy.
- **Sign-in, sessions or authorization:** also run the auth-deploy-check
  skill.
- **KSeF sending, bank sync, invoice emails or another background process:**
  count what happened since the deploy, for example the last
  `Firmowid.Ksef.Workers.SubmissionWorker` job and `Firmowid.Ksef.%` jobs in
  `discarded` or `retryable` state; for an email change, mail and
  notification workers in `completed` and `discarded` state.
- **A one-off job from a migration (backfill):** its state and attempts; remove
  the worker later in a follow-up PR.
- **Before a PR deletes an Oban worker or queue:** no unfinished job may be left:
  `SELECT state, count(*) FROM oban.oban_jobs WHERE worker = '<worker>' GROUP BY state`
  (for a queue: `queue = '<queue>'`) shows none in `available`, `scheduled`,
  `retryable` or `executing`.
- **The event has not happened yet:** create a Kaneo task with the exact
  verification steps and a date, so a later run checks it.

When the change removes a feature flag from the code, archive the flag in
PostHog only after step 3.

## Report

The PR, the merge SHA, the deploy time (UTC), `/health`, the release, the
Sentry result, the Kaneo task if you created one, and what you did not check
(for example clicks in production or a send to KSeF).

# Firmowid agent's instructions

This document contains instructions for AI agents working on this codebase.

This is an Elixir LiveView app. It is focused on invoicing, bank accounts synchronization,
and other tasks related to company management, like payroll or client's billing.

## Never publish private data

This repository is public. NEVER publish private data from production, a
production dump, a local copy of it, or anything a user shares: names of
organizations, counterparties or people, NIPs, PESELs, bank account numbers,
amounts, invoice, transaction and payroll details, card or transfer references,
email addresses, phone numbers. Internal company facts are private too: who
is on the team and in what role, and which production organizations are the
team's own.

- This covers code, comments, tests, fixtures, seeds, commit messages, branch
  names, PR titles, descriptions and comments, screenshots and attachments.
- Use made-up examples ("Acme Sp. z o.o.", "Jan Kowalski", "1234567890"), never
  real samples. Describe results from real data without names, numbers or
  amounts.
- Before every push, PR or comment, check the diff, commit messages and texts
  for such data. A leak cannot be undone by editing: GitHub keeps PR edit
  history and force-pushed commits.

## Development server

`mix dev.up` starts the local environment: PostgreSQL, S3, Gotenberg and the
Phoenix server. `mix dev.down` stops it and clears the local database; the next
`mix dev.up` recreates it and runs the seeds, so data outside the seeds is
lost. Check `mix dev.status` before deciding whether a restart is needed. In a
sandbox, run every `mix` command inside devenv: `devenv shell -- mix …`.

A fresh checkout lacks dependencies, translations and env files:
`devenv shell -- wt hook pre-start --yes` installs them and runs `mix dev.up`.
`mix dev.up` alone installs neither, so after `mix.lock` or
`assets/package-lock.json` change, run `mix setup`.

Tidewave MCP is part of the application, served by the Phoenix server: it is
available only while `mix dev.up` runs, and after the server starts or
restarts you may need to reconnect the MCP server to get its tools. Use it for
runtime inspection and debugging. It never shows production; for production
issues follow the production-debugging skill. Its entry is the same in
`.mcp.json`, `.codex/config.toml` and `opencode.json`; change all three
together.

## Local access and seed data

The local database is seeded by default, so sample accounts and data are
available for development and manual testing.

- Sign in with `kinga@biurocyfrowe.pl` / `kolejka123456`.
- Visit `/development` in the application for the full seed data guide.

## Use git

Commit messages follow **Conventional Commits (Angular variant)**:
`<type>(<scope>): <subject>`, with an optional scope. The subject starts with a
lower-case letter, no line is longer than 100 characters, and merge commits are
blocked. The `pre-push` hook in `.githooks` refuses a push that breaks these
rules; CI would reject it after starting a full run.

Describe a pull request with the
[template](.github/pull_request_template.md), in Polish and briefly; the title
stays in English, in the commit format above. `gh pr create` does not load the
template by itself: copy it, fill it in and pass it with `--body-file`. A
versions-only dependency update and a security fix follow their skills instead;
for a security fix that also limits what may be said in public.

Do not rebase a green pull request only because it is behind main: the merge
queue tests it on top of main anyway, and the push starts another full run.
Rebase to resolve a conflict or to get a fix from main that you need.

## Decisions and merging

Decide by what a wrong choice costs. Agents write almost all of this codebase
and code is cheap, so every decision a follow-up commit can undo is yours:
architecture, data model, naming, placement in the UI, interface copy, test
scope, splitting work into PRs, choosing between variants. Keep every operation
cheap to change and to undo, for example a migration that keeps the old data
until a later one removes it, so that more decisions stay yours. Take the
option you would recommend, record it under "Assumptions" in the PR and the
Kaneo task, and keep going.

The codebase and its environments are ours, so clean up what a change leaves
behind: old columns and data kept for a rollback, flags that are fully on,
compatibility code, unused modules, scripts and fixtures. Remove them in a
follow-up PR once the change is verified in production; until then, list each
leftover in a Kaneo task so the cleanup is not lost.

The owner decides only what a revert cannot undo or what commits Firmowid to
people outside the team: prices and plan contents, legal texts and privacy
promises, what leaves the system for good (a new email to customers or a
change to whom or when one is sent, a change to what is sent to KSeF or when,
money movements, a one-off send), production data lost for good, and
overriding a decision the owner recorded. Do all the work that does not depend on the
answer, ask every such question at once with your recommendation, and stop at
a ready PR.

Such a decision is settled once the owner, or a person the owner authorized for
that matter in the team's wiki, has made it and the task or the wiki records it
with the person and the date. A PR that only carries out settled decisions holds
none of the owner's open decisions. Whatever they leave open stays the owner's,
and so does a decision whose record you cannot check. An agent's recommendation
or assumption settles nothing. In this repository and its PRs, say that the
decision is recorded, not who made it.

Merging follows the same test, because a merge to main deploys to production.
When a PR holds none of the owner's open decisions and does not need the
designer's acceptance (see "Design and UI work"), take it through review, CI and
merge yourself (full-send skill) and verify the deploy (deploy-check skill);
otherwise stop at a ready PR (full-stop skill). This section is the owner's
standing, explicit request for those skills.
A dependency update that changes only versions follows the dependency-updates
skill instead: CI and its script are the review. A security advisory or a
compromised package follows the vulnerability-response skill, which can merge
ahead of the queue or of CI.

A PR that is ready to merge except that it must wait for a set date gets the
`merge scheduled` label, and its description opens with the date, the reason and
what will merge it (an automation or a person). Do not merge a PR with this
label before that date. Remove the label if the date is dropped.

## Kaneo tasks

Work is tracked in Kaneo, project FIR. The code is the source of truth; a task
carries what the code cannot tell the next agent: why the work exists, what
was decided and what was verified.

When you have the `Tela` MCP, the team's private wiki, look there before
asking a person, and add what you learn there with its source. Its private
details never go into this repository, PRs or commits; a decision about the
code or the product still goes into the repo as described below, without them.

- Before starting a task, check main and open PRs. If the work is already
  done, close the task with a link to the commit instead of redoing it.
- When the work has a task, put its number in the PR description and in a
  `Refs: FIR-123` commit footer. Without access to Kaneo, put what the task
  would get in the PR description, or in your report when there is no PR.
- Once the deploy is verified, comment on the task with the PR, the evidence
  and the assumptions you made, then move it to done. Cancel a task or mark it
  a duplicate only with one sentence of reason and a link.
- New work is a new task linked to the old one, not comments on a done task.
- What you put off to get a change out (an edge case, a deeper test, a cleanup)
  goes to the night queue without a person's assessment. Label it `taśma`, with
  priority `low` (higher only when users meet the problem today) and a
  `## Doprecyzowanie` section in Polish that says why, when it is done and how
  to check it. File one task per area, not one per finding, or add to one that
  is already in the queue and nobody has started. Status `todo` means an agent
  can take it now; when it waits for a date, a verified deploy or other work, set
  `planned` and say for what: a daily run moves it to `todo` afterwards.
- Anything with an open decision of the owner, the designer's acceptance (see
  "Decisions and merging" and "Design and UI work") or a person's step stays out
  of that queue, as a task of its own, and so does a new feature. Leave it without
  the labels `taśma` and `warsztat`: a person assesses it.
- When a rework in progress will change the same code, the task waits for it: set
  `planned` and add the relation "the rework `blocks` this task".
- A step only a person can do, such as a change in an external panel, is its
  own subtask with that person, a date and the signal that shows it is done.
- Everything the next agent needs goes into the task: text, tables, and
  screenshots as attachments. Never a path in a sandbox or on someone's
  machine, or a page that needs another tool's login.
- A decision that applies beyond the task goes into the repo in the same PR
  (AGENTS.md, a skill, PRODUCT.md or DESIGN.md); the task comment links to it.

## Manual testing and good will

While we employ a bunch of tools to analyze code and catch bugs early, it's
still important to test your changes manually. This is especially true for
changes that affect the user interface or are introducing something new.

Always go above and beyond to make sure that whoever comes after you
understands what you've done, that it works and that it's correct.

For example, after changing an invoice form, open the application in a browser
and click through the affected flow as a real user: fill in the form, submit it,
check validation messages, and verify the saved invoice. Use browser interaction
to validate the behavior, not just compilation or automated tests.

- A bug fix is done only after you reproduced the failure before the change and
  observed the working flow after it, in the browser or through Tidewave
  (logs, `project_eval`). State that evidence in the report.
- Explain the root cause, and for a regression why it appears now, before
  changing code.
- When the user reports the same error again, read the logs and the library
  source in `deps/` before trying another fix. Inspect real values at runtime
  instead of assuming their shape.
- For UI work, compare the result with the reference the user gave (design,
  PDF, an existing component) and copy styling from the closest existing
  component.
- When you test production (https://firmowid.pl) in a browser, open
  `https://firmowid.pl/?internal=1` once first, in every new browser profile or
  incognito session, so PostHog marks your browser as internal traffic and
  excludes it from analytics.

## Design and UI work

These hold the design context of the application UI (the landing page has its
own visual language, see DESIGN.md). Read the parts your task needs before
changing what users see:

- `PRODUCT.md`: who uses Firmowid, what for, and the product principles.
- `DESIGN.md`: the visual system (colours by ledger side, type scale, radii,
  motion) and the table of primitives with their variants.
- The storybook at `/development/storybook` (development only): the primitives
  that have a story in `storybook/components/`, rendered with their variants by
  the real components. Not every primitive has one yet (modals are on
  `/development/modale`), so check `lib/firmowid_web/design_system/components`
  and `lib/firmowid_ui/components` before concluding that one is missing.

For craft (layout, hierarchy, copy density, critique, polish) use the
impeccable skill. For exploring a new solution, prototypes, variants and work
on Doop, the design canvas, use the
[design-iteration skill](.agents/skills/design-iteration/SKILL.md).

- Build from the primitives in DESIGN.md. A hand-rolled copy of one is drift,
  and so is an arbitrary value outside the scales (`text-[15px]`, `bg-[#…]`).
  When the design needs something the system lacks, say so and extend the
  primitive or the scale instead of working around it.
- The design system grows only through code, and improves as features use it:
  a fixed input, a better border, a missing variant. A new or changed
  primitive, its story in `storybook/components/<name>.story.exs` (the
  convention is in `FirmowidWeb.Development.Doop`) and its DESIGN.md row go in
  the same commit; `mix doop.sync` carries it to Doop's library canvas. CI warns
  on a pull request that changes primitives without DESIGN.md or a story.
- Write a primitive's variants with `variant` and `styles`
  (`FirmowidUI.Primitive`, see DESIGN.md "Adding a primitive"), not as
  classes picked in the template: then it exports to Doop with its variants by
  construction. Commit the `assets/css/primitives.css` that `mix compile`
  rewrites; CI fails when it is stale.
- A redesign of an existing view and the UI of a new feature wait for the
  designer: get their acceptance of the design before you merge, and stop at a
  ready PR without it. Every other UI change, such as a fix, or a state or field
  added to an existing feature, does not wait for the designer.
- Provisional design decisions in a change you merge yourself carry
  `TODO(design-review):` (now, alternative); a re-review starts from
  `git grep -n "TODO(design-review)"`.
- When a view and DESIGN.md disagree, the designer's recorded decision wins;
  without one, DESIGN.md does. Correct whichever is wrong in the same pull
  request, so the next agent decides it right without asking: the view, or
  DESIGN.md (PRODUCT.md for a product principle), where a decision for one view
  only goes in as an exception. When the rules on who decides were unclear or
  misled you, clarify them in this file too; giving a decision to someone else is
  the owner's call.
- When the work settles a durable fact about users, their context or a product
  principle, update PRODUCT.md in the same pull request.
- A lesson from the user's design feedback that applies beyond the current
  screen belongs in DESIGN.md (usually Do's and Don'ts), not only in the
  conversation.
- One-off UI for a single feature stays in that feature (see the
  repository-organization skill) until another feature needs it.

## Automated Tests

They have value, and we have these in our codebase, as part of our validation suite.
They have to be super fast, test critical paths for regressions.

Do not **overtest**. We never want to be held back by outdated or inflexible
tests.

- Do not add tests by default. Write them for critical business paths (money,
  invoices and KSeF, authorization and tenancy, data integrity).
- Do not test development tooling (`mix dev.*`, Mix tasks, tunnels), internal or
  admin views, telemetry, analytics, proxies, lint rules or glue code. When the
  user says no tests, remove the ones already written.
- Prefer testing features the way a user uses them, through
  `Phoenix.LiveViewTest` (see the phoenix-liveview-testing skill), over testing
  internal functions.
- Tests produce no log output; capture expected logs with `capture_log`.

### Golden files

A test keeps the net pay of made-up employees, or the reason it is refused, in a
text file, `lib/firmowid/payroll/fixtures/payouts.txt`. The file does not say
that they are right, only that they have not changed unnoticed.

- When such a test fails and you did not mean to change an amount or a refusal,
  your change has a side effect: fix the change, not the file.
- When you meant to, run the test with `UPDATE_GOLDEN=1`, read the whole diff of
  the file, name in the PR description the rule that changed and, when amounts
  changed, work out one of them by hand from it. A changed case the rule does not
  explain is a bug, even when every test is green.
- A new rule (a rate, a limit, a kind of contract) adds a case just below and one
  just above its limit. Work out a new case's amounts by hand: no earlier
  version exists to compare them with.
- When `main` changed the file too, take `main`'s version and rewrite it again;
  never merge the two by hand.
- Cases are invented. Never take one from production.

`lib/firmowid/fixtures/authorization.txt` lists who may run each action and read each
protected field. Adding an action or changing who passes a policy changes it: rewrite it with
`UPDATE_GOLDEN=1 mix test lib/firmowid/authorization_golden_test.exs`, read its diff and, when
an existing line changed, say in the PR description who gained or lost what. Access you did not
mean to give is a bug in the policy: fix the policy, not the file. "some" does not say
on what condition: a wider filter or a dropped condition of the call (its arguments, a recent
sign-in) can leave the line unchanged, so test that yourself.

## Error reporting

Let errors bubble up through the Elixir layers and reach the Sentry handlers at
the boundary: `Sentry.PlugCapture` in the endpoint, the LiveView telemetry
handler in `Firmowid.Sentry` and the Oban integration. Do not report errors to
Sentry by hand at each call site.

- Return `{:error, _}` up the call chain or let unexpected failures crash. Do
  not swallow errors, rescue them into fallback values or turn them into
  `:ok`.
- Handle an error only where there is a meaningful reaction, such as a
  validation message for the user.

## Background jobs across a deploy

The previous release runs jobs beside the new one for about a minute and fails
those whose worker it lacks: three attempts can be used up within 40 s.

- Queue a job for a worker added in the same change at least 5 minutes ahead, as
  `priv/repo/migrations/20261212235000_import_ksef_history.exs:15` does, or one
  deploy later. After a failed deploy or a rollback the release without the
  worker takes it when due: check the deploy before then, or reschedule the job.
- Delete a worker one deploy after the last code that queues it (callers, cron
  entry, AshOban trigger: `scheduler_cron false`), once that deploy is live and no
  unfinished job of it is left (query: deploy-check skill, section 5).
- A queue no release runs keeps its jobs `available` for ever, without an error:
  remove a queue only after its jobs are gone.

## Migrations

Generate schema migrations with Ash (`mix ash.codegen`), not
`mix ecto.gen.migration`. Two kinds are hand-written Ecto migrations, because
Ash does not generate them: data-only corrections, and the drop in the second
deploy of a split (below), for a column or table Ash no longer knows. A
migration that exists only on the current unmerged branch is edited or
regenerated in place; do not stack a corrective migration on top of it.

Production applies migrations while the new container starts, and the previous
release keeps serving requests and running jobs on the new schema until it is
stopped; a rollback returns to that release on the same, already migrated
database, and never runs a migration's `down`. So a migration must leave a
schema that the code on main before the change can still use:

- Drop a column or table one deploy after the code stopped using it. In the
  first pull request remove the attribute, run `mix ash.codegen <name>`, and
  take the `remove` line out of the generated `up` and the matching `add` out
  of its `down`, which would add what is still there; keep the regenerated
  snapshot, and the migration too when nothing is left in it. For a removed
  resource the generator asks whether to drop the table; without a terminal
  the question goes unanswered, it generates no migration and marks the
  table's snapshot `drop_table_opted_out`, which is what the first pull
  request needs (with a terminal, answer no). In a second pull request, once
  the first is live (deploy-check skill), add the drop as a hand-written
  migration whose `down` restores the column or table; with a dropped table,
  delete its directory under `priv/resource_snapshots` as well, so that the
  generator stops asking.
- Do not rename a column or table in place. Keep the column and point the
  attribute at it (`source: :old_name`), or add the new column, write both and
  backfill, then read the new one, then remove the old one, each in its own
  deploy.
- Add a required column with a database default, or nullable first and
  `NOT NULL` one deploy later, after a backfill.
- Replace the unique index of an identity used in `upsert_identity` in two
  deploys: add the new index beside the old one and move the upsert to it, then
  drop the old index.
- Never call the network or loop over rows in a migration. It runs while the new
  container starts, in a transaction that keeps every lock until it ends, so such
  work goes into an Oban job (see "Background jobs across a deploy").
- A migration that waits 5 s for one lock fails, and the deploy with it
  (`lock_not_available` in the container log): while an `ALTER TABLE` waits,
  every later query to that table waits behind it. Find the long transaction,
  then run the deploy again. The limit counts for each lock separately, and the
  locks already taken are held meanwhile, so change busy tables in separate
  migrations. Migrations with `@disable_ddl_transaction true` have no limit, so keep
  them to `CREATE INDEX CONCURRENTLY` and the like (`Firmowid.Migrator`).
- Never edit, rename or delete a migration that is on main: production has
  applied it and never runs the new text. Add a new migration. Removing the
  enqueue of a one-off job whose worker is being deleted is the one exception.

CI's migration gate (`scripts/migration_gate.py`, in the lint job) reads the
`up` of the migrations a change adds and fails when the code on main is certain
to break on them: a dropped or renamed column or table it still maps, a
required column without a database default in a table it inserts into, the
unique index of an upsert identity dropped or replaced, a column type changed
to another family. It prints the split. Run it before pushing, after
`git fetch origin main`:
`python3 scripts/migration_gate.py check origin/main HEAD`. It reads commits
only: a migration that is not committed is invisible to it, and
`files origin/main <paths>` reads migration files of the working tree instead.
A branch that is behind main gets the same answer as a rebased one.

What the gate does not do:

- It cannot see what is deployed. Main's tip counts as the serving release from
  the moment it is merged, so the drop of a split passes as soon as its first
  pull request is merged, also while that deploy is still running or has
  failed. Check that the first deploy is live before merging the second; the
  gate prints the commit that removed the mapping and its age.
- It lists, without failing, the operations whose outcome depends on existing
  rows (a unique index, a constraint, `NOT NULL`, a rewrite of rows): CI's
  database is empty.
- It warns, without failing, about a migration that can stall production, and
  prints the form that does not: on the largest tables (`LARGE` in the script) an
  index built without `CONCURRENTLY`, a table rewrite, an `UPDATE` or `DELETE`; on
  any table `text` to `citext` on an indexed column and a network call written in
  the migration file. It sees neither a network call inside a function of the
  application nor a loop over rows.
- It reads migrations with patterns, not with Elixir. A statement it cannot
  read that removes, drops or renames something is a warning (RISK): read it
  yourself. Enum values, job workers and messages between two releases are not
  checked.

When a break is intended and harmless, or the gate is wrong, paste the line it
prints under the finding into the migration file, with a reason in your own
words on the same line:
`# migration-gate: allow drop_column organizations.legacy_flag -- <reason>`.
The kinds are `drop_column`, `rename_column`, `drop_table`, `rename_table`,
`add_not_null`, `upsert_index`, `type` and, to silence a warning, `lock_index`,
`lock_rewrite` and `lock_backfill`; the table and column must be the finding's.
This comment is the only door, and the reviewer sees it in the diff.

## Code Quality Verification

Before pushing, run `mix check`; it checks only what the change touches,
and `mix check --all` checks everything. CI runs every check on all files, so
after pushing, watch the CI run and fix what it reports.

Once a week `.github/workflows/gate-canary.yml` plants a defect under every check
of the pull request jobs and opens a GitHub issue labelled `gate-canary` for a
check that accepts it. When you add or rename a CI step, give it a plant, or an
exemption with its reason, in `.github/canary/plants.json` in the same pull
request.

Every night `.github/workflows/nightly.yml` builds main from nothing and runs the seeds and the
whole test suite on that build. All red checks of a night share one GitHub issue labelled
`nightly`; the first green night closes it.

## Guides, feature and help pages

The pages under `/poradnik`, `/funkcje`, `/pomoc` and `/blog` are Markdown files in
`priv/guides`; `FirmowidWeb.Landing.Utilities.Guides` documents their front
matter. They compile into the release, so an edit reaches production with a
deploy.

- Set `published` to the day the page should go live. Until that day in Poland
  the page is missing from the lists and the sitemap and its address returns
  404; then it appears without another deploy. Merge a finished page early
  instead of moving its dates to the merge day. In development every page
  shows. Its `llms.txt` entry goes in the same PR and links to a 404 until then.
- A pull request that changes only `priv/guides/`, `priv/landing/`,
  `priv/static/landing/`, `priv/static/images/guides/`,
  `priv/static/images/landing/` or `priv/static/llms.txt` takes the short CI
  path: the Markdown formatting check, the landing tests and the deploy, without
  Credo, Dialyzer, the Docker check and the full test suite. Any other file runs
  every check, so keep code changes in a separate PR. In the merge queue such a
  pull request runs every check while a code change is queued ahead of it: its
  green run merges that change too.
- A guide sets `read_next`: three slugs of the guides on the closest topics, the
  closest first, from any category. They are the list under the guide; add a
  fourth when one of them is not published yet. Add a new guide to the lists of
  the guides it belongs with, because a test requires a link to every guide.
- The monthly news is `priv/guides/blog/<month>-<year>.md`, such as
  `styczen-2027.md`, without `category` and `read_next`. Until the first entry goes
  live, `/blog` returns 404 and the footer and the sidebar do not link to it.
- Format the Markdown with `oxfmt priv/guides`; CI and `mix check` reject
  unformatted guides.

## The assistant's knowledge files

The in-app assistant answers customers from `priv/assistant/skills/*.md`. A PR
that changes what a customer sees also corrects, in the same PR, the files that
name the changed code in their `sources`. Once a week a separate run checks the
rest. The command that finds the files, the rules for the text and the weekly
check are in the
[assistant-knowledge skill](.agents/skills/assistant-knowledge/SKILL.md).

## Code Style Guidelines

### Repository organization

Consult the [repository-organization skill](.agents/skills/repository-organization/SKILL.md)
when placing code, organizing modules, extracting shared components or reviewing architectural boundaries.

### User-facing URL language

User-facing paths, query param keys and readable query values are Polish; follow
the [polish-user-facing-urls skill](.agents/skills/polish-user-facing-urls/SKILL.md)
whenever you add, change or remove one.

### Pure Elixir Files Preference

Avoid writing `.heex` templates. Sometimes, it's unavoidable, but prefer Elixir
files, as they have access to Credo and will be linted / checked more rigorously.

### Automated Test File Location

Tests are colocated with the code they test — placed as close to the source files as
possible inside `lib/`, not in a separate `test/` tree. This is followed across the
entire codebase. Example: tests for `lib/firmowid/finances/transaction.ex` live
at `lib/firmowid/finances/finances_test.exs`.

### Module Documentation

- Every module has a concise `@moduledoc` describing its purpose, or
  `@moduledoc false` when it is internal; Credo enforces this.
- Functions called from outside their module have a concise `@doc`. Add a
  `@spec` when the types are not obvious from the name and arguments (for
  example `{:ok, t} | {:error, term}` returns). `@impl` callbacks need neither.

### Sobelow

- All issues from Sobelow must be fixed - if it's a false positive, explain why
- Never skip rules via config - use `# sobelow_skip` comments with explanations
- When adding a skip comment, always explain WHY it's safe:

```elixir
# sobelow_skip ["Traversal.FileModule"]
# file_path comes from scanning the project directory (filtered through gitignore),
# not from user-controlled web input. This is a CLI tool indexing local files.
defp read_file(file_path) do
  File.read(file_path)
end
```

- Try to refactor code to avoid violations when possible
- Common false positives in this codebase:
  - `Traversal.FileModule` - File operations on project files (not web input)
  - `SQL.Query` - Hardcoded SQL with parameterized user input

# Documentation

- Never write a library call from memory. Check the installed version in
  `mix.lock` and read its documentation (Tidewave `get_docs`, HexDocs) or its
  source in `deps/` before using a function or option.
- Before writing a client, wrapper or helper, check whether an installed
  dependency already provides it.
- Back claims about library behavior or configuration with a link or a
  `deps/` path.

## Usage rules

These are linked to installed dependencies, so should be exactly matching to
the code you write.

<!-- usage-rules-start -->
<!-- phoenix:ecto-start -->
## phoenix:ecto usage
[phoenix:ecto usage rules](deps/phoenix/usage-rules/ecto.md)
<!-- phoenix:ecto-end -->
<!-- phoenix:html-start -->
## phoenix:html usage
[phoenix:html usage rules](deps/phoenix/usage-rules/html.md)
<!-- phoenix:html-end -->
<!-- phoenix:liveview-start -->
## phoenix:liveview usage
[phoenix:liveview usage rules](deps/phoenix/usage-rules/liveview.md)
<!-- phoenix:liveview-end -->
<!-- phoenix:phoenix-start -->
## phoenix:phoenix usage
[phoenix:phoenix usage rules](deps/phoenix/usage-rules/phoenix.md)
<!-- phoenix:phoenix-end -->
<!-- ash-start -->
## ash usage
_A declarative, extensible framework for building Elixir applications._

[ash usage rules](deps/ash/usage-rules.md)
<!-- ash-end -->
<!-- ash:actions-start -->
## ash:actions usage
[ash:actions usage rules](deps/ash/usage-rules/actions.md)
<!-- ash:actions-end -->
<!-- ash:aggregates-start -->
## ash:aggregates usage
[ash:aggregates usage rules](deps/ash/usage-rules/aggregates.md)
<!-- ash:aggregates-end -->
<!-- ash:authorization-start -->
## ash:authorization usage
[ash:authorization usage rules](deps/ash/usage-rules/authorization.md)
<!-- ash:authorization-end -->
<!-- ash:calculations-start -->
## ash:calculations usage
[ash:calculations usage rules](deps/ash/usage-rules/calculations.md)
<!-- ash:calculations-end -->
<!-- ash:code_interfaces-start -->
## ash:code_interfaces usage
[ash:code_interfaces usage rules](deps/ash/usage-rules/code_interfaces.md)
<!-- ash:code_interfaces-end -->
<!-- ash:code_structure-start -->
## ash:code_structure usage
[ash:code_structure usage rules](deps/ash/usage-rules/code_structure.md)
<!-- ash:code_structure-end -->
<!-- ash:data_layers-start -->
## ash:data_layers usage
[ash:data_layers usage rules](deps/ash/usage-rules/data_layers.md)
<!-- ash:data_layers-end -->
<!-- ash:exist_expressions-start -->
## ash:exist_expressions usage
[ash:exist_expressions usage rules](deps/ash/usage-rules/exist_expressions.md)
<!-- ash:exist_expressions-end -->
<!-- ash:generating_code-start -->
## ash:generating_code usage
[ash:generating_code usage rules](deps/ash/usage-rules/generating_code.md)
<!-- ash:generating_code-end -->
<!-- ash:migrations-start -->
## ash:migrations usage
[ash:migrations usage rules](deps/ash/usage-rules/migrations.md)
<!-- ash:migrations-end -->
<!-- ash:query_filter-start -->
## ash:query_filter usage
[ash:query_filter usage rules](deps/ash/usage-rules/query_filter.md)
<!-- ash:query_filter-end -->
<!-- ash:querying_data-start -->
## ash:querying_data usage
[ash:querying_data usage rules](deps/ash/usage-rules/querying_data.md)
<!-- ash:querying_data-end -->
<!-- ash:relationships-start -->
## ash:relationships usage
[ash:relationships usage rules](deps/ash/usage-rules/relationships.md)
<!-- ash:relationships-end -->
<!-- ash:testing-start -->
## ash:testing usage
[ash:testing usage rules](deps/ash/usage-rules/testing.md)
<!-- ash:testing-end -->
<!-- ash_postgres-start -->
## ash_postgres usage
_The PostgreSQL data layer for Ash Framework_

[ash_postgres usage rules](deps/ash_postgres/usage-rules.md)
<!-- ash_postgres-end -->
<!-- ash_postgres:advanced_features-start -->
## ash_postgres:advanced_features usage
[ash_postgres:advanced_features usage rules](deps/ash_postgres/usage-rules/advanced_features.md)
<!-- ash_postgres:advanced_features-end -->
<!-- ash_postgres:best_practices-start -->
## ash_postgres:best_practices usage
[ash_postgres:best_practices usage rules](deps/ash_postgres/usage-rules/best_practices.md)
<!-- ash_postgres:best_practices-end -->
<!-- ash_postgres:check_constraints-start -->
## ash_postgres:check_constraints usage
[ash_postgres:check_constraints usage rules](deps/ash_postgres/usage-rules/check_constraints.md)
<!-- ash_postgres:check_constraints-end -->
<!-- ash_postgres:configuration-start -->
## ash_postgres:configuration usage
[ash_postgres:configuration usage rules](deps/ash_postgres/usage-rules/configuration.md)
<!-- ash_postgres:configuration-end -->
<!-- ash_postgres:custom_indexes-start -->
## ash_postgres:custom_indexes usage
[ash_postgres:custom_indexes usage rules](deps/ash_postgres/usage-rules/custom_indexes.md)
<!-- ash_postgres:custom_indexes-end -->
<!-- ash_postgres:custom_sql_statements-start -->
## ash_postgres:custom_sql_statements usage
[ash_postgres:custom_sql_statements usage rules](deps/ash_postgres/usage-rules/custom_sql_statements.md)
<!-- ash_postgres:custom_sql_statements-end -->
<!-- ash_postgres:foreign_keys-start -->
## ash_postgres:foreign_keys usage
[ash_postgres:foreign_keys usage rules](deps/ash_postgres/usage-rules/foreign_keys.md)
<!-- ash_postgres:foreign_keys-end -->
<!-- ash_postgres:migrations-start -->
## ash_postgres:migrations usage
[ash_postgres:migrations usage rules](deps/ash_postgres/usage-rules/migrations.md)
<!-- ash_postgres:migrations-end -->
<!-- ash_postgres:multitenancy-start -->
## ash_postgres:multitenancy usage
[ash_postgres:multitenancy usage rules](deps/ash_postgres/usage-rules/multitenancy.md)
<!-- ash_postgres:multitenancy-end -->
<!-- usage_rules:elixir-start -->
## usage_rules:elixir usage
[usage_rules:elixir usage rules](deps/usage_rules/usage-rules/elixir.md)
<!-- usage_rules:elixir-end -->
<!-- usage_rules:otp-start -->
## usage_rules:otp usage
[usage_rules:otp usage rules](deps/usage_rules/usage-rules/otp.md)
<!-- usage_rules:otp-end -->
<!-- usage-rules-end -->

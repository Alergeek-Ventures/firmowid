# Firmowid agent's instructions

## Never publish private data

This repository is public. Never publish private production or user-shared data in
code, comments, fixtures, seeds, commits, branches, pull requests, screenshots or
attachments. This includes names of organizations or people, tax and national ID
numbers, bank accounts, amounts, business records, email addresses and phone numbers.

Use made-up examples. Describe results from real data without identifying values.
Before every push, PR or comment, check the complete diff and message: editing or
force-pushing does not erase GitHub's history.

## Worktree autonomy

Within the agreed task, edit files and local application data and restart this
worktree's development server without separate approval. Do not interfere with
other worktrees, their processes, data or services.

- Use `mix dev.status` to inspect this worktree's services. Restart with
  `mix dev.down && mix dev.up`; this recreates and reseeds its local database and
  deletes data absent from the seeds.
- Tidewave MCP targets this worktree and is the primary runtime inspection tool.
  It never shows production; use the production-debugging skill for production.
- The seeded sign-in is `kinga@biurocyfrowe.pl` / `kolejka123456`.
  `/development` documents the sample data.

MCP server definitions are shared across harnesses in `.mcp.json`,
`.codex/config.toml` and `opencode.json`. Keep changes to all three in sync and
check the tools actually available in the current session.

## Git

Finish and verify the work, then ask before committing. Commit only after explicit
user approval.

## Scope and simplicity

Make the smallest change that solves the problem. Reuse existing mechanisms and
handle data shapes the code, data or library contract can actually produce. Do not
change unrelated files or add unrequested infrastructure, abstractions or tests.

When fixing a pattern, fix every instance or list the remainder. Do not create
Markdown notes or scripts unless asked. Read the complete diff before reporting
and remove anything outside the task. Propose separate PRs for independent work.

## Verification

For a narrow change, run its focused check first. Before pushing, run `mix check`
once; `Mix.Tasks.Check` documents its scope. Format changed source files with
`mix format <paths>` and guides with `oxfmt priv/guides`. Skipped checks are not
evidence of success. CI is the final gate for its additional checks.

Reproduce a bug before fixing it and observe the corrected flow afterward. Explain
the root cause. For UI changes, click through the real flow in a browser and compare
against the supplied reference or closest existing component. For production browser
testing, first open `https://firmowid.pl/?internal=1` in each browser profile.

Tests must be fast and cover critical business paths, not development tooling,
admin views, telemetry, analytics or glue code. Prefer `Phoenix.LiveViewTest` for
user-facing behavior and capture expected logs with `capture_log`.

Let errors reach the endpoint, LiveView and Oban Sentry handlers. Do not report
them manually at each call site, swallow them or rescue into fallback values.
Handle errors only where there is a meaningful reaction, such as user validation.

## Domain contracts

### Migrations

Use Ash/AshPostgres migration tooling; do not generate ordinary Ecto migrations.
A manual migration is allowed only in an emergency, with the reason and follow-up
documented in the PR. Edit an unmerged branch's migration in place rather than
stacking a corrective migration.

### Guides

Pages under `/poradnik`, `/funkcje` and `/pomoc` live in `priv/guides` and compile
into the release. `FirmowidWeb.Landing.Utilities.Guides` owns their front matter.
Set `published` to the intended live date; do not move dates to the merge day.
Update `llms.txt` in the same PR. Keep guide-only changes separate from code so they
can use the short CI path.

### Code style

Follow the repository-organization skill for module and component placement.
Prefer pure Elixir modules over `.heex` templates when practical. Public functions
should have concise `@doc` and `@spec`.

Fix Sobelow findings. Use a narrow `# sobelow_skip` only for a justified false
positive, with a comment explaining why the concrete input and operation are safe;
never disable a rule through configuration.

### Runtime data and dependencies

Keep runtime data out of git and use temporary directories that are cleaned up.
Do not make `.gitignore` admit runtime data. Keep dependencies inside the repository
and reproducible; do not install them globally.

Before using a library API, check the installed version in `mix.lock` and read its
documentation or source in `deps/`. Check whether an installed dependency already
provides a client or helper before writing one. Cite the documentation or source
when reporting library behavior.

## Usage rules

These links are generated from the installed dependency versions.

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

---
name: dependency-updates
description: Update Firmowid's dependencies - Hex, npm, Cargo, images, GitHub Actions, nixpkgs - and take the change to production. Use when the dependency automation starts a run, when asked to bump a package, and when a dependency has a security advisory.
---

# Dependency updates

An automation on the coordinator exports `main` every half hour, runs
`scripts/deps_update.py` on the export, and starts a run of this skill when
something is due. There is no dependency audit in CI: an advisory reaches
`main` as an update from here, and one without a release that fixes it goes to
the automation's session.

## The rules

- A release must be **7 days** old before we take it. This holds for every
  package in a lockfile, also transitive ones, for images, actions and nixpkgs.
- A release that fixes an advisory in a version we use needs only **6 hours**.
  Packages it brings along wait the 7 days unless it cannot be installed
  without them. List each exception with its advisory in the pull request.
- Going back from a git dependency to Hex needs 1 day.
- No new git dependencies, no `--force`, no `--legacy-peer-deps`, and always
  `--ignore-scripts` with npm.
- One dependency pull request at a time, on a branch `deps/<date>-<hour><minute>`.
  The automation starts nothing while one is open.

The script applies these rules: Hex, npm and Cargo resolve the versions, so
what another package blocks does not appear. Do not pick versions by hand.

## A run

1. **Start clean.** `git status --short` must be empty; otherwise those are
   someone else's changes: leave them, tell the session named in your prompt and
   end the run. Then `git fetch origin && git switch -c deps/<date>-<hour><minute> origin/main`.
2. **Update.** In a sandbox on the coordinator `gh` is signed in only through
   `~/.local/bin`, so put that first:

   ```bash
   devenv shell -- bash -c 'PATH=$HOME/.local/bin:$PATH python3 scripts/deps_update.py . > /tmp/deps.json'
   jq 'del(.changes)' /tmp/deps.json
   jq -r '.changes[] | select(.direct) | "\(.kind) \(.name) \(.from) -> \(.to)"' /tmp/deps.json
   jq '.changes | length' /tmp/deps.json   # with the transitive ones
   ```

   - `problems` not empty (a new install script, another registry, a release
     younger than the cooldown, a changed git dependency): hand over, do not merge.
   - `waiting` names what was left as it was (Hex or an npm directory), because an
     update there would bring a release that is too young. It comes back by itself.
   - The script failed, or 0 changes: `git restore .`, then step 8.
   - npm sometimes moves packages inside a `package-lock.json` without changing a
     version. Commit that with the rest, or it comes back in every run.
3. **Read the changelogs** of new minor and major versions of direct
   dependencies, and check with `rg` whether we use what changed.
4. **Check**, inside `devenv shell`, one heavy command at a time:
   - `wt hook pre-start --yes`: installs the new packages and starts the application
     with its database;
   - `mix compile --warnings-as-errors`, `mix assets.build`;
   - `mix check`: tests that fail under load and pass with
     `mix test --failed` are fine;
   - when `raycast/` changed: `npm ci --ignore-scripts`, `npm run check` and
     `npx ray build -o /tmp/ray` there;
   - when `e2e/` changed: `npm ci --ignore-scripts` and `npx e2e list` there;
   - when Hex or `assets/` changed: `mix dev.down` and `mix dev.up`, so that the
     application runs the new packages. Then run `scripts/deps_smoke.py`; its
     header has the command, which also brings a browser. It opens the main views
     and fails on their errors. Look at its screenshots too, with the `read` tool.
5. **Commit and open the pull request.** `fix(deps): …` when `fixes` is not empty,
   otherwise `chore(deps): …`. No line of the message is longer than 100
   characters. The description lists the direct changes, majors, exceptions from
   the cooldown with their advisories, and the checks you ran. A pull request
   that changes only versions needs no model review; with code changes it does.
6. **Merge** once CI is green (`pr_watch` wakes you):
   - `gh pr merge <number> --rebase --match-head-commit <sha>`;
   - when it fixes an advisory, it goes to the front of the merge queue instead:

     ```bash
     gh api graphql -F id="$(gh pr view <number> --json id -q .id)" -f sha=<sha> -f query='
       mutation($id: ID!, $sha: GitObjectID!) {
         enqueuePullRequest(input: {pullRequestId: $id, expectedHeadOid: $sha, jump: true}) {
           mergeQueueEntry { position }
         }
       }'
     ```

     The position in the answer can be the old one; after half a minute the queue
     shows the pull request first.
7. **Verify the deploy** with the deploy-check skill. Close Dependabot pull
   requests the merge made pointless, with a comment.
8. **Leave the checkout** on `git switch --detach origin/main`, clean, with
   `mix dev.down` done and nothing left in the stash. The local branch can stay.
   The automation reads a checked-out branch or uncommitted changes here as a run
   in progress.

## When an update does not work

- **It breaks us and needs more than a small change:** keep the old version and
  say why next to the pin: an exact `"== x.y.z"` in `mix.exs`, or `HELD_NPM` or
  `HELD_IMAGES` in the script. That goes into the same pull request. Without it
  the automation proposes the update again. For anything else, such as an action
  or a crate, hand over.
- **You do not understand a failure after two attempts, or a rule above stops
  you:** hand over. Commit what this run changed, push the branch without a pull
  request, do step 8 but keep the pushed branch, and send the session named in your prompt
  (`session_send`) the branch, the package and the exact error.

## What the script only reports

These are under `manual` and need more than a changed version:

- **nixpkgs** carries Erlang, Elixir, Node.js and Rust. Lock the reported revision,
  not the newest one:
  `devenv update nixpkgs --override-input nixpkgs github:NixOS/nixpkgs/<revision>`,
  then make sure that only `locked` changed in `devenv.lock`: `original` stays
  `ref: nixos-unstable`, or the next `devenv shell` locks again. Then bring in line
  `.tool-versions`, the builder and Rust images in `deployment/Containerfile.app`
  and `rust-version` in `native/script/Cargo.toml`. The CI job "Lint commits,
  versions and secrets" compares only Elixir, Erlang and Hex; compare Node.js and
  Rust yourself with `node --version` and `rustc --version` in `devenv shell`.
- **hexpm/elixir**, the builder image, for a new Alpine: move the `alpine` runner
  image in the same file to the same version.
- **ParadeDB:** production's database is upgraded first, by a person's decision;
  only then the image in `local/compose.yml`.

## The sobelow fork

`mix.exs` pins our fork of sobelow by commit, and no scanner looks into git
dependencies. The decision is recorded: do not update it unless sobelow gets an
advisory or upstream fixes a security problem.

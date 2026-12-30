---
name: dependency-updates
description: Update Firmowid's dependencies - Hex, npm, Cargo, images, GitHub Actions, nixpkgs, ParadeDB and pinned tools - and take the change to production. Use when the dependency automation starts a run, and when asked to bump a package. For a security advisory use vulnerability-response.
---

# Dependency updates

An automation on the coordinator exports `main` every half hour, runs
`scripts/deps_update.py` on the export, and starts a run of this skill when
something is due. There is no dependency audit in CI: another automation watches
for advisories, and the vulnerability-response skill says what to do with one. A
fix that is not urgent reaches `main` as an update from here.

## The rules

- A release must be **7 days** old before we take it. This holds for every
  package in a lockfile, also transitive ones, for images, actions and nixpkgs.
- A release that fixes an advisory waits the 7 days too: whoever takes over a
  package can call a release an urgent fix. Only the vulnerability-response
  skill takes one earlier, after a review of its code.
- Going back from a git dependency to Hex needs 1 day.
- No new git dependencies, no `--force`, no `--legacy-peer-deps`, and always
  `--ignore-scripts` with npm.
- No npm package runs its install script. A new one stands under `problems` in the
  script's report; hand it over. A plain `npm ci`, as in the application image, fails
  on it (`strict-allow-scripts` in `.npmrc`) until its code is read and the package is
  in `allowScripts` in `package.json`: as `false` when the build works without the
  script, otherwise as `"name@version": true`.
- One dependency pull request at a time, on a branch `deps/<date>-<hour><minute>`.
  The automation starts nothing while one is open.

The script applies these rules: Hex, npm and Cargo resolve the versions, so
what another package blocks does not appear. Do not pick versions by hand.

It covers every version we pin: the lockfiles, images, actions, and versions
written into other files (commitlint, mcp-remote, Hex itself, tunnel-client).
When you pin a version in a new place, add it to the script in the same change.
One pin is moved by hand: our own `av-secret-service` action in the deploy.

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
     update there would bring a release that is too young, and advisories whose fix is
     not 7 days old yet. It comes back by itself.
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
   characters. The description lists the direct changes, majors, the advisories
   fixed, and the checks you ran. A pull request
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

These are under `manual` and need more than a changed version. The automation
starts a run for each, one at a time. Do the steps of "A run", with the item
below in place of the script in step 2, on a branch `deps/<kind>-<version>`. One
that also changes code gets a review with `sol-loop`.

- **nixpkgs** carries Erlang, Elixir, Node.js and Rust. Lock the reported revision,
  not the newest one, on a copy:

  ```bash
  i=nixpkgs url="github:NixOS/nixpkgs/<revision>"
  t=$(mktemp -d) && cp devenv.nix devenv.yaml devenv.lock beam-packages.nix "$t" &&
    (cd "$t" && devenv update $i --override-input $i "$url") &&
    jq -e --arg i $i --slurpfile old devenv.lock '.nodes[$i].original = $old[0].nodes[$i].original' \
      "$t/devenv.lock" > .devenv/new.lock &&
    mv .devenv/new.lock devenv.lock && git diff devenv.lock
  ```

  The override also writes the revision into `original`, and any `devenv` command that
  reads such a lock, also one of another process, replaces it with the newest revision, of
  any age. So never run the override in the checkout, and check that only `locked`
  changed, to the reported revision, now and again after the first `devenv shell`. If it
  moved to another one, stop using `devenv` there and hand over. Then bring in line
  `.tool-versions`, the builder and Rust images in `deployment/Containerfile.app`
  and `rust-version` in `native/script/Cargo.toml`. The CI job "Lint commits,
  versions and secrets" compares only Elixir, Erlang, Hex and the Alpine releases of the
  builder and runner images, which move together; compare Node.js and Rust yourself
  with `node --version` and `rustc --version` in `devenv shell`, and the image in
  `.github/actions/secret-scan` with `betterleaks version`: it needs the same version,
  by digest from `ghcr.io/betterleaks/betterleaks`.
- **devenv:** the same commands and checks of `devenv.lock`, with
  `i=devenv url="github:cachix/devenv/<revision>?dir=src/modules"`. The other versions
  named under nixpkgs stay. Then `devenv shell -- mix check`.
- **hexpm/elixir**, the builder image, for a new Alpine: move the `alpine` runner
  image in the same file to the same version.
- **impeccable:** the steps are in README.md, under "Impeccable (skill UI)". Take
  the skill release that belongs to a version old enough, and run its `npm install`
  with `--ignore-scripts`.
- **google-fonts:** move `GOOGLE_FONTS_COMMIT` in `deployment/Containerfile.gotenberg`
  and recompute the SHA-256 sums from the files at that commit. When no sum
  changes, still move the commit. When one does, render an invoice PDF before and
  after with the locally built image and compare them.
- **accent-cli:** move `rev`, `version`, `hash` and `npmDepsHash` in `devenv.nix`.
- **crate …:** a version that `native/script/Cargo.toml` does not allow. Change the
  requirement there, then `cargo update -p <crate> --precise <version>` (never a bare
  `cargo update`: it takes releases of any age) and the tests of the assistant's
  scripts. Every version it adds to `Cargo.lock` must be 7 days old.
- **paradedb/paradedb:** see below.

## ParadeDB

Production's database is upgraded at night, between 2:00 and about 3:00 in
Poland, with a fresh backup and a copy of the volume; the decision to do this
for every version is recorded. A session with access to production does it. You
prepare the upgrade and finish the pull request. Only the `-pg18` tags fit: a tag
without it is another major version of PostgreSQL.

1. Create the branch `paradedb/<version>`, not `deps/…`, which would stop the other
   updates until the night.
2. Read the release notes of every version in between. Then `mix dev.up` and
   `NEW=docker.io/paradedb/paradedb:<version>-pg18@sha256:<digest> scripts/paradedb_rehearsal.sh`.
   The digest is in
   `curl -s https://hub.docker.com/v2/repositories/paradedb/paradedb/tags/<version>-pg18 | jq -r .digest`.
   Anything but `PASSED`: hand over, also when it says that a REINDEX is needed.
3. Set the image with its digest in `local/compose.yml` and open the pull request
   with the label `merge scheduled`; its description opens with the night, the
   reason and that this run merges it. CI then runs all tests on the new version and
   repeats the rehearsal ("ParadeDB upgrade on old data"). That check is not a required
   one: do not merge while it is red. The same holds for a pull request from Dependabot,
   which moves only the pin and never production's database: leave it for this procedure.
4. When CI is green, the rehearsal included, send the session for the
   database named in your prompt (`session_send` with `awaitReply`): the version, the
   digest, the version you started from, the output of the rehearsal, whether a
   REINDEX is needed and the pull request. The version may reach its 7 days only
   by 2:05 of that night; say so then. An order sent after 20:00 is for the night
   after the coming one: name the night in it. The session upgrades at most once a calendar
   week and starts between 2:05 and 3:05, or puts it off by a night. Leave the
   checkout as in step 8 of a run and end your turn; its report wakes you.
5. While such a pull request is open, the deploy job refuses to start between 1:30
   and 5:00, because it would start the application during the upgrade. Merging the
   pull request deploys what was held. When the upgrade was put off or undone, create
   an automation for 5:15 that reruns the held job of the newest commit on `main`.
6. After a successful upgrade check `/health` and Sentry, and Sentry again after 30
   minutes. Then remove the label, merge and verify the deploy. When it was put off, change the date in the description. When it was
   undone, close the pull request, which would hold deploys every night, and hand
   over with the report.

## The sobelow fork

`mix.exs` pins our fork of sobelow by commit, and no scanner looks into git
dependencies. The decision is recorded: do not update it unless sobelow gets an
advisory or upstream fixes a security problem.

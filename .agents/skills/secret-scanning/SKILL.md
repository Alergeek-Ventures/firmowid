---
name: secret-scanning
description: Use when adding or moving credential-like literals (passwords, tokens, DSNs, database URLs, keys) in code, tests, fixtures, seeds or config, or when the Betterleaks CI job fails.
---

# Secret scanning

- CI scans the commits a pull request adds with Betterleaks (job "Lint commits,
  versions and secrets") and every pushed branch and tag on its own
  (`.github/workflows/secret-scan.yml`). Both name the rule, file, line and commit
  of a finding.
- After a push, check the "Secret scan" run of your commit. It is not a required
  check, so a failure does not stop a merge and is easy to miss.

  ```bash
  gh run list --workflow secret-scan.yml --commit "$(git rev-parse HEAD)"
  ```

  A list still empty a minute after the push does not mean "no failure": this scan
  did not run, because the branch does not have the workflow yet. Rebase it onto main.

- Run the two scans of CI locally before pushing a change that adds or moves
  credential-like literals. `betterleaks` and `jq` come from the devenv shell. This
  is an approximation: CI takes the policy from main, this one from your checkout.
  Every line that `jq` prints is a finding; the exit status means nothing. Without
  such a line, the change is clean only if both scans logged "no leaks found".

  ```bash
  report=$(mktemp --suffix=.json)
  for text in "" "--text "; do
    betterleaks git . --log-opts="--diff-merges=remerge ${text}origin/main..HEAD" --config .betterleaks.toml --report-path "$report" --ignore-gitleaks-allow --validation=false --redact --no-banner --no-color || true
    jq -r '.[] | "\(.RuleID) in \(.File) line \(.StartLine), commit \(.Commit)"' "$report"
  done
  ```

- Every commit of the branch counts: a later commit that removes the literal does
  not clear the finding. Rewrite the branch, and revoke a real secret first,
  because the repository is public.
- A real secret must not be committed. Move it to Infisical (see the
  `infisical-secrets` skill) instead of suppressing the finding.
- For a reviewed false positive (test fixtures, seed passwords, local
  development defaults), first try a value the scanner does not take for a
  credential, or generate it at run time. Otherwise add a narrow rule to
  `.betterleaks.toml` that matches both the file and the exact value, with a
  comment saying why the value is not a credential, and merge it in a pull request
  of its own first: CI takes the policy from main, so a change cannot silence its
  own finding. A `commit:path:rule:line` line in `.betterleaksignore` works only
  for commits already on main, because merging gives a commit a new SHA.
- Never disable a rule or ignore a whole path.

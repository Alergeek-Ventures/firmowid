#!/usr/bin/env bash
# usage: data.sh
# Checks of ./app that need a database and the compiled application, and that no other job runs:
# resources without their migration or snapshot, and the seeds every development environment and
# agent sandbox starts from, twice (the second run must find the first one's rows).
# Exit status and the step output "verdict": 0 pass, 1 fail, 3 infra.
set -uo pipefail
out="$GITHUB_WORKSPACE/out"
mkdir -p "$out"
cd "$GITHUB_WORKSPACE/app" || exit 3

if ! timeout 600 mix ash.setup > "$out/setup.log" 2>&1; then
  tail -n 30 "$out/setup.log"
  echo "verdict=infra" >> "$GITHUB_OUTPUT"
  echo "::error::mix ash.setup failed, so no check ran"
  exit 3
fi

failed=0
: > "$out/excerpt.txt"
check() { # label, command...
  local label=$1 code
  shift
  "$@" > "$out/$label.log" 2>&1
  code=$?
  echo "$label: exit $code" | tee -a "$out/excerpt.txt"
  if [ "$code" != 0 ]; then
    failed=1
    tail -n 12 "$out/$label.log" | tee -a "$out/excerpt.txt"
  fi
}
check ash-codegen-check timeout 300 mix ash.codegen --check
check seeds timeout 600 mix run priv/repo/seeds.exs
check seeds-again timeout 300 mix run priv/repo/seeds.exs
cat "$out/excerpt.txt" >> "$GITHUB_STEP_SUMMARY"

if [ "$failed" = 1 ]; then
  echo "verdict=fail" >> "$GITHUB_OUTPUT"
  exit 1
fi
echo "verdict=pass" >> "$GITHUB_OUTPUT"

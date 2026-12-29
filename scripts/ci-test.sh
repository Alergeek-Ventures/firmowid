#!/usr/bin/env bash
# Runs the given test command (mix coveralls.lcov, or mix test with paths) for CI. When it fails only
# because a few tests missed a deadline, which happens on an overloaded runner, those tests run once
# more, alone and in a new VM on a new database, and their result decides. Every test that passed only
# then is written to $RUNNER_TEMP/flaky-tests.jsonl, the job summary and a warning annotation.
#
# A failed assertion is never tried again: a race in the product shows only while other tests run
# beside it, so passing alone proves nothing about it. A race or a leak that shows only as a missed
# deadline is tried again: it does not fail the job, and the record is all that is left of it.
set -euo pipefail

# The longest SQL text one query may have, in bytes. Firmowid.TestQueries says why the length matters.
max_sql_bytes=150000
# GitHub shows ten warnings of a step. More failures than that are a broken change or runner.
max_failures=10
# Leaves the job time to upload its logs when a slow first run used most of its limit.
retry_limit=480

first="$RUNNER_TEMP/tests-first.jsonl"
retry="$RUNNER_TEMP/tests-retry.jsonl"
ledger="$RUNNER_TEMP/flaky-tests.jsonl"
rm -f "$first" "$retry" "$ledger"
formatters=(--formatter ExUnit.CLIFormatter --formatter Firmowid.TestReport)

# The exit status alone does not say that every test ran and passed: a killed test module only loses
# its tests, and a stopped VM exits with 0, also after a failed test.
believable() { # report, exit status
  if ! { [ -s "$1" ] && tail -n 1 "$1" | jq -e '.type == "end" and .unfinished_modules == 0' > /dev/null; }; then
    echo "::error::The test run ended before every test had run."
    return 1
  fi
  if [ "$2" -eq 0 ] && ! jq -es '
    all(.[]; .type != "failed_module" and (.result | IN("failed", "invalid") | not))' "$1" > /dev/null; then
    echo "::error::Tests failed, but the run exited with 0."
    return 1
  fi
}

short_queries() { # report
  local too_long
  too_long=$(jq -r --argjson max "$max_sql_bytes" '
    select(.type == "test" and .longest_sql_bytes > $max)
    | "::error file=\(.file),line=\(.line),title=Query too long::\(.test) issued a query of \(.longest_sql_bytes) bytes of SQL, more than \($max)."' "$1") || return 1
  [ -n "$too_long" ] || return 0
  echo "$too_long"
  echo "Ash writes a calculation out in every place that uses it, so one built on others, or used several"
  echo "times in one expression, multiplies the text and the time it takes to build. Compute the value once:"
  echo "in an aggregate, or in a calculation that others reference a single time. SalesInvoice's"
  echo "effective_gross_value and latest_correction_gross_value are examples."
  return 1
}

status=0
TEST_REPORT="$first" "$@" "${formatters[@]}" || status=$?
first_seconds=$SECONDS

believable "$first" "$status" || exit 1
short_queries "$first" || exit 1

# 2 is ExUnit's status for failed tests.
[ "$status" -eq 2 ] || exit "$status"

refusal=$(jq -rs --argjson max "$max_failures" '
  map(select(.result | IN("failed", "invalid"))) as $failed
  | if any(.[]; .type == "failed_module") then "a whole test module failed"
    elif ($failed | length) == 0 then "no failed test was reported"
    elif ($failed | length) > $max then "\($failed | length) tests failed, more than \($max)"
    elif any($failed[]; .cause == "other" or .result == "invalid") then "a test failed for a reason other than a deadline"
    else empty end' "$first")
if [ -n "$refusal" ]; then
  echo "No second try: $refusal."
  exit "$status"
fi

echo "Only deadlines were missed. Running the failed tests again, one at a time."
mapfile -t files < <(jq -r 'select(.result == "failed") | .file' "$first" | sort -u)
retry_status=0
TEST_REPORT="$retry" timeout --kill-after=30 "$retry_limit" \
  mix test --failed --max-cases 1 "${formatters[@]}" "${files[@]}" || retry_status=$?
retry_seconds=$((SECONDS - first_seconds))
believable "$retry" "$retry_status" || exit "$status"
short_queries "$retry" || exit 1

# --failed exits with 0 when it finds nothing to run, so each failed test must be seen passing.
recovered=$(jq -cn --slurpfile first "$first" --slurpfile retry "$retry" '
  ($retry | map(select(.result == "passed") | {key: "\(.module) \(.test)", value: .}) | from_entries) as $passed
  | $first[] | select(.result == "failed") | $passed["\(.module) \(.test)"] as $second | select($second)
  | {module, test, file, line, cause, retry_ms: $second.ms}')
failed_count=$(jq -s 'map(select(.result == "failed")) | length' "$first")
recovered_count=$(jq -s length <<< "$recovered")
[ "$recovered_count" -gt 0 ] || exit "$status"
verdict=failed
if [ "$retry_status" -eq 0 ] && [ "$recovered_count" -eq "$failed_count" ]; then
  verdict=passed
fi

jq -c --arg verdict "$verdict" --argjson first_seconds "$first_seconds" \
  --argjson retry_seconds "$retry_seconds" --slurpfile run <(head -n 1 "$first") '
  {version: 1, at: (now | todate)} + . + {
    verdict: $verdict, first_seconds: $first_seconds, retry_seconds: $retry_seconds,
    seed: $run[0].seed, schedulers: $run[0].schedulers,
    event: env.GITHUB_EVENT_NAME, ref: env.GITHUB_REF, sha: env.GITHUB_SHA,
    run_id: env.GITHUB_RUN_ID, run_attempt: env.GITHUB_RUN_ATTEMPT,
    runner: env.RUNNER_NAME, arch: env.RUNNER_ARCH}' <<< "$recovered" > "$ledger.tmp"
# A job cancelled while the ledger is written must not upload half of it.
mv "$ledger.tmp" "$ledger"
jq -r '"::warning file=\(.file),line=\(.line),title=Passed only on the second try::\(.test) (\(.cause))"' "$ledger"
{
  echo "### $recovered_count of $failed_count failed tests passed on the second try"
  echo
  echo "The first run took $first_seconds s, the second try $retry_seconds s."
  echo
  echo "| Test | Missed deadline | Second try, ms |"
  echo "| --- | --- | --- |"
  jq -r '"| `\(.file):\(.line)` | \(.cause) | \(.retry_ms) |"' "$ledger"
} >> "$GITHUB_STEP_SUMMARY"

[ "$verdict" = passed ] || exit "$status"

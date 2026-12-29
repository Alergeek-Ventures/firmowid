#!/usr/bin/env bash
# Adds to the job summary how many database queries each test of a pull request issued, against main.
# A page that got slower usually issues more queries, or longer ones (Firmowid.TestQueries says why), and
# nothing else in CI shows it. The report only informs: the job that runs this is not required, and more
# queries never fail it. A single query that is far too long fails scripts/ci-test.sh.
#
# Usage: ci-query-report.sh <tests-first.jsonl of this run> <commit the tests ran on>
#
# The counts come from Firmowid.TestReport. Main's are those of its merge queue runs, which tested the
# very commits that are on main. The queue merges several commits at once and tests the last one, so
# when the commit the branch started from has no counts, the nearest one before it that has stands in.
#
# The same code gives most tests the same count every time. About one in forty, on pages that load
# their parts in async tasks, varies: by up to 18% between four CI runs. A change counts as more or
# fewer queries only beyond 3 queries and 25%; smaller ones are folded below.
set -euo pipefail

report=$1
head_sha=$2
# GitHub shows at most 1 MiB of a summary, and nobody reads more rows than this.
max_rows=50

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
repo="repos/$GITHUB_REPOSITORY"

usable() { # a run that got to its end and counted queries
  jq -es 'last.type == "end" and any(.[]; .queries != null)' "$1" > /dev/null
}

if ! usable "$report"; then
  echo "::error::$report has no query counts."
  exit 1
fi

branch_point=$(gh api "$repo/compare/main...$head_sha" --jq .merge_base_commit.sha)
gh api "$repo/commits?sha=$branch_point&per_page=100" --jq '.[].sha' > "$work/commits"
gh api --paginate "$repo/actions/artifacts?name=test-report&per_page=100" \
  --jq '.artifacts[] | select(.expired | not) | "\(.workflow_run.head_sha) \(.workflow_run.id)"' > "$work/runs"

# Lines of "commit run distance", nearest first; the artifacts are listed newest first.
awk 'NR == FNR { if (!($1 in run)) run[$1] = $2; next }
  $1 in run && ++found <= 10 { print $1, run[$1], FNR - 1 }' "$work/runs" "$work/commits" > "$work/candidates"

base=""
while read -r sha run distance; do
  if gh run download "$run" --repo "$GITHUB_REPOSITORY" --name test-report --dir "$work/$sha" < /dev/null &&
    usable "$work/$sha/tests-first.jsonl"; then
    base="$work/$sha/tests-first.jsonl"
    break
  fi
done < "$work/candidates"

{
  echo "### Database queries per test, against main"
  echo
  if [ -z "$base" ]; then
    echo "No recent commit of main before $branch_point has query counts, so there is nothing to compare with."
    exit 0
  fi
  jq -rn --slurpfile base "$base" --slurpfile here "$report" --argjson max "$max_rows" \
    --arg sha "$sha" --argjson distance "$distance" '
    # A failed test stops halfway, so its count says nothing.
    def counts: map(select(.queries != null and .result == "passed") | {key: "\(.module) \(.test)", value: .})
      | from_entries;
    def total: map(.queries) | add // 0;
    def signed: if . > 0 then "+\(.)" else tostring end;
    def change: .queries - .main;
    def table($title): if length == 0 then empty else
        "", "<details\(if $title.open then " open" else "" end)><summary>\($title.text) (\(length))</summary>", "",
        "| Test | Main | Here | Change |", "| --- | ---: | ---: | ---: |",
        (.[:$max][] | "| \(.test | gsub("(?<mark>[|<>`*_\\[\\]\\\\])"; "\\\(.mark)")) <br> `\(.file):\(.line)` | \(.main // "") | \(.queries) | \(if .main then change | signed else "new" end) |"),
        (if length > $max then "", "And \(length - $max) more." else empty end),
        "", "</details>"
      end;
    def beyond_noise: (change | fabs) > ([3, .main * 0.25] | max);
    def kilobytes: . / 1000 | round;

    ($base | counts) as $main | ($here | counts) as $now
    | [$now | to_entries[] | select($main[.key]) | .value + {main: $main[.key].queries}] as $both
    | [$now | to_entries[] | select($main[.key] | not) | .value] as $new
    # The same tables over kilobytes of SQL text. Reports of main from before it was measured have none.
    | [$now | to_entries[] | select($main[.key].sql_bytes) | .value
        + {main: ($main[.key].sql_bytes | kilobytes), queries: (.value.sql_bytes | kilobytes)}] as $text
    | ($text | map(select(change > 100 and beyond_noise)) | sort_by(-change)) as $longer
    | ($both | map(select(change > 0 and beyond_noise)) | sort_by(-change)) as $more
    | ($both | map(select(change < 0 and beyond_noise)) | sort_by(change)) as $fewer
    | ($both | map(select(change != 0 and (beyond_noise | not))) | sort_by(-change)) as $small
    | "\($both | length) tests ran here and on main at \($sha)\(if $distance > 0 then
        ", \($distance) commits before this branch started; what those commits changed counts here too" else "" end):",
      "",
      "- **\($more | length)** issue more queries, \($fewer | length) fewer, and \($small | length) changed by no more than 3 queries or 25%.",
      "- All of them together: \($both | map(.main) | add // 0) on main, \($both | total) here.",
      (if $text == [] then empty else "- Their SQL text: \($text | map(.main) | add) kB on main, \($text | total) kB here; \($longer | length) tests issue over 25% and 100 kB more of it." end),
      "- New or renamed tests: \($new | length), with \($new | total) queries.",
      ($more | table({text: "More queries than on main", open: true})),
      ($longer | table({text: "Longer SQL text than on main, in kB", open: true})),
      ($fewer | table({text: "Fewer queries than on main"})),
      ($small | table({text: "Small changes, which can also be chance"})),
      ($new | sort_by(-.queries) | table({text: "New or renamed tests"})),
      "",
      "The count of every test is in the `test-report` artifact of this run. More queries fail nothing."
  '
} >> "$GITHUB_STEP_SUMMARY"

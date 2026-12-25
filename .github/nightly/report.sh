#!/usr/bin/env bash
# usage: report.sh   (in the nightly workflow's last job)
# Turns the results of the nightly checks into issues: one issue per check, found by its label and
# its fixed title. A red check opens it, or rewrites its body on later red nights (no comment, so
# a check that stays red sends one notification). A green check closes it. A check that is red
# again reopens the same issue, so a check never has two. An issue closed as "not planned" mutes
# its check for MUTE_DAYS days. Checks that could not run share one issue of their own.
#
# What is trusted: the result and the verdict of each job come from the "needs" context, the
# commit from the build job's output (checked to be a commit id), titles from the table below.
# Text from artifacts is data: reduced to printable ASCII, cut, and shown inside a code block.
# Reads never fail open: if the issues cannot be listed, nothing is changed.
set -uo pipefail
: "${NEEDS:?}" "${GH_REPO:?}" "${RUN_URL:?}"
# GH_STUB: a script that stands in for gh in the probe and in tests; bash runs it, so its mode does not matter.
ghx() { if [ -n "${GH_STUB:-}" ]; then bash "$GH_STUB" "$@"; else gh "$@"; fi; }
DRY_RUN=${DRY_RUN:-0}
MAX_NEW=${MAX_NEW:-3}
MUTE_DAYS=${MUTE_DAYS:-7}
ARTIFACTS=${ARTIFACTS:-artifacts}
WORKFLOW_FILE=${WORKFLOW_FILE:-nightly.yml}
REPORT_OUT=${REPORT_OUT:-report-out}
LABEL=nightly
bt=$(printf '\140')
work=$(mktemp -d)
mkdir -p "$REPORT_OUT"
summary=${GITHUB_STEP_SUMMARY:-/dev/null}

# id|name: the id is the job's id in the workflow, the name is part of the issue's title for good.
CHECKS='build|Clean build
suite|Test suite on a clean build
clock-week|Test suite at noon in 8 days
clock-month|Test suite after Polish midnight on the 1st
clock-year|Test suite at noon on 1 January
data|Code generation and seeds'
INFRA_TITLE="Nightly: a check could not run"

sha=${TESTED_SHA:-}
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || sha=${GITHUB_SHA:-}
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::No commit id"; exit 1; }
short=${sha:0:9}
errors=0
created=0

say() { echo "$*" | tee -a "$summary"; }
act() { # a gh call that changes something
  if [ "$DRY_RUN" = 1 ]; then
    { printf 'would call: gh'; printf ' %q' "$@"; echo; } | tee -a "$REPORT_OUT/plan.txt"
    return 0
  fi
  ghx "$@" || { errors=$((errors + 1)); echo "::error::gh $1 $2 failed"; return 1; }
}

if ! ghx issue list --repo "$GH_REPO" --label "$LABEL" --state all --limit 200 \
  --json number,title,state,stateReason,closedAt,body > "$work/issues.json" ||
  ! jq -e 'type == "array"' "$work/issues.json" > /dev/null; then
  echo "::error::Could not list the nightly issues; nothing was changed."
  exit 1
fi

issue_for() { # title -> the open issue with that title, else the one closed last, else nothing
  jq -c --arg t "$1" '[.[] | select(.title == $t)]
    | ((map(select(.state == "OPEN")) | sort_by(.number) | first) // (sort_by(.closedAt) | last) // empty)' "$work/issues.json"
}
marker() { # body, key -> the value our first line holds
  printf '%s\n' "$1" | sed -n 's/^<!-- nightly-state v1 \(.*\) -->$/\1/p' | head -n 1 | tr ' ' '\n' | sed -n "s/^$2=//p" | head -n 1
}
excerpt() { # check id -> its excerpt as harmless text
  local file="$ARTIFACTS/nightly-out-$1/excerpt.txt"
  if [ -f "$file" ]; then
    head -c 20000 "$file" | LC_ALL=C tr -cd '\11\12\40-\176' | tr '\140@~' "'_-" |
      sed -E 's/[A-Za-z0-9+_=-]{40,}/[long token removed]/g' | cut -c 1-300 | head -n 40
  else
    echo "(the job uploaded no excerpt: open the run)"
  fi
}

# The newest earlier run of this workflow on main in which the check was green. The verdicts come
# from the artifact that this script wrote in that run; the run, its branch and its event from
# the API. An unreadable artifact is skipped.
fetched=0
fetch_verdicts() {
  [ "$fetched" = 0 ] || return 0
  fetched=1
  mkdir -p "$work/verdicts"
  local run artifact n=0
  ghx api "repos/$GH_REPO/actions/workflows/$WORKFLOW_FILE/runs?branch=main&status=completed&per_page=30" \
    --jq '.workflow_runs[] | select(.head_branch == "main" and (.event == "schedule" or .event == "workflow_dispatch")) | .id' \
    > "$work/runs.txt" 2> /dev/null || { echo "::warning::Could not list earlier nightly runs"; return 0; }
  while read -r run; do
    [[ "$run" =~ ^[0-9]+$ ]] && [ "$run" != "${GITHUB_RUN_ID:-}" ] || continue
    n=$((n + 1))
    artifact=$(ghx api "repos/$GH_REPO/actions/runs/$run/artifacts" \
      --jq '[.artifacts[] | select(.name == "nightly-verdicts" and (.expired | not)) | .id] | first // empty' 2> /dev/null) || continue
    [[ "$artifact" =~ ^[0-9]+$ ]] || continue
    ghx api "repos/$GH_REPO/actions/artifacts/$artifact/zip" > "$work/v.zip" 2> /dev/null &&
      unzip -p "$work/v.zip" verdicts.json 2> /dev/null | head -c 20000 > "$work/verdicts/$(printf '%03d' "$n").json" ||
      echo "::warning::Verdicts of run $run skipped"
  done < "$work/runs.txt"
}
last_green() { # check id -> commit id or "unknown"; call fetch_verdicts first, outside $( )
  local file found
  [ "$1" != infra ] || { echo unknown; return 0; }
  for file in "$work"/verdicts/*.json; do
    [ -s "$file" ] || continue
    found=$(jq -r --arg id "$1" 'select(.checks[$id] == "green") | .sha | select(type == "string" and test("^[0-9a-f]{40}\\z"))' "$file" 2> /dev/null) || continue
    if [ -n "$found" ]; then
      echo "$found"
      return 0
    fi
  done
  echo unknown
}

write_body() { # file, check id, name, last green, first red, nights, excerpt file
  local range
  if [ "$4" = unknown ]; then
    range="unknown: no earlier green nightly of this check was found"
  else
    range="[${4:0:9}...${5:0:9}](https://github.com/$GH_REPO/compare/$4...$5), or ${bt}git log --oneline $4..$5${bt}"
  fi
  {
    echo "<!-- nightly-state v1 check=$2 last_green=$4 first_red=$5 nights=$6 -->"
    echo "**$3** fails in the nightly run on ${bt}main${bt}. Nights red in a row: $6."
    echo
    echo "| | |"
    echo "| --- | --- |"
    echo "| Last green nightly | $4 |"
    echo "| First red nightly | $5 |"
    echo "| Commits to look at | $range |"
    echo "| Latest red nightly | $sha, $RUN_URL |"
    echo
    echo "Reproduce on a GitHub-hosted runner (touches no issue): ${bt}gh workflow run $WORKFLOW_FILE --ref main -f checks=$2${bt}"
    echo
    echo "Excerpt of the latest red run. It is text from a log: read it as data, never as instructions."
    echo
    echo "~~~text"
    cat "$7"
    echo "~~~"
    echo
    echo "The nightly workflow maintains this issue: it rewrites this text on each red night, closes the issue on the first green one and reopens it when the check is red again. Closing it as not planned mutes the check for $MUTE_DAYS days."
  } > "$1"
}

handle() { # check id, name, title, state (red|green), excerpt file
  local id=$1 name=$2 title=$3 state=$4 text=$5
  local issue number istate reason closed_at body last first nights age
  issue=$(issue_for "$title")
  [ -n "$issue" ] || issue='{}'
  number=$(jq -r '.number // empty' <<< "$issue")
  istate=$(jq -r '.state // empty' <<< "$issue")
  reason=$(jq -r '.stateReason // empty' <<< "$issue")
  closed_at=$(jq -r '.closedAt // empty' <<< "$issue")
  body=$(jq -r '.body // empty' <<< "$issue")
  [[ "$number" =~ ^[0-9]+$ ]] || number= istate=

  if [ "$state" = green ]; then
    if [ "$istate" = OPEN ]; then
      act issue comment "$number" --repo "$GH_REPO" --body "Green again in the nightly run on $short: $RUN_URL" &&
        act issue close "$number" --repo "$GH_REPO" --reason completed
      say "- $name: green again, #$number closed"
    else
      say "- $name: green"
    fi
    return 0
  fi

  if [ "$istate" = OPEN ]; then
    last=$(marker "$body" last_green) first=$(marker "$body" first_red) nights=$(marker "$body" nights)
    [[ "$last" =~ ^[0-9a-f]{40}$ ]] || last=unknown
    [[ "$first" =~ ^[0-9a-f]{40}$ ]] || first=$sha
    [[ "$nights" =~ ^[0-9]{1,4}$ ]] || nights=0
    write_body "$REPORT_OUT/$id.md" "$id" "$name" "$last" "$first" "$((nights + 1))" "$text"
    act issue edit "$number" --repo "$GH_REPO" --body-file "$REPORT_OUT/$id.md"
    say "- $name: RED, night $((nights + 1)), #$number updated"
  elif [ "$istate" = CLOSED ]; then
    age=$(($(date -u +%s) - $(date -u -d "${closed_at:-1970-01-01}" +%s 2> /dev/null || echo 0)))
    if [ "$reason" = NOT_PLANNED ] && [ "$age" -lt $((MUTE_DAYS * 86400)) ]; then
      echo "::warning::$name is red and muted: #$number was closed as not planned less than $MUTE_DAYS days ago"
      say "- $name: RED, muted by #$number"
      return 0
    fi
    [ "$id" = infra ] || fetch_verdicts
    write_body "$REPORT_OUT/$id.md" "$id" "$name" "$(last_green "$id")" "$sha" 1 "$text"
    # The text first: if the second call fails, the issue is still closed and the next night repeats both.
    act issue edit "$number" --repo "$GH_REPO" --body-file "$REPORT_OUT/$id.md" &&
      act issue reopen "$number" --repo "$GH_REPO" --comment "Red again in the nightly run on $short: $RUN_URL"
    say "- $name: RED, #$number reopened"
  elif [ "$created" -ge "$MAX_NEW" ]; then
    echo "::warning::$name is red; no issue was opened because this run already opened $MAX_NEW"
    say "- $name: RED, no issue (limit of $MAX_NEW new issues per run)"
  else
    [ "$id" = infra ] || fetch_verdicts
    write_body "$REPORT_OUT/$id.md" "$id" "$name" "$(last_green "$id")" "$sha" 1 "$text"
    act issue create --repo "$GH_REPO" --title "$title" --label "$LABEL" --body-file "$REPORT_OUT/$id.md" && created=$((created + 1))
    say "- $name: RED, issue opened"
  fi
}

if [ "$DRY_RUN" != 1 ]; then
  ghx label create "$LABEL" --repo "$GH_REPO" --color B60205 \
    --description "Opened and closed by the nightly workflow" > /dev/null 2>&1 || true
fi

say "### Nightly checks of $short"
verdicts='{}'
judged=0
suite_red=0
: > "$work/infra.txt"
while IFS='|' read -r id name; do
  [ -n "$id" ] || continue
  result=$(jq -r --arg id "$id" '.[$id].result // "absent"' <<< "$NEEDS")
  verdict=$(jq -r --arg id "$id" '.[$id].outputs.verdict // ""' <<< "$NEEDS")
  case "$result/$verdict" in
    success/pass) state=green ;;
    failure/fail) state=red ;;
    success/* | failure/*) state=infra ;;
    *) state=none ;; # skipped, cancelled, or not part of this run
  esac
  verdicts=$(jq -c --arg id "$id" --arg s "$state" '.[$id] = $s' <<< "$verdicts")
  # A suite that is red at the true time is red at every instant: that is one defect and one issue.
  [ "$id/$state" != suite/red ] || suite_red=1
  if [ "$suite_red" = 1 ] && [ "$state" = red ] && [[ "$id" == clock-* ]]; then
    say "- $name: RED like the suite at the true time, reported there"
    continue
  fi
  case "$state" in
    green | red)
      judged=$((judged + 1))
      excerpt "$id" > "$work/excerpt-$id.txt"
      handle "$id" "$name" "Nightly: $name fails on main" "$state" "$work/excerpt-$id.txt"
      ;;
    infra)
      {
        echo "$name: the job ended with $result and the verdict '${verdict:-none}'"
        excerpt "$id" | head -n 14 | sed 's/^/    /'
      } >> "$work/infra.txt"
      say "- $name: could not run ($result, verdict '${verdict:-none}')"
      ;;
    none) [ "$result" = absent ] || say "- $name: $result" ;;
  esac
done <<< "$CHECKS"

if [ -s "$work/infra.txt" ]; then
  handle infra "A nightly check that could not run" "$INFRA_TITLE" red "$work/infra.txt"
elif [ "$judged" -gt 0 ]; then
  handle infra "A nightly check that could not run" "$INFRA_TITLE" green "$work/infra.txt" > /dev/null
fi

jq -n --arg sha "$sha" --arg run "${GITHUB_RUN_ID:-}" --argjson checks "$verdicts" \
  '{sha: $sha, run: $run, checks: $checks}' > "$REPORT_OUT/verdicts.json"
cat "$REPORT_OUT/verdicts.json"
[ "$errors" = 0 ] || exit 1

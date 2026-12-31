#!/usr/bin/env bash
# Turns a canary run into at most two issues, found by label and fixed title: one for a check that
# accepted its planted defect, one for plants that could not be judged. A repeated result rewrites
# the issue without a comment; a good run closes it. The verdicts come from the jobs' outputs; the text
# of the artifacts is data and is shown inside a code block.
set -euo pipefail
: "${VERDICTS:?}" "${GH_REPO:?}" "${RUN_URL:?}"
label=gate-canary
work=$(mktemp -d)

accepted=0 unjudged=0
for pair in $VERDICTS; do
  case "${pair#*=}" in
    pass) ;;
    fail) accepted=1 ;;
    *) unjudged=1 ;; # infra, or a job that ended before its verdict
  esac
done
find results -name excerpt.txt -exec cat {} + 2> /dev/null | head -c 20000 |
  LC_ALL=C tr -cd '\11\12\40-\176' | tr '\140@~' "'_-" | cut -c 1-200 | sort > "$work/lines" || true
# A group with an accepted plant reports "fail" even when another of its plants was not judged.
if grep -Evq '^accepted: ' "$work/lines"; then unjudged=1; fi

# If the issues cannot be listed, the script ends here and changes nothing.
gh issue list --label "$label" --state all --limit 100 --json number,title,state > "$work/issues.json"

settle() { # title, 1 when red, pattern of its lines, what to do about it
  local number state
  number=$(jq -r --arg t "$1" 'map(select(.title == $t)) | sort_by(.state != "OPEN", -.number) | .[0].number // empty' "$work/issues.json")
  state=$(jq -r --argjson n "${number:-0}" '.[] | select(.number == $n) | .state' "$work/issues.json")
  if [ "$2" = 0 ]; then
    if [ "$state" = OPEN ]; then
      gh issue close "$number" --reason completed --comment "Gone in $RUN_URL"
    fi
    return 0
  fi
  {
    echo "$4"
    echo
    echo "Run: $RUN_URL ($VERDICTS)"
    echo
    echo '~~~text'
    grep -E "$3" "$work/lines" || echo "(no list: a job ended before it wrote one, open the run)"
    echo '~~~'
    echo
    echo "The gate canary keeps this issue: it rewrites the text while the result stays and closes the issue on the first good run. The plants are in .github/canary/plants.json."
  } > "$work/body.md"
  if [ -z "$number" ]; then
    gh label create "$label" --color B60205 --description "Opened and closed by the gate canary" 2> /dev/null || true
    gh issue create --title "$1" --label "$label" --body-file "$work/body.md"
  else
    gh issue edit "$number" --body-file "$work/body.md"
    if [ "$state" != OPEN ]; then
      gh issue reopen "$number" --comment "Back in $RUN_URL"
    fi
  fi
}

# A run that judged only a part must not close the issue: the check may still be broken.
if [ "$accepted" = 1 ] || [ "$unjudged" = 0 ]; then
  settle "Gate canary: a check accepted a planted defect" "$accepted" '^accepted: ' \
    "The CI steps below passed although the defect they exist for was planted. Until this is fixed, their green says nothing."
fi
settle "Gate canary: plants that could not be judged" "$unjudged" '^(refuses-clean|other-reason|unjudged|unplanted): ' \
  "These plants prove nothing now: the step is red on a clean main, failed for another reason, was renamed, or has no plant."

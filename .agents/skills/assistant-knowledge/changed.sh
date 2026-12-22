#!/usr/bin/env bash
# Lists what a range of commits may have made wrong in the assistant's knowledge files.
#
#   .agents/skills/assistant-knowledge/changed.sh BASE [HEAD]
#
# For each file in priv/assistant/skills: the changed code its `sources` name. Then the
# changed application code that no file names, and the quoted interface texts („…”) found
# neither in the Polish translations nor in the code.
set -euo pipefail

base=$1
head=${2:-HEAD}
cd "$(git rev-parse --show-toplevel)"

po=priv/gettext/pl/LC_MESSAGES/default.po
if [ ! -f "$po" ]; then
  echo "$po is missing: export the translations first (see SKILL.md)" >&2
  exit 1
fi

sources() { awk '/^---$/ { n++; next } n == 1 && /^  - / { print $2 }' "$1"; }
changed() { git diff --name-only "$base" "$head" -- "$@"; }

all=()
for file in priv/assistant/skills/*.md; do
  mapfile -t paths < <(sources "$file")
  all+=("${paths[@]}")
  echo "## $file"
  changed "${paths[@]}"
done

echo "## no file names"
changed lib ':!*_test.exs' ':!lib/mix' ':!lib/firmowid_web/landing' ':!lib/firmowid_web/development' "${all[@]/#/:!}"

echo "## texts not found"
# A long text is split over several lines of the PO file.
texts=$(mktemp)
trap 'rm -f "$texts"' EXIT
sed -z 's/"\n"//g' "$po" > "$texts"
for file in priv/assistant/skills/*.md; do
  { grep -oP '„\K[^”]+' "$file" || true; } | sort -u | while read -r text; do
    grep -qiF -- "${text%…}" "$texts" || grep -rqiF --include='*.ex' -- "${text%…}" lib ||
      echo "$file: $text"
  done
done

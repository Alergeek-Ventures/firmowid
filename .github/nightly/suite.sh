#!/usr/bin/env bash
# usage: suite.sh <slot>
# Runs the whole test suite of ./app and writes the nightly report's files to ./out.
# Slots: now (the machine's own time), week-ahead (noon UTC in 8 days), month-start (00:20 in
# Poland on the 1st of next month, while the UTC date is still in the old month), new-year (noon
# UTC on the coming 1 January), or a UTC instant such as 2027-06-30T22:20:00Z.
# For a coming instant the clock of the whole machine is moved, which is why this runs only on a
# GitHub-hosted machine that nobody shares. GitHub's runner compares the wall clock with the end
# of its lock on the job, so its processes are stopped while the clock is wrong; they read no
# output then, so everything goes to files.
# Exit status and the step output "verdict": 0 pass, 1 fail (the suite is red), 3 infra (the
# check could not run).
set -uo pipefail
slot=${1:?usage: suite.sh <slot>}
out="$GITHUB_WORKSPACE/out"
mkdir -p "$out"
cd "$GITHUB_WORKSPACE/app" || exit 3
window=${WINDOW:-520}       # seconds; the suite takes 215 to 330 on a hosted runner
min_tests=${MIN_TESTS:-1500} # a run that passes with fewer tests did not run the suite
log="$out/suite.log"

finish() { # verdict, message
  echo "verdict=$1" >> "$GITHUB_OUTPUT"
  echo "$2" >> "$GITHUB_STEP_SUMMARY"
  case "$1" in
    pass) echo "$2"; exit 0 ;;
    fail) echo "::error::$2"; exit 1 ;;
    *) echo "::error::$2"; exit 3 ;;
  esac
}

instant=$(python3 - "$slot" << 'PYTHON'
import sys
from datetime import datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

slot = sys.argv[1]
today = datetime.now(timezone.utc).date()
if slot == "now":
    sys.exit(0)
if slot == "week-ahead":
    moment = datetime.combine(today + timedelta(days=8), time(12), timezone.utc)
elif slot == "month-start":
    first = (today.replace(day=1) + timedelta(days=32)).replace(day=1)
    moment = datetime.combine(first, time(0, 20), ZoneInfo("Europe/Warsaw"))
elif slot == "new-year":
    moment = datetime(today.year + 1, 1, 1, 12, tzinfo=timezone.utc)
else:
    moment = datetime.fromisoformat(slot.replace("Z", "+00:00"))
print(moment.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
PYTHON
) || finish infra "Unknown slot: $slot"

uptime_s() { cut -d' ' -f1 /proc/uptime; }
runner_pids() { pgrep -f '/Runner\.(Listener|Worker)( |$)' || true; }
set_clock() { sudo python3 -c 'import sys, time; time.clock_settime(time.CLOCK_REALTIME, float(sys.argv[1]))' "$1"; }
resume_runner() { for p in $(runner_pids); do sudo kill -CONT "$p" 2> /dev/null; done; }
restore_clock() {
  [ -f "$out/.t0" ] || return 0
  read -r t0 u0 < "$out/.t0"
  set_clock "$(awk -v t="$t0" -v a="$u0" -v b="$(uptime_s)" 'BEGIN { printf "%.3f", t + b - a }')"
  rm -f "$out/.t0"
}
watchdog=
close_window() {
  if [ -n "$watchdog" ]; then
    kill -- "-$watchdog" 2> /dev/null
    watchdog=
  fi
  restore_clock
  resume_runner
}
trap close_window EXIT

if [ -n "$instant" ]; then
  target=$(python3 -c 'import sys, datetime; print(int(datetime.datetime.fromisoformat(sys.argv[1].replace("Z", "+00:00")).timestamp()))' "$instant") || finish infra "Bad instant: $instant"
  sudo timedatectl set-ntp false 2> /dev/null
  sudo systemctl stop chrony systemd-timesyncd 2> /dev/null
  for p in $(runner_pids); do sudo kill -STOP "$p"; done
  echo "$(date -u +%s.%N) $(uptime_s)" > "$out/.t0"
  set_clock "$target"
  # The runner must come back even if this script hangs.
  setsid bash -c "sleep $((window + 60)); pkill -KILL beam.smp; sleep 20; pkill -CONT -f Runner" > /dev/null 2>&1 &
  watchdog=$!
fi
database_now=$(docker exec db psql -U postgres -h 127.0.0.1 -Atc 'select now()' 2>&1)
timeout --signal=KILL "$window" mix test > "$log" 2>&1 < /dev/null
status=$?
close_window

result=$(grep -m 1 '^Result: ' "$log" || true)
passed=$(printf '%s\n' "$result" | sed -n 's/.*[^0-9]\([0-9][0-9]*\) passed.*/\1/p')
{
  echo "slot: $slot; clock: ${instant:-the true time}; database clock at the start: $database_now"
  echo "mix test: exit $status; ${result:-no result line}"
  grep -E '^ +[0-9]+\) ' "$log" | head -n 30
} > "$out/excerpt.txt"
cat "$out/excerpt.txt"
echo "::group::End of the suite's log"
tail -n 60 "$log"
echo "::endgroup::"

# A clock that did not move would make every run green.
if [ -n "$instant" ] && [ "${database_now:0:10}" != "${instant:0:10}" ]; then
  finish infra "The clock did not move to $instant (slot $slot)"
fi
# No result line and no time limit hit: Mix stopped before ExUnit judged anything (no Hex, no
# database, a test file that does not compile). That is "could not run", with the log's end.
if [ -z "$result" ] && [ "$status" != 0 ] && [ "$status" != 137 ]; then
  tail -n 12 "$log" >> "$out/excerpt.txt"
  finish infra "mix test ended with exit $status before any result (slot $slot)"
fi
if [ "$status" != 0 ]; then
  finish fail "The test suite fails at ${instant:-the true time} (slot $slot): exit $status; ${result:-no result line}"
fi
# A run stopped by a signal can exit 0, and so can a run that excluded every test.
if [ -z "$result" ] || printf '%s\n' "$result" | grep -q -E '[0-9]+ (failed|invalid)' || [ "${passed:-0}" -lt "$min_tests" ]; then
  finish fail "mix test exited 0 without a believable result (slot $slot): ${result:-no result line}"
fi
finish pass "Slot $slot (${instant:-the true time}): $result"

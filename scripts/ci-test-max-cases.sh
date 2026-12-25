#!/usr/bin/env bash
# Prints "max-cases=<n>" for the test step: how many test cases ExUnit runs at once.
#
# A runner that shares its host can receive a fraction of the CPUs it sees. One busy process per
# visible CPU runs for two seconds, and the CPU time they received says how many CPUs the job has
# now. The test run gets two cases per CPU received, at least 2 and at most the suite's usual 16
# (lib/test_helper.exs): 8 CPUs received give 16 cases as before, 4 give 8, 2 give 4, 1 gives 2.
#
# Cost: every reading under 7.75 CPUs gives fewer than 16 cases, with one line in the log and no
# warning. A healthy runner with 4 CPUs therefore always runs 8 cases, one with 6 CPUs 12.
# Measured on free 4-CPU runners ("mix test" without coverage, 6 runs, all green): 8 cases took
# 288 s and 324, 324 s against 273, 293 s and 329 s with 16 cases on the same two machines, a
# difference under 2% either way. Not measured: with coverage, and 12 cases on 6 CPUs.
#
# Measured, on 4-CPU machines with the suite held to one CPU: 16 cases were red in 6 of 6 runs,
# because single tests missed their limits (ExUnit's 60 s, render_async, a 5 s GenServer call)
# while waiting for a CPU. 2 cases were green in 1 of 1 run with nothing else changed, in 1047 s
# against 962 to 1135 s, and in 2 of 2 runs that also had longer deadlines and preloaded modules.
# Not measured: 4 cases at 2 CPUs. At half a CPU the suite does not end in time with any setting.
#
# The measurement counts CPU time as this system accounts it. In a virtual machine whose host
# takes CPU away without reporting it as stolen time (the arm64 runners are VMs) it can read "all
# CPUs" on a starved machine. The run then keeps what the reading gives: no protection there.
#
# A failed measurement keeps 16 cases and prints a warning, and the script always exits 0: a
# failed measurement neither fails the job nor changes it. Failed means: no number, or less CPU
# time than a hundredth of a second per visible CPU, which is what starting the processes costs
# when the loops themselves never ran. CPU_SECONDS=<n> skips the busy processes (a dry run of the
# arithmetic); an empty value counts as a failed measurement.
set -uo pipefail
export LC_ALL=C

usual=16
seconds=2
visible=$(nproc)

if [[ -z ${CPU_SECONDS+set} ]]; then
  TIMEFORMAT='%3U %3S'
  user=""
  system=""
  # The report of "time" goes to the standard error of the group, so nothing inside may redirect
  # it away: only the busy processes are silenced.
  read -r user system < <({
    time (
      for _ in $(seq "$visible"); do
        timeout "$seconds" bash -c 'while :; do :; done' > /dev/null 2>&1 &
      done
      wait
    )
  } 2>&1) || true
  CPU_SECONDS=$(awk -v u="$user" -v s="$system" 'BEGIN { if (u ~ /^[0-9]+(\.[0-9]+)?$/ && s ~ /^[0-9]+(\.[0-9]+)?$/) printf "%.2f", u + s }')
fi

if ! [[ $CPU_SECONDS =~ ^[0-9]+(\.[0-9]+)?$ ]] || ! [[ $visible =~ ^[0-9]+$ ]] ||
  awk -v got="$CPU_SECONDS" -v visible="$visible" 'BEGIN { exit !(got + 0 < visible / 100) }'; then
  echo "::warning::The CPU measurement gave no usable number (\"$CPU_SECONDS\" CPU-seconds on \"$visible\" CPUs); keeping $usual concurrent test cases." >&2
  echo "max-cases=$usual"
  exit 0
fi

awk -v got="$CPU_SECONDS" -v seconds="$seconds" -v visible="$visible" -v usual="$usual" 'BEGIN {
  cpus = got / seconds
  cases = int(2 * cpus + 0.5)
  if (cases < 2) cases = 2
  if (cases > usual) cases = usual
  printf "This runner received %.2f of %d CPUs: %d concurrent test cases\n", cpus, visible, cases > "/dev/stderr"
  printf "max-cases=%d\n", cases
}'
exit 0

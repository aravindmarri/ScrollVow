#!/usr/bin/env bash
# Runs the Flutter integration test on a booted iOS simulator (used by CI).
#
#   SIMULATOR_UDID=<udid> bash tool/ci/run_integration_test.sh
#
# A test that drives a simulator can wait for ever, and a hosted runner lets
# it. In CI run #7 this test sat for six hours until GitHub cancelled the job,
# and since its output goes to a file on the runner, nothing was left to say
# where it had stopped.
#
# So every attempt has a deadline: ATTEMPT_SECONDS, 20 minutes unless set. A
# normal run takes about 8. An attempt that reaches the deadline is stopped,
# and its log, a screenshot of the simulator and the app's device log are
# copied to $RUNNER_TEMP/ios-integration-evidence for the workflow to publish.
# The simulator is then restarted and the test is tried once more.
#
# Only a hang is tried again. A test that fails, fails the job at once: a
# second try would hide a real fault. And a second try that passes is not
# silent either: the job carries a warning, and the evidence is published.
set -euo pipefail

udid="${SIMULATOR_UDID:?set SIMULATOR_UDID to the UDID of a booted simulator}"
seconds="${ATTEMPT_SECONDS:-1200}"
work="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
log="$work/ios-integration.log"
evidence="$work/ios-integration-evidence"
here="$(cd "$(dirname "$0")" && pwd)"
deadline="$here/run_with_deadline.py"
hung=124

attempt() {
  python3 "$deadline" --seconds "$seconds" --log "$log" -- \
    flutter test integration_test -d "$udid" --verbose
}

# Copies what would otherwise be lost with the runner. Each command has a
# deadline of its own: collecting evidence must not be able to hang either.
keep_evidence() {
  local name="$1"
  mkdir -p "$evidence"
  cp "$log" "$evidence/$name.log" 2> /dev/null || true
  python3 "$deadline" --seconds 30 --log "$evidence/$name-screenshot.txt" -- \
    xcrun simctl io "$udid" screenshot "$evidence/$name.png" || true
  python3 "$deadline" --seconds 30 --log "$evidence/$name-simulators.txt" -- \
    xcrun simctl list devices booted || true
  python3 "$deadline" --seconds 90 --log "$evidence/$name-device.log" -- \
    xcrun simctl spawn "$udid" log show --last 10m --style compact \
    --predicate 'process == "Runner"' || true
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "evidence=true" >> "$GITHUB_OUTPUT"
  fi
}

show_where_it_stopped() {
  echo "::group::Last 60 lines of the attempt that was stopped"
  tail -n 60 "$log" | cut -c1-400
  echo "::endgroup::"
}

restart_simulator() {
  echo "::group::Restarting the simulator"
  python3 "$deadline" --seconds 120 --log "$work/simctl-shutdown.log" -- \
    xcrun simctl shutdown "$udid" || true
  local status=0
  python3 "$deadline" --seconds 600 --log "$work/simctl-bootstatus.log" -- \
    xcrun simctl bootstatus "$udid" -b || status=$?
  tail -n 5 "$work/simctl-bootstatus.log" | cut -c1-200 || true
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::The simulator did not start again (status $status)."
    exit 1
  fi
}

# The job log should say how many tests ran, not only that the command
# succeeded. On GitHub the test runner chooses its "github" reporter, which
# ends with "N tests passed."; elsewhere it prints "All tests passed!".
summarise() {
  local summary
  summary="$(grep -E "tests? passed|All tests passed" "$log" | tail -n 3 | cut -c1-400 || true)"
  if [ -n "$summary" ]; then
    echo "$summary"
  else
    echo "The run succeeded but printed no summary line. The end of its log:"
    tail -n 15 "$log" | cut -c1-400
  fi
}

minutes=$((seconds / 60))
status=0
attempt || status=$?

if [ "$status" -eq "$hung" ]; then
  keep_evidence attempt-1
  echo "::warning title=The integration test hung::The first attempt was still running after $minutes minutes and was stopped. Its log and a screenshot of the simulator are in the ios-integration-evidence artifact. Trying once more on a restarted simulator."
  show_where_it_stopped
  restart_simulator
  status=0
  attempt || status=$?
  if [ "$status" -eq "$hung" ]; then
    keep_evidence attempt-2
    echo "::error title=The integration test hung twice::Both attempts were still running after $minutes minutes. Their logs and screenshots are in the ios-integration-evidence artifact."
    show_where_it_stopped
    exit 1
  fi
fi

if [ "$status" -ne 0 ]; then
  keep_evidence failed
  bash "$here/explain_build_failure.sh" "$log"
  exit 1
fi

summarise

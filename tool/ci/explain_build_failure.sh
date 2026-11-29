#!/usr/bin/env bash
# Prints the useful part of a verbose Flutter/Xcode build log (used by CI).
#
#   bash tool/ci/explain_build_failure.sh path/to/build.log
#
# A verbose iOS build log runs to tens of thousands of lines. This pulls out
# the lines that say what actually failed - Dart compiler errors, Swift and
# linker errors, failed build phases, signing complaints, test failures - and
# then the end of the log, so the job page shows the cause without a download.
set -uo pipefail

log="${1:?usage: explain_build_failure.sh path/to/build.log}"
if [ ! -f "$log" ]; then
  echo "::error::$log does not exist"
  exit 0
fi

echo "The log has $(wc -l < "$log" | tr -d ' ') lines."

echo "::group::Errors found in the log"
grep -n -E \
  -e ' error: ' \
  -e '^error: ' \
  -e 'Error: ' \
  -e 'Error \(Xcode\)' \
  -e 'fatal error' \
  -e '\*\* (BUILD|ARCHIVE|TEST) FAILED \*\*' \
  -e 'The following build commands failed' \
  -e 'Command [A-Za-z]+ failed' \
  -e 'PhaseScriptExecution' \
  -e 'requires a provisioning profile' \
  -e 'requires a development team' \
  -e 'XCResult parsing error' \
  -e 'Undefined symbol' \
  -e 'ld: ' \
  -e 'Target [a-z_]+ failed' \
  -e 'Exception: ' \
  -e 'Some tests failed' \
  -e '\[E\]$' \
  "$log" \
  | cut -c1-700 \
  | sed -E 's/^([0-9]+):\[ *\+[0-9]+ m?s\] /\1: /' \
  | awk '{ key = $0; sub(/^[0-9]+: ?/, "", key); if (!seen[key]++) print }' \
  | head -n 200
echo "::endgroup::"

echo "::group::Last 150 lines of the log"
tail -n 150 "$log" | cut -c1-700
echo "::endgroup::"

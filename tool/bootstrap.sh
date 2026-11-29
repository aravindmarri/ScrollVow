#!/usr/bin/env bash
# Prepares a fresh checkout on macOS or Linux: fetches packages and runs the
# two code generators (Pigeon for the native bridge, build_runner for the
# database). CI runs exactly this.
#
#   bash tool/bootstrap.sh
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v flutter >/dev/null 2>&1; then
  echo "The Flutter SDK was not found on PATH. See docs/development-setup.md." >&2
  exit 1
fi

echo "==> Fetching packages"
flutter pub get

echo "==> Generating the native bridge (Pigeon)"
dart run pigeon --input pigeons/protection_api.dart

echo "==> Generating database code (Drift)"
dart run build_runner build --delete-conflicting-outputs

echo "Done."

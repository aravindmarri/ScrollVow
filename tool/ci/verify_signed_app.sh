#!/usr/bin/env bash
# Checks the code signature of a signed Runner.app and every bundle in it
# (macOS only; used by .github/workflows/ios-signed.yml).
#
#   bash tool/ci/verify_signed_app.sh path/to/Runner.app BUNDLE_ID TEAM_ID [development|distribution]
#
# An entitlement in a source file proves nothing. A Screen Time bundle that is
# signed without com.apple.developer.family-controls installs and launches, and
# then blocks nothing. So for each bundle this script reads
#
#   * the entitlements actually in the code signature (codesign), and
#   * the entitlements its embedded provisioning profile allows (security cms),
#
# and fails unless both carry what that bundle needs, the profile belongs to
# the expected team, has not expired, and is of the expected kind.
#
# It prints identifiers and entitlement names only - never the profile's
# device list or certificate data - because workflow logs of a public
# repository are public.
set -euo pipefail

app="${1:?usage: verify_signed_app.sh Runner.app BUNDLE_ID TEAM_ID [development|distribution]}"
bundle_id="${2:?bundle id}"
team_id="${3:?team id}"
kind="${4:-development}"
group="group.$bundle_id"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

problem() {
  echo "::error::$*"
  failures=$((failures + 1))
}

# path | expected id | needs Family Controls | needs App Group | needs NFC
bundles=(
  ".|$bundle_id|yes|yes|yes"
  "PlugIns/SVMonitorExtension.appex|$bundle_id.MonitorExtension|yes|yes|no"
  "PlugIns/SVShieldConfigurationExtension.appex|$bundle_id.ShieldConfigurationExtension|yes|yes|no"
  "PlugIns/SVShieldActionExtension.appex|$bundle_id.ShieldActionExtension|yes|yes|no"
  "Extensions/SVReportExtension.appex|$bundle_id.ReportExtension|yes|no|no"
  "PlugIns/SVWidgetExtension.appex|$bundle_id.WidgetExtension|no|yes|no"
)

has_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" >/dev/null 2>&1; }
get_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

for entry in "${bundles[@]}"; do
  IFS='|' read -r path expected needs_fc needs_group needs_nfc <<<"$entry"
  bundle="$app/$path"
  name="${path##*/}"; [ "$path" = . ] && name="Runner.app"
  echo "== $name"
  if [ ! -d "$bundle" ]; then
    problem "$name is not in the app"
    continue
  fi

  actual_id="$(get_key "$bundle/Info.plist" CFBundleIdentifier)"
  [ "$actual_id" = "$expected" ] || problem "$name has bundle id '$actual_id', expected '$expected'"

  if ! codesign --verify --strict "$bundle" 2>"$work/verify.txt"; then
    problem "$name: code signature does not verify ($(head -1 "$work/verify.txt"))"
  fi

  signed="$work/signed.plist"
  codesign -d --entitlements - --xml "$bundle" 2>/dev/null | plutil -convert xml1 -o "$signed" - 2>/dev/null || echo '<plist version="1.0"><dict/></plist>' >"$signed"

  profile="$work/profile.plist"
  if [ ! -f "$bundle/embedded.mobileprovision" ]; then
    problem "$name has no embedded provisioning profile"
    continue
  fi
  security cms -D -i "$bundle/embedded.mobileprovision" >"$profile" 2>/dev/null || problem "$name: cannot read its provisioning profile"
  allowed="$work/allowed.plist"
  /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$profile" >"$allowed" 2>/dev/null || true

  profile_team="$(get_key "$profile" TeamIdentifier:0)"
  [ "$profile_team" = "$team_id" ] || problem "$name: profile belongs to another team"
  expiry="$(get_key "$profile" ExpirationDate)"
  if [ -n "$expiry" ] && [ "$(date -j -f '%a %b %d %T %Z %Y' "$expiry" +%s 2>/dev/null || echo 0)" -lt "$(date +%s)" ]; then
    problem "$name: provisioning profile expired ($expiry)"
  fi
  if has_key "$profile" ProvisionedDevices; then profile_kind=development; else profile_kind=distribution; fi
  [ "$profile_kind" = "$kind" ] || problem "$name: profile is a $profile_kind profile, expected $kind"
  echo "   profile: $(get_key "$profile" Name) ($profile_kind, expires $expiry)"

  require() {
    local key="$1" label="$2"
    has_key "$signed" "$key" || problem "$name is signed without $label"
    has_key "$allowed" "$key" || problem "$name: its provisioning profile does not allow $label"
  }
  if [ "$needs_fc" = yes ]; then
    require com.apple.developer.family-controls "Family Controls"
    if [ "$kind" = distribution ] && ! has_key "$allowed" com.apple.developer.family-controls; then
      echo "::error::$name: Apple has not granted Family Controls (Distribution) for $expected. File the request: https://developer.apple.com/contact/request/family-controls-distribution"
    fi
  elif has_key "$signed" com.apple.developer.family-controls; then
    problem "$name carries Family Controls but should not"
  fi
  if [ "$needs_group" = yes ]; then
    require com.apple.security.application-groups "the App Group"
    grep -q "<string>$group</string>" "$signed" || problem "$name is signed without App Group $group"
  fi
  if [ "$needs_nfc" = yes ]; then
    require com.apple.developer.nfc.readersession.formats "NFC Tag Reading"
  fi
  get_key "$signed" "get-task-allow" | grep -q true && [ "$kind" = distribution ] && problem "$name is debuggable (get-task-allow) in a distribution build"
  echo "   signed entitlements: $(grep -o '<key>[^<]*</key>' "$signed" | sed 's/<[^>]*>//g' | grep -v '^application-identifier$\|team-identifier$' | tr '\n' ' ')"
done

app_version="$(get_key "$app/Info.plist" CFBundleShortVersionString)"
app_build="$(get_key "$app/Info.plist" CFBundleVersion)"
echo "== Version $app_version ($app_build)"

if [ "$failures" -gt 0 ]; then
  echo "::error::$failures signing problem(s). This build must not be distributed."
  exit 1
fi
echo "All six bundles are signed with the entitlements they need ($kind)."

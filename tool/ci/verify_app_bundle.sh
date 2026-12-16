#!/usr/bin/env bash
# Checks the structure of a built Runner.app (macOS only; used by CI).
#
#   bash tool/ci/verify_app_bundle.sh build/ios/iphoneos/Runner.app
#
# A build that compiles can still be useless: an extension that is not
# embedded, or embedded in the wrong folder, is silently ignored by iOS and the
# app would then block nothing. This script fails when
#
#   * one of the four extensions is missing from the bundle,
#   * an extension declares the wrong extension point, bundle identifier,
#     version or App Group,
#   * an extension links the Flutter engine (extensions must stay tiny),
#   * FoundationModels is linked strongly (the app would crash at launch on
#     iOS 17 and 18, where the framework does not exist).
#
# It says nothing about signing or entitlements: an unsigned build carries
# neither, and only a signed build on a physical iPhone can show that iOS
# actually applies a shield. See docs/acceptance-tests.md.
set -euo pipefail

app="${1:?usage: verify_app_bundle.sh path/to/Runner.app}"
failures=0

problem() {
  echo "::error::$*"
  failures=$((failures + 1))
}

value() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

if [ ! -d "$app" ]; then
  echo "::error::$app does not exist"
  exit 1
fi

app_id="$(value "$app/Info.plist" CFBundleIdentifier)"
app_version="$(value "$app/Info.plist" CFBundleShortVersionString)"
app_build="$(value "$app/Info.plist" CFBundleVersion)"
app_group="$(value "$app/Info.plist" SVAppGroupIdentifier)"
minimum_os="$(value "$app/Info.plist" MinimumOSVersion)"
executable="$(value "$app/Info.plist" CFBundleExecutable)"

echo "App          $app_id"
echo "Version      $app_version ($app_build)"
echo "App Group    $app_group"
echo "Minimum iOS  $minimum_os"

[ -n "$app_id" ] || problem "the app has no bundle identifier"
[ "$minimum_os" = "17.0" ] || problem "MinimumOSVersion is '$minimum_os', expected 17.0"
[ "$app_group" = "group.$app_id" ] || problem "App Group is '$app_group', expected group.$app_id"
[ -d "$app/Frameworks/Flutter.framework" ] || problem "Flutter.framework is not embedded"
[ -d "$app/Frameworks/App.framework" ] || problem "App.framework (the compiled Dart code) is not embedded"
[ -f "$app/PrivacyInfo.xcprivacy" ] || problem "the app has no privacy manifest"
[ "$(value "$app/Info.plist" NSSupportsLiveActivities)" = "true" ] || problem "the app does not declare Live Activities"

# relative path | bundle id suffix | plist key of the extension point | expected value | needs App Group
check_extension() {
  local relative="$1" suffix="$2" key="$3" expected="$4" grouped="$5"
  local bundle="$app/$relative"
  echo
  echo "Extension    $relative"
  if [ ! -d "$bundle" ]; then
    problem "$relative is not embedded in the app"
    return
  fi

  local id version build point group binary
  id="$(value "$bundle/Info.plist" CFBundleIdentifier)"
  version="$(value "$bundle/Info.plist" CFBundleShortVersionString)"
  build="$(value "$bundle/Info.plist" CFBundleVersion)"
  point="$(value "$bundle/Info.plist" "$key")"
  group="$(value "$bundle/Info.plist" SVAppGroupIdentifier)"
  binary="$bundle/$(value "$bundle/Info.plist" CFBundleExecutable)"
  echo "  identifier $id"
  echo "  point      $point"

  [ "$id" = "$app_id.$suffix" ] || problem "$relative: identifier '$id' is not '$app_id.$suffix'"
  [ "$version" = "$app_version" ] || problem "$relative: version '$version' differs from the app's '$app_version'"
  [ "$build" = "$app_build" ] || problem "$relative: build '$build' differs from the app's '$app_build'"
  [ "$point" = "$expected" ] || problem "$relative: extension point '$point', expected '$expected'"
  [ "$(value "$bundle/Info.plist" MinimumOSVersion)" = "17.0" ] || problem "$relative: MinimumOSVersion is not 17.0"
  if [ "$grouped" = "yes" ]; then
    [ "$group" = "$app_group" ] || problem "$relative: App Group '$group' differs from the app's '$app_group'"
  fi

  if [ ! -f "$binary" ]; then
    problem "$relative: executable is missing"
    return
  fi
  # Here-strings rather than pipes: with `pipefail`, `grep -q` closing a pipe
  # early can make a successful match look like a failure.
  local linked
  linked="$(otool -L "$binary")"
  if grep -q -E 'Flutter\.framework|App\.framework' <<<"$linked"; then
    problem "$relative links the Flutter engine; extensions must not depend on it"
  fi
  if [ -d "$bundle/Frameworks" ]; then
    problem "$relative embeds frameworks of its own"
  fi
}

check_extension "PlugIns/SVMonitorExtension.appex" "MonitorExtension" \
  "NSExtension:NSExtensionPointIdentifier" "com.apple.deviceactivity.monitor-extension" yes
check_extension "PlugIns/SVShieldConfigurationExtension.appex" "ShieldConfigurationExtension" \
  "NSExtension:NSExtensionPointIdentifier" "com.apple.ManagedSettingsUI.shield-configuration-service" yes
check_extension "PlugIns/SVShieldActionExtension.appex" "ShieldActionExtension" \
  "NSExtension:NSExtensionPointIdentifier" "com.apple.ManagedSettings.shield-action-service" yes
check_extension "Extensions/SVReportExtension.appex" "ReportExtension" \
  "EXAppExtensionAttributes:EXExtensionPointIdentifier" "com.apple.deviceactivityui.report-extension" no
check_extension "PlugIns/SVWidgetExtension.appex" "WidgetExtension" \
  "NSExtension:NSExtensionPointIdentifier" "com.apple.widgetkit-extension" yes

echo
echo "Frameworks linked by the app executable:"
app_linked="$(otool -L "$app/$executable")"
sed -e '1d' -e 's/^[[:space:]]*/  /' <<<"$app_linked"

# Apple Intelligence exists only on iOS 26 and later. If the framework were a
# hard requirement, dyld would refuse to launch the app on iOS 17 and 18.
model_line="$(grep 'FoundationModels' <<<"$app_linked" || true)"
if [ -z "$model_line" ]; then
  echo "::notice::FoundationModels is not linked: the on-device AI code was compiled out of this build."
elif grep -q 'weak' <<<"$model_line"; then
  echo "FoundationModels is weak-linked."
else
  problem "FoundationModels is linked strongly, so the app would not launch on iOS 17 or 18. Add '-weak_framework FoundationModels' to OTHER_LDFLAGS of the Runner target in tool/xcodeproj/generate.py"
fi

echo
if [ "$failures" -gt 0 ]; then
  echo "$failures problem(s) found in $app"
  exit 1
fi
echo "The app bundle has the expected structure."

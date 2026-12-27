#!/usr/bin/env bash
# Proves the release APK cannot use the network. Run after:
#   flutter build apk --release
set -euo pipefail
cd "$(dirname "$0")/.."
apk="${1:-build/app/outputs/flutter-apk/app-release.apk}"
sdk="${ANDROID_HOME:?set ANDROID_HOME}"
aapt2="$(ls "$sdk"/build-tools/*/aapt2 | sort -V | tail -1)"
fail=0
check() { # check <description> <text that must be empty>
  if [ -z "$2" ]; then echo "PASS  $1"; else echo "FAIL  $1"; echo "$2"; fail=1; fi
}

permissions="$("$aapt2" dump permissions "$apk")"
check "APK has no network permission" \
  "$(grep -E 'INTERNET|NETWORK|WIFI|BLUETOOTH|NFC|AD_ID|c2dm' <<<"$permissions" || true)"

manifest="$("$aapt2" dump xmltree "$apk" --file AndroidManifest.xml)"
check "Android cloud backup is off" \
  "$(grep -qE 'allowBackup.*=false' <<<"$manifest" || echo 'allowBackup is not false')"

check "No network code in lib/" \
  "$(grep -rnE "HttpClient|WebSocket|RawSocket|Socket\.|InternetAddress|NetworkImage|Image\.network|package:(http|dio)/|https?://" lib --include='*.dart' || true)"

deps="$(sed -n '/^dependencies:/,/^dev_dependencies:/p' pubspec.yaml)"
check "No network, ads or analytics dependency" \
  "$(grep -iE '^\s+(http|dio|firebase|google_mobile_ads|sentry|supabase|amplitude|mixpanel|posthog|appsflyer|facebook|google_fonts|webview|url_launcher|connectivity)' <<<"$deps" || true)"

echo; echo "Permissions in the APK:"; grep uses-permission <<<"$permissions"
exit $fail

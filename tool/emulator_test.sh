#!/usr/bin/env bash
# Starts an emulator, runs integration_test on it, then taps at random and looks for crashes.
# Needs /dev/kvm, ANDROID_HOME and Flutter. Pictures and the log go to build/emulator.
set -euo pipefail
cd "$(dirname "$0")/.."
image="system-images;android-34;google_apis;x86_64"
out=build/emulator; mkdir -p "$out"
# The two tools below look in different places without this.
export ANDROID_AVD_HOME="$PWD/build/avd"; mkdir -p "$ANDROID_AVD_HOME"
tools="$ANDROID_HOME/cmdline-tools/latest/bin"
adb="$ANDROID_HOME/platform-tools/adb"
yes 2> /dev/null | "$tools/sdkmanager" --install "$image" emulator platform-tools > /dev/null || true
echo no | "$tools/avdmanager" create avd --force -n mint -k "$image" -d pixel_6 > /dev/null
"$ANDROID_HOME/emulator/emulator" -avd mint -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 4096 > "$out/emulator.log" 2>&1 &
trap '"$adb" emu kill > /dev/null 2>&1 || true' EXIT
timeout 300 "$adb" wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done'
for s in window_animation_scale transition_animation_scale animator_duration_scale; do "$adb" shell settings put global $s 0; done
fail=0
# What the home-screen widgets look like.
flutter build apk --debug --target-platform android-x64
"$adb" install -r build/app/outputs/flutter-apk/app-debug.apk > /dev/null
for look in "no false light" "yes true dark"; do
  read -r night rtl name <<< "$look"
  "$adb" shell cmd uimode night "$night" > /dev/null; sleep 2
  "$adb" shell am start -S -W -n com.mamf.mint/.WidgetPreview --ez rtl "$rtl" > /dev/null; sleep 3
  "$adb" shell pidof com.mamf.mint > /dev/null || { echo "The widgets cannot be drawn"; fail=1; }
  "$adb" exec-out screencap -p > "$out/widgets-$name.png"
done
"$adb" shell cmd uimode night no > /dev/null
# The middle of what carries this text, or nothing.
spot_of() {
  "$adb" shell uiautomator dump /sdcard/shade.xml > /dev/null; "$adb" pull /sdcard/shade.xml "$out/shade.xml" > /dev/null
  python3 -c '
import re, sys
m = re.search(r"(?:text|content-desc)=\"[^\"]*" + re.escape(sys.argv[2]) + r"\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", open(sys.argv[1]).read(), re.I)
print(*((int(m[1]) + int(m[3])) // 2, (int(m[2]) + int(m[4])) // 2) if m else "")' "$out/shade.xml" "$1"
}
sleep 2
# A widget is added: its settings open, and what is chosen there is on the home screen after Save.
"$adb" shell appwidget grantbind --package com.mamf.mint
"$adb" shell am start -S -W -n com.mamf.mint/.WidgetPreview --es host SafeWidget > /dev/null; sleep 6
"$adb" exec-out screencap -p > "$out/widget-settings.png"
for choice in "Rest of month" Green Save; do
  spot=$(spot_of "$choice")
  if [ "$spot" = "0 0" ]; then spot="540 2250"; fi # Some Androids tell no place so near the edge.
  if [ -n "$spot" ]; then "$adb" shell input tap $spot; sleep 2; else echo "No $choice in the widget settings"; fail=1; fi
done
sleep 2; "$adb" exec-out screencap -p > "$out/widget-added.png"
spot_of any > /dev/null
grep -q "Left this month, " "$out/shade.xml" || { echo "The widget does not show what was chosen"; fail=1; }
"$adb" logcat -d > "$out/widget.txt"
[ "$fail" = 0 ] || { grep -i "mamf\|FATAL" -A3 "$out/widget.txt" | tail -80; exit 1; } # The rest takes half an hour.

# With a PIN only the Add button can be added, and without one all can again.
for try in "true 1" "false 6"; do
  read -r off want <<< "$try"
  "$adb" shell am start -S -W -n com.mamf.mint/.WidgetPreview --ez off "$off" > /dev/null; sleep 3
  have=$("$adb" shell cmd package query-receivers --components -a android.appwidget.action.APPWIDGET_UPDATE | grep -c com.mamf.mint || true)
  echo "Widgets to add when the PIN is on ($off): $have"
  [ "$have" = "$want" ] || { echo "Wrong number of widgets"; fail=1; }
done

"$adb" uninstall com.mamf.mint > /dev/null || true
flutter test integration_test -d emulator-5554 || fail=1

# Random taps on the app as people get it, apart from the kind of processor.
MINT_EMULATOR=1 flutter build apk --release --target-platform android-x64
"$adb" uninstall com.mamf.mint > /dev/null || true
"$adb" install build/app/outputs/flutter-apk/app-release.apk
"$adb" logcat -c

# Bank messages that come while the app is closed, and while it is behind another one.
flutter test tool/emulator_seed.dart
"$adb" root > /dev/null; sleep 3; "$adb" wait-for-device
for p in READ_SMS RECEIVE_SMS POST_NOTIFICATIONS; do "$adb" shell pm grant com.mamf.mint "android.permission.$p"; done
data=/data/data/com.mamf.mint
"$adb" shell mkdir -p "$data/app_flutter"
"$adb" push "$out/mint.sqlite" "$data/app_flutter/mint.sqlite"
"$adb" shell "chown -R \$(stat -c %u:%g $data) $data/app_flutter && restorecon -RF $data"
# Fails unless exactly these amounts are in the database now.
recorded() {
  rm -rf "$out/db"; "$adb" pull "$data/app_flutter" "$out/db" > /dev/null
  python3 - "$out/db/mint.sqlite" "$@" <<'PY' || fail=1
import sqlite3, sys
rows = [r[0] // 100 for r in sqlite3.connect(sys.argv[1]).execute("SELECT amount FROM transactions WHERE title <> 'InstaPay fee' ORDER BY amount")]
print('Recorded from bank messages:', rows)
sys.exit(rows != [int(a) for a in sys.argv[2:]])
PY
}
sms() { "$adb" emu sms send 19666 "$1"; sleep 20; }
"$adb" shell am start -n com.mamf.mint/.MainActivity; sleep 15
"$adb" shell input keyevent HOME; sleep 3
"$adb" shell 'kill -9 $(pidof com.mamf.mint)'; sleep 2
sms "EGP 111 purchase at KFC with card ending 1122"
sms "Zapped EGP 333, card 1122" # Only the keyword from emulator_seed.dart says what this is.
sms "InstaPay: You have sent EGP 444 to AHMED ALI from your account 1122" # Home asks where it went.
sms "EGP 555 was credited to your account 3344" # So does this.
sms "EGP 777 purchase at KFC with card ending 9999" # A card Mint does not know: recorded, and Home asks.
recorded 111 333 444 555 777 # Before anything opens the app.
"$adb" shell am start -n com.mamf.mint/.MainActivity; sleep 10
"$adb" shell input keyevent HOME; sleep 3
sms "EGP 222 purchase at KFC with card ending 1122"
recorded 111 222 333 444 555 777
# Each told in a notification, apart from those that opening Mint cleared.
"$adb" shell dumpsys notification --noredact > "$out/notifications.txt"
grep -q "EGP 222 · KFC" "$out/notifications.txt" || { echo "No notification about EGP 222"; fail=1; }
"$adb" shell cmd statusbar expand-notifications; sleep 2
"$adb" exec-out screencap -p > "$out/sms.png"
# A button of the notification, while the app is closed.
"$adb" shell 'kill -9 $(pidof com.mamf.mint)'; sleep 2
spot=$(spot_of "not an expense")
if [ -z "$spot" ]; then # Folded: pulled open by its title.
  read -r x y <<< "$(spot_of "EGP 222 · KFC")"
  "$adb" shell input swipe "$x" "$y" "$x" $((y + 500)) 600; sleep 2
  spot=$(spot_of "not an expense")
fi
if [ -n "$spot" ]; then "$adb" shell input tap $spot; sleep 12; else echo "No notification button"; fail=1; fi
"$adb" exec-out screencap -p > "$out/sms-answered.png"
recorded 111 222 333 444 555 777
left_out=$(python3 -c 'import sqlite3, sys; print(sqlite3.connect(sys.argv[1]).execute("SELECT count(*) FROM transactions WHERE uncounted").fetchone()[0])' "$out/db/mint.sqlite")
echo "Left out by the notification button: $left_out"
[ "$left_out" = 1 ] || { echo "No notification answer"; fail=1; }
"$adb" shell cmd statusbar collapse

# The Add panel over the home screen, from the quick settings tile, while the app is closed.
"$adb" shell 'kill -9 $(pidof com.mamf.mint)' || true; sleep 2
"$adb" shell cmd statusbar add-tile com.mamf.mint/.AddTile; sleep 3
"$adb" shell cmd statusbar click-tile com.mamf.mint/.AddTile; sleep 12
"$adb" exec-out screencap -p > "$out/panel.png"
"$adb" shell input text 888; sleep 2
spot_of Save > /dev/null; sleep 2 # Flutter describes its screen only once something asks.
spot=$(spot_of Save)
if [ -n "$spot" ]; then "$adb" shell input tap $spot; sleep 8; else echo "No Add panel"; fail=1; fi
"$adb" exec-out screencap -p > "$out/panel-saved.png"
recorded 111 222 333 444 555 777 888
"$adb" shell content query --uri content://sms/inbox --projection address:body:date > "$out/sms.txt" || true

"$adb" shell am start -n com.mamf.mint/.MainActivity
sleep 15
for seed in 1 2 3 4 5 6; do
  "$adb" exec-out screencap -p > "$out/monkey-$seed.png"
  "$adb" shell monkey -p com.mamf.mint -s "$seed" --pct-syskeys 0 --pct-appswitch 5 --throttle 100 1000 > "$out/monkey-$seed.txt" 2>&1 || fail=1
done
"$adb" logcat -d > "$out/logcat.txt"
if grep -E "FATAL EXCEPTION|ANR in com.mamf.mint|E/flutter|E flutter" -A25 "$out/logcat.txt" | head -150; then fail=1; fi
exit $fail

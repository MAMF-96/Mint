#!/usr/bin/env bash
# Draws the home-screen widgets with made-up numbers to build/widgets, in a minute and without an emulator.
# With "previews" it also replaces the pictures in the phone's list of widgets and in the README files.
set -euo pipefail
cd "$(dirname "$0")/../.."
rm -rf build/widgets; mkdir -p build/widgets/assets/flutter_assets/assets
cp -r assets/logos assets/fonts build/widgets/assets/flutter_assets/assets/
(cd android && ./gradlew -q -Dwidgets="$PWD/../tool/widgets" -I ../tool/widgets/init.gradle :app:testDebugUnitTest --tests com.mamf.mint.WidgetShots)
if [ "${1:-}" = previews ]; then
  for l in en ar; do
    to=android/app/src/main/res/drawable$([ "$l" = ar ] && echo -ar || true)-nodpi
    mkdir -p "$to"; cp "build/widgets/$l/"*.webp "$to/"; cp "build/widgets/$l/widgets.png" "docs/images/$l-widgets.png"
  done
fi
ls build/widgets

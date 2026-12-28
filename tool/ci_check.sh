#!/usr/bin/env bash
# Installs Flutter on a GitHub machine, then analyzes and tests. No action from
# someone else is used, because the same machine later holds the signing key.
set -euo pipefail
cd "$(dirname "$0")/.."
version=3.50.4
sha=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468
archive="$RUNNER_TEMP/flutter.tar.xz"
curl -fsSL --retry 3 -o "$archive" "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_$version-stable.tar.xz"
sha256sum -c - <<<"$sha  $archive"
tar -xJf "$archive" -C "$RUNNER_TEMP"
export PATH="$RUNNER_TEMP/flutter/bin:$PATH" JAVA_HOME="$JAVA_HOME_21_X64"
# For the steps after this one.
echo "$RUNNER_TEMP/flutter/bin" >> "$GITHUB_PATH"
echo "JAVA_HOME=$JAVA_HOME" >> "$GITHUB_ENV"
flutter pub get --enforce-lockfile
[ "${1:-}" = setup ] && exit 0
flutter analyze
flutter test

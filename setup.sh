#!/usr/bin/env bash
# Generates the Android/Windows platform folders and applies ChessArena tweaks.
set -euo pipefail
cd "$(dirname "$0")"

flutter create . --project-name chess_arena --org com.chessarena --platforms=android,windows
flutter pub get

MANIFEST=android/app/src/main/AndroidManifest.xml
if ! grep -q 'android.permission.INTERNET' "$MANIFEST"; then
  sed -i 's#<manifest xmlns:android="http://schemas.android.com/apk/res/android">#&\n    <uses-permission android:name="android.permission.INTERNET"/>#' "$MANIFEST"
fi
# Wi-Fi / Hotspot Multiplayer talks to other devices on the local network. Apps
# targeting Android 17+ need ACCESS_LOCAL_NETWORK for that (see README); older
# targets only need INTERNET, which is added above.
for P in ACCESS_LOCAL_NETWORK; do
  if ! grep -q "android.permission.$P" "$MANIFEST"; then
    sed -i "s#<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\">#&\n    <uses-permission android:name=\"android.permission.$P\"/>#" "$MANIFEST"
  fi
done
sed -i 's#android:label="[^"]*"#android:label="ChessArena"#' "$MANIFEST"
[ -f windows/runner/main.cpp ] && sed -i 's#L"chess_arena"#L"ChessArena"#' windows/runner/main.cpp

# Firebase's Android SDKs need minSdk 23.
for f in android/app/build.gradle.kts android/app/build.gradle; do
  [ -f "$f" ] && sed -i -E 's/minSdk(Version)?( =)? *flutter\.minSdkVersion/minSdk\2 23/' "$f"
done

dart run flutter_launcher_icons

cat <<'MSG'

Platform folders are ready. One step left - connect your Firebase project:

  dart pub global activate flutterfire_cli
  flutterfire configure --platforms=android,windows

(This overwrites lib/firebase_options.dart.) Then publish firestore.rules in the
Firebase console, and run:  flutter run -d windows   |   flutter run -d <android-device>
MSG

# Generates the Android/Windows platform folders and applies ChessArena tweaks.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

flutter create . --project-name chess_arena --org com.chessarena --platforms=android,windows
flutter pub get

$manifest = 'android\app\src\main\AndroidManifest.xml'
$text = Get-Content $manifest -Raw
if ($text -notmatch 'android.permission.INTERNET') {
  $text = $text -replace '(<manifest xmlns:android="http://schemas.android.com/apk/res/android">)', "`$1`n    <uses-permission android:name=`"android.permission.INTERNET`"/>"
}
# Wi-Fi / Hotspot Multiplayer talks to other devices on the local network. Apps
# targeting Android 17+ need ACCESS_LOCAL_NETWORK for that (see README); older
# targets only need INTERNET, which is added above.
foreach ($p in 'ACCESS_LOCAL_NETWORK') {
  if ($text -notmatch "android.permission.$p") {
    $text = $text -replace '(<manifest xmlns:android="http://schemas.android.com/apk/res/android">)', "`$1`n    <uses-permission android:name=`"android.permission.$p`"/>"
  }
}
$text = $text -replace 'android:label="[^"]*"', 'android:label="ChessArena"'
Set-Content $manifest $text -NoNewline

$main = 'windows\runner\main.cpp'
if (Test-Path $main) {
  (Get-Content $main -Raw) -replace 'L"chess_arena"', 'L"ChessArena"' | Set-Content $main -NoNewline
}

# Firebase's Android SDKs need minSdk 23.
foreach ($f in 'android\app\build.gradle.kts', 'android\app\build.gradle') {
  if (Test-Path $f) {
    (Get-Content $f -Raw) -replace 'minSdk(Version)?(\s*=)?\s*flutter\.minSdkVersion', 'minSdk$2 23' | Set-Content $f -NoNewline
  }
}

dart run flutter_launcher_icons

Write-Host @"

Platform folders are ready. One step left - connect your Firebase project:

  dart pub global activate flutterfire_cli
  flutterfire configure --platforms=android,windows

(This overwrites lib/firebase_options.dart.) Then publish firestore.rules in the
Firebase console, and run:  flutter run -d windows   |   flutter run -d <android-device>
"@

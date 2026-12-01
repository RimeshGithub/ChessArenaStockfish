# Downloads the official Stockfish builds this app runs, from the Stockfish
# GitHub releases:
#
#   Windows : windows\stockfish\stockfish.exe
#   Android : android\app\src\main\jniLibs\arm64-v8a\libstockfish.so
#             (the Android executable, packaged as a "library" so the app can run it)
#
#   powershell -ExecutionPolicy Bypass -File tool\get_stockfish.ps1            # both
#   powershell -ExecutionPolicy Bypass -File tool\get_stockfish.ps1 -Target android
#
# Each download is about 80 MB. Stockfish is GPLv3; the licence text is saved
# next to the files. Both platforms get the same Stockfish version.

param([ValidateSet('all', 'windows', 'android')][string]$Target = 'all')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # much faster downloads

$Version = 'sf_19'
$Base = "https://github.com/official-stockfish/Stockfish/releases/download/$Version"
$root = Split-Path -Parent $PSScriptRoot

function New-TempDir {
  $d = Join-Path ([IO.Path]::GetTempPath()) "stockfish_dl_$([guid]::NewGuid().ToString('N'))"
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  return $d
}

function Install-Windows {
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x86-64' }
  $url = "$Base/stockfish-windows-$arch-universal.zip"
  $dest = Join-Path $root 'windows\stockfish'
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $tmp = New-TempDir
  try {
    Write-Host "Windows: downloading $url ..."
    Invoke-WebRequest -Uri $url -OutFile (Join-Path $tmp 'sf.zip')
    Expand-Archive -Path (Join-Path $tmp 'sf.zip') -DestinationPath $tmp -Force
    $exe = Get-ChildItem -Path $tmp -Recurse -Filter '*.exe' |
           Where-Object { $_.Name -like 'stockfish*' } | Select-Object -First 1
    if (-not $exe) { throw 'No stockfish exe found in the Windows download.' }
    Copy-Item $exe.FullName (Join-Path $dest 'stockfish.exe') -Force
    $lic = Get-ChildItem -Path $tmp -Recurse -Filter 'Copying.txt' | Select-Object -First 1
    if ($lic) { Copy-Item $lic.FullName (Join-Path $dest 'Stockfish-COPYING.txt') -Force }
    Write-Host "Windows: installed $dest\stockfish.exe"
  }
  finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

function Install-Android {
  $url = "$Base/stockfish-android-arm64-universal.tar.gz"
  $dest = Join-Path $root 'android\app\src\main\jniLibs\arm64-v8a'
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $tmp = New-TempDir
  try {
    Write-Host "Android: downloading $url ..."
    $tgz = Join-Path $tmp 'sf.tar.gz'
    Invoke-WebRequest -Uri $url -OutFile $tgz
    tar -xzf $tgz -C $tmp                      # tar.exe ships with Windows 10+
    if ($LASTEXITCODE -ne 0) { throw 'tar failed to unpack the Android download.' }
    $bin = Get-ChildItem -Path $tmp -Recurse -File |
           Where-Object { $_.Name -like 'stockfish-android-arm64*' -and $_.Extension -ne '.gz' } |
           Select-Object -First 1
    if (-not $bin) { throw 'No Stockfish binary found in the Android download.' }
    Copy-Item $bin.FullName (Join-Path $dest 'libstockfish.so') -Force
    $lic = Get-ChildItem -Path $tmp -Recurse -Filter 'Copying.txt' | Select-Object -First 1
    if ($lic) { Copy-Item $lic.FullName (Join-Path $root 'android\Stockfish-COPYING.txt') -Force }
    Write-Host "Android: installed $dest\libstockfish.so"
  }
  finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

if ($Target -in 'all', 'windows') { Install-Windows }
if ($Target -in 'all', 'android') { Install-Android }
Write-Host 'Done. Now run: flutter run'

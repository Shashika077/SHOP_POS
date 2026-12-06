# Requires Windows Developer Mode (Settings → System → For developers)
$ErrorActionPreference = "Stop"
$env:Path = "C:\flutter\bin;" + $env:Path
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
Set-Location (Split-Path $PSScriptRoot -Parent)

Write-Host "Building Windows release..."
flutter build windows --release
Write-Host "Windows bundle: build\windows\x64\runner\Release\"

Write-Host "Building Android APK..."
flutter build apk --release
Write-Host "APK: build\app\outputs\flutter-apk\app-release.apk"

# Install Cools Spot POS as a desktop app (Windows release bundle + shortcut).
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "build\windows\x64\runner\Release"
$dest = Join-Path $env:LOCALAPPDATA "CoolsSpot\POS"
$desktop = [Environment]::GetFolderPath("Desktop")
$startMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"

if (-not (Test-Path (Join-Path $src "cools_spot.exe"))) {
  throw "Release build missing. Run: flutter build windows --release"
}

New-Item -ItemType Directory -Force -Path $dest | Out-Null
Write-Host "Copying app to $dest ..."
robocopy $src $dest /MIR /NFL /NDL /NJH /NJS /nc /ns /np | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copy failed (robocopy $LASTEXITCODE)" }

$exe = Join-Path $dest "cools_spot.exe"
$shortcutPath = Join-Path $desktop "Cools Spot POS.lnk"
$w = New-Object -ComObject WScript.Shell
$sc = $w.CreateShortcut($shortcutPath)
$sc.TargetPath = $exe
$sc.WorkingDirectory = $dest
$sc.WindowStyle = 1
$sc.Description = "Cools Spot Point of Sale"
$sc.IconLocation = "$exe,0"
$sc.Save()

New-Item -ItemType Directory -Force -Path $startMenu | Out-Null
$smPath = Join-Path $startMenu "Cools Spot POS.lnk"
Copy-Item $shortcutPath $smPath -Force

# Helper launcher that also starts backend if needed
$launcher = Join-Path $dest "Start Cools Spot.bat"
@"
@echo off
title Cools Spot
cd /d "%~dp0"
start "" "cools_spot.exe"
"@ | Set-Content -Path $launcher -Encoding ASCII

Write-Host ""
Write-Host "Installed."
Write-Host "  App folder: $dest"
Write-Host "  Desktop shortcut: $shortcutPath"
Write-Host "  EXE: $exe"
Write-Host ""
Write-Host "Demo PIN: owner 1234 / cashier 0000"

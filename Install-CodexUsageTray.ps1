Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

$SourceDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$InstallDir = Join-Path $env:LOCALAPPDATA "CodexUsageTrayApp"
$Desktop = [Environment]::GetFolderPath("Desktop")
$ShortcutPath = Join-Path $Desktop "Codex Usage Tray.lnk"
$ScriptPath = Join-Path $InstallDir "CodexUsageTray.ps1"
$IconPath = Join-Path $InstallDir "CodexUsageTray.ico"

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

Copy-Item -LiteralPath (Join-Path $SourceDir "CodexUsageTray.ps1") -Destination $ScriptPath -Force
Copy-Item -LiteralPath (Join-Path $SourceDir "Start-CodexUsageTray.bat") -Destination (Join-Path $InstallDir "Start-CodexUsageTray.bat") -Force
Copy-Item -LiteralPath (Join-Path $SourceDir "README.md") -Destination (Join-Path $InstallDir "README.md") -Force

$SourceIcon = Join-Path $SourceDir "assets\CodexUsageTray.ico"
if (Test-Path -LiteralPath $SourceIcon) {
    Copy-Item -LiteralPath $SourceIcon -Destination $IconPath -Force
}

$Shell = New-Object -ComObject WScript.Shell
$Shortcut = $Shell.CreateShortcut($ShortcutPath)
$Shortcut.TargetPath = "powershell.exe"
$Shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$ScriptPath`""
$Shortcut.WorkingDirectory = $InstallDir
if (Test-Path -LiteralPath $IconPath) {
    $Shortcut.IconLocation = $IconPath
}
$Shortcut.Description = "Windows tray widget for Codex usage"
$Shortcut.Save()

Write-Host "Installed Codex Usage Tray to: $InstallDir"
Write-Host "Created desktop shortcut: $ShortcutPath"
Write-Host "Double-click the shortcut to start the tray widget."


# Codex Usage Tray for Windows

A lightweight Windows notification-area widget for OpenAI Codex usage.

It reads the local Codex CLI login file, refreshes the OAuth token when needed, fetches Codex usage, and shows session / weekly / review / credits status from the Windows tray menu.

## Features

- Windows tray icon with color-coded usage state
- Right-click menu for session, weekly, review, and credits usage
- Manual refresh
- Opens the Codex usage page
- Local log file for startup and refresh errors
- No build step and no external runtime dependencies beyond Windows PowerShell

## Requirements

- Windows 10/11
- Windows PowerShell 5.1
- Codex CLI logged in on Windows
- `%USERPROFILE%\.codex\auth.json` exists

If credentials are missing, run:

```powershell
codex login
```

## Install

From this folder:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-CodexUsageTray.ps1
```

The installer copies files to:

```text
%LOCALAPPDATA%\CodexUsageTrayApp
```

and creates a desktop shortcut:

```text
Codex Usage Tray.lnk
```

## Run Without Installing

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\CodexUsageTray.ps1
```

or double-click:

```text
Start-CodexUsageTray.bat
```

The tray icon may appear under the hidden notification-area arrow.

## Test Once

Fetch usage once and print it to the terminal:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\CodexUsageTray.ps1 -Once
```

## Uninstall

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Uninstall-CodexUsageTray.ps1
```

## Logs

Runtime logs are written to:

```text
%LOCALAPPDATA%\CodexUsageTray\tray.log
```

## Security Notes

This tool reads and refreshes Codex OAuth tokens from:

```text
%USERPROFILE%\.codex\auth.json
```

Do not share that file. Keep this widget local to machines you trust.

The usage endpoint and OAuth client id follow the behavior used by Codex CLI-compatible usage widgets. They may change if OpenAI changes the Codex backend.


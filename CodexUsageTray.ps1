param(
    [int]$RefreshSeconds = 300,
    [switch]$Once
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

$AppName = "Codex Usage Tray"
$AuthPath = Join-Path $env:USERPROFILE ".codex\auth.json"
$LocalAppData = if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    Join-Path $env:USERPROFILE "AppData\Local"
} else {
    $env:LOCALAPPDATA
}
$AppDataDir = Join-Path $LocalAppData "CodexUsageTray"
$CachePath = Join-Path $AppDataDir "usage.json"
$LogPath = Join-Path $AppDataDir "tray.log"
$ApiUrl = "https://chatgpt.com/backend-api/wham/usage"
$TokenUrl = "https://auth.openai.com/oauth/token"
$ClientId = "app_EMoamEEZ73f0CkXaXp7hrann"
$RefreshBufferSeconds = 300

function Ensure-AppDataDir {
    if (-not (Test-Path -LiteralPath $AppDataDir)) {
        New-Item -ItemType Directory -Path $AppDataDir -Force | Out-Null
    }
}

function Write-Log {
    param([string]$Message)
    try {
        Ensure-AppDataDir
        $line = "{0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    } catch {
    }
}

function ConvertFrom-Base64Url {
    param([string]$Value)
    $padded = $Value.Replace("-", "+").Replace("_", "/")
    switch ($padded.Length % 4) {
        2 { $padded += "==" }
        3 { $padded += "=" }
        1 { throw "Invalid base64url value." }
    }
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($padded))
}

function Get-JwtPayload {
    param([string]$Token)
    if ([string]::IsNullOrWhiteSpace($Token)) { return $null }
    $parts = $Token.Split(".")
    if ($parts.Count -lt 2) { return $null }
    try { ConvertFrom-Base64Url $parts[1] | ConvertFrom-Json } catch { $null }
}

function Get-JwtExpiryUnix {
    param([string]$Token)
    $payload = Get-JwtPayload $Token
    if ($null -eq $payload -or $null -eq $payload.exp) { return 0 }
    [int64]$payload.exp
}

function Get-UnixNow {
    [int64][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
}

function Read-Auth {
    if (-not (Test-Path -LiteralPath $AuthPath)) {
        throw "No Codex credentials found. Run 'codex login' first."
    }
    $auth = Get-Content -LiteralPath $AuthPath -Raw | ConvertFrom-Json
    if ($null -eq $auth.tokens -or [string]::IsNullOrWhiteSpace($auth.tokens.access_token)) {
        throw "Codex credentials are invalid. Run 'codex login' again."
    }
    $auth
}

function Save-Auth {
    param($Auth)
    $Auth.last_refresh = [DateTimeOffset]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffffffZ")
    $Auth | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $AuthPath -Encoding UTF8
}

function Refresh-AccessTokenIfNeeded {
    param($Auth)
    $expires = Get-JwtExpiryUnix $Auth.tokens.access_token
    if ($expires -ge ((Get-UnixNow) + $RefreshBufferSeconds)) { return $Auth }
    if ([string]::IsNullOrWhiteSpace($Auth.tokens.refresh_token)) {
        throw "Access token expired and no refresh token exists. Run 'codex login' again."
    }

    $body = @{
        client_id = $ClientId
        grant_type = "refresh_token"
        refresh_token = $Auth.tokens.refresh_token
        scope = "openid profile email"
    } | ConvertTo-Json -Compress

    $response = Invoke-RestMethod -Method Post -Uri $TokenUrl -ContentType "application/json" -Body $body -TimeoutSec 25
    if ([string]::IsNullOrWhiteSpace($response.access_token)) {
        throw "Token refresh returned no access token."
    }
    $Auth.tokens.access_token = $response.access_token
    if (-not [string]::IsNullOrWhiteSpace($response.refresh_token)) { $Auth.tokens.refresh_token = $response.refresh_token }
    if (-not [string]::IsNullOrWhiteSpace($response.id_token)) { $Auth.tokens.id_token = $response.id_token }
    Save-Auth $Auth
    $Auth
}

function Invoke-CodexUsageRequest {
    param($Auth)
    $headers = @{ Authorization = "Bearer $($Auth.tokens.access_token)" }
    if (-not [string]::IsNullOrWhiteSpace($Auth.tokens.account_id)) {
        $headers["chatgpt-account-id"] = $Auth.tokens.account_id
    }
    Invoke-RestMethod -Method Get -Uri $ApiUrl -Headers $headers -TimeoutSec 20
}

function Get-Number {
    param($Value, [double]$Default = 0)
    if ($null -eq $Value) { return $Default }
    try {
        $n = [double]$Value
        if ([double]::IsNaN($n) -or [double]::IsInfinity($n) -or $n -lt 0 -or $n -gt 1000000000000) { return $Default }
        [Math]::Floor($n)
    } catch { $Default }
}

function Get-Percent {
    param($Value)
    $n = [int](Get-Number $Value 0)
    if ($n -lt 0) { return 0 }
    if ($n -gt 100) { return 100 }
    $n
}

function Format-Countdown {
    param($ResetAtUnix)
    $seconds = [int64](Get-Number $ResetAtUnix 0) - (Get-UnixNow)
    if ($seconds -le 0) { return "now" }
    $days = [Math]::Floor($seconds / 86400)
    $hours = [Math]::Floor(($seconds % 86400) / 3600)
    $minutes = [Math]::Floor(($seconds % 3600) / 60)
    if ($days -gt 0) { return ("{0}d {1}h" -f $days, $hours) }
    if ($hours -gt 0) { return ("{0}h {1}m" -f $hours, $minutes) }
    return ("{0}m" -f [Math]::Max(1, $minutes))
}

function Format-PlanLabel {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return "Unknown" }
    switch ($Raw) {
        "prolite" { return "Pro Lite" }
        "pro_lite" { return "Pro Lite" }
        "pro-lite" { return "Pro Lite" }
        "self_serve_business_usage_based" { return "Business Usage Based" }
        "enterprise_cbp_usage_based" { return "Enterprise Usage Based" }
    }
    (($Raw -replace "[-_]", " ") -split " " | ForEach-Object {
        if ($_.Length -gt 0) { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }
    }) -join " "
}

function Get-PlanFromAuth {
    param($Auth)
    $payload = Get-JwtPayload $Auth.tokens.id_token
    if ($null -eq $payload) { return "Unknown" }
    $claim = $payload.'https://api.openai.com/auth'
    if ($null -ne $claim -and -not [string]::IsNullOrWhiteSpace($claim.chatgpt_plan_type)) {
        return (Format-PlanLabel $claim.chatgpt_plan_type)
    }
    "Unknown"
}

function Get-Severity {
    param([int]$Percent)
    if ($Percent -ge 90) { return "Critical" }
    if ($Percent -ge 75) { return "High" }
    if ($Percent -ge 50) { return "Mid" }
    "Low"
}

function Get-CodexUsageSummary {
    Ensure-AppDataDir
    $auth = Read-Auth
    $auth = Refresh-AccessTokenIfNeeded $auth
    $usage = Invoke-CodexUsageRequest $auth
    $usage | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $CachePath -Encoding UTF8

    $session = Get-Percent $usage.rate_limit.primary_window.used_percent
    $weekly = Get-Percent $usage.rate_limit.secondary_window.used_percent
    $sessionReset = Format-Countdown $usage.rate_limit.primary_window.reset_at
    $weeklyReset = Format-Countdown $usage.rate_limit.secondary_window.reset_at

    $hasReview = $null -ne $usage.code_review_rate_limit -and $null -ne $usage.code_review_rate_limit.primary_window
    $review = 0
    $reviewReset = ""
    if ($hasReview) {
        $review = Get-Percent $usage.code_review_rate_limit.primary_window.used_percent
        $reviewReset = Format-Countdown $usage.code_review_rate_limit.primary_window.reset_at
    }

    $additionalMax = 0
    if ($null -ne $usage.additional_rate_limits) {
        foreach ($limit in @($usage.additional_rate_limits)) {
            if ($null -eq $limit.rate_limit) { continue }
            if ((Get-Number $limit.rate_limit.primary_window.limit_window_seconds 0) -gt 0) {
                $additionalMax = [Math]::Max($additionalMax, (Get-Percent $limit.rate_limit.primary_window.used_percent))
            }
            if ((Get-Number $limit.rate_limit.secondary_window.limit_window_seconds 0) -gt 0) {
                $additionalMax = [Math]::Max($additionalMax, (Get-Percent $limit.rate_limit.secondary_window.used_percent))
            }
        }
    }

    $max = @($session, $weekly, $review, $additionalMax) | Measure-Object -Maximum | Select-Object -ExpandProperty Maximum
    $plan = if (-not [string]::IsNullOrWhiteSpace($usage.plan_type)) { Format-PlanLabel $usage.plan_type } else { Get-PlanFromAuth $auth }
    $creditsText = "Credits: n/a"
    if ($null -ne $usage.credits) {
        if ($usage.credits.unlimited -eq $true) { $creditsText = "Credits: unlimited" }
        elseif ($usage.credits.has_credits -eq $true -or $null -ne $usage.credits.balance) { $creditsText = "Credits: $($usage.credits.balance)" }
    }

    $lines = @(
        "Plan: $plan",
        "Session: $session% used, resets in $sessionReset",
        "Weekly: $weekly% used, resets in $weeklyReset"
    )
    if ($hasReview) { $lines += "Review: $review% used, resets in $reviewReset" }
    $lines += $creditsText
    $lines += "Updated: $(Get-Date -Format 'HH:mm:ss')"

    [pscustomobject]@{
        Plan = $plan
        SessionPercent = $session
        SessionReset = $sessionReset
        WeeklyPercent = $weekly
        WeeklyReset = $weeklyReset
        HasReview = $hasReview
        ReviewPercent = $review
        ReviewReset = $reviewReset
        CreditsText = $creditsText
        MaxPercent = [int]$max
        Severity = Get-Severity ([int]$max)
        ShortText = "Codex $session% / $weekly%"
        DetailText = ($lines -join [Environment]::NewLine)
    }
}

function Truncate-NotifyText {
    param([string]$Text)
    if ($Text.Length -le 63) { return $Text }
    $Text.Substring(0, 60) + "..."
}

function New-CodexTrayIcon {
    param([string]$Severity = "Low")

    $colorHex = switch ($Severity) {
        "Critical" { "#e06c75" }
        "High" { "#d19a66" }
        "Mid" { "#e5c07b" }
        "Error" { "#e06c75" }
        default { "#98c379" }
    }

    $bitmap = New-Object System.Drawing.Bitmap 64, 64
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.Clear([System.Drawing.Color]::Transparent)

    $background = [System.Drawing.ColorTranslator]::FromHtml($colorHex)
    $shadowBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(90, 0, 0, 0))
    $backgroundBrush = New-Object System.Drawing.SolidBrush $background
    $textBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(245, 18, 22, 28))
    $font = New-Object System.Drawing.Font "Segoe UI", 34, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $format = New-Object System.Drawing.StringFormat
    $format.Alignment = [System.Drawing.StringAlignment]::Center
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center

    $graphics.FillEllipse($shadowBrush, 7, 8, 50, 50)
    $graphics.FillEllipse($backgroundBrush, 6, 5, 50, 50)
    $graphics.DrawString("C", $font, $textBrush, (New-Object System.Drawing.RectangleF 5, 5, 52, 52), $format)

    $handle = $bitmap.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($handle)
    $graphics.Dispose()
    $shadowBrush.Dispose()
    $backgroundBrush.Dispose()
    $textBrush.Dispose()
    $font.Dispose()
    $format.Dispose()
    $bitmap.Dispose()
    $icon
}

function Get-CodexTrayIcon {
    param([string]$Severity = "Low")
    if (-not (Get-Variable -Name TrayIconCache -Scope Script -ErrorAction SilentlyContinue)) {
        $script:TrayIconCache = @{}
    }
    if (-not $script:TrayIconCache.ContainsKey($Severity)) {
        $script:TrayIconCache[$Severity] = New-CodexTrayIcon $Severity
    }
    $script:TrayIconCache[$Severity]
}

if ($Once) {
    try {
        $summary = Get-CodexUsageSummary
        $summary.DetailText
        exit 0
    } catch {
        Write-Log "Once error: $($_.Exception.Message)"
        Write-Error $_.Exception.Message
        exit 1
    }
}

try {
    Ensure-AppDataDir
    Write-Log "Starting tray app."

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, "Local\CodexUsageTray", [ref]$createdNew)
    if (-not $createdNew) {
        [System.Windows.Forms.MessageBox]::Show("Codex Usage Tray is already running.", $AppName, "OK", "Information") | Out-Null
        exit 0
    }

    [System.Windows.Forms.Application]::EnableVisualStyles()
    [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

    $context = New-Object System.Windows.Forms.ApplicationContext
    $notifyIcon = New-Object System.Windows.Forms.NotifyIcon
    $notifyIcon.Icon = Get-CodexTrayIcon "Low"
    $notifyIcon.Text = $AppName
    $notifyIcon.Visible = $true

    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $statusItem = $menu.Items.Add("Starting...")
    $statusItem.Enabled = $false
    $sessionItem = $menu.Items.Add("Session: --")
    $sessionItem.Enabled = $false
    $weeklyItem = $menu.Items.Add("Weekly: --")
    $weeklyItem.Enabled = $false
    $reviewItem = $menu.Items.Add("Review: --")
    $reviewItem.Enabled = $false
    $creditsItem = $menu.Items.Add("Credits: --")
    $creditsItem.Enabled = $false
    $null = $menu.Items.Add("-")
    $refreshItem = $menu.Items.Add("Refresh now")
    $usagePageItem = $menu.Items.Add("Open Codex usage page")
    $logItem = $menu.Items.Add("Open log folder")
    $null = $menu.Items.Add("-")
    $exitItem = $menu.Items.Add("Exit")
    $notifyIcon.ContextMenuStrip = $menu

    function Set-TrayError {
        param([string]$Message)
        Write-Log "Refresh error: $Message"
        $notifyIcon.Icon = Get-CodexTrayIcon "Error"
        $notifyIcon.Text = Truncate-NotifyText "Codex usage error"
        $statusItem.Text = "Error: $Message"
        $sessionItem.Text = "Session: --"
        $weeklyItem.Text = "Weekly: --"
        $reviewItem.Text = "Review: --"
        $creditsItem.Text = "Credits: --"
    }

    function Update-Tray {
        try {
            $statusItem.Text = "Refreshing..."
            [System.Windows.Forms.Application]::DoEvents()
            $summary = Get-CodexUsageSummary
            $notifyIcon.Icon = Get-CodexTrayIcon $summary.Severity
            $notifyIcon.Text = Truncate-NotifyText $summary.ShortText
            $statusItem.Text = "$($summary.Plan) - $($summary.Severity) - updated $(Get-Date -Format 'HH:mm:ss')"
            $sessionItem.Text = "Session: $($summary.SessionPercent)% used, reset $($summary.SessionReset)"
            $weeklyItem.Text = "Weekly: $($summary.WeeklyPercent)% used, reset $($summary.WeeklyReset)"
            $reviewItem.Text = if ($summary.HasReview) { "Review: $($summary.ReviewPercent)% used, reset $($summary.ReviewReset)" } else { "Review: unavailable" }
            $creditsItem.Text = $summary.CreditsText
            Write-Log "Refresh OK: $($summary.ShortText)"
        } catch {
            Set-TrayError $_.Exception.Message
        }
    }

    $refreshItem.Add_Click({ Update-Tray })
    $usagePageItem.Add_Click({ Start-Process "https://chatgpt.com/codex/settings/usage" })
    $logItem.Add_Click({ Start-Process explorer.exe -ArgumentList $AppDataDir })
    $exitItem.Add_Click({
        Write-Log "Exiting tray app."
        $notifyIcon.Visible = $false
        $notifyIcon.Dispose()
        $timer.Stop()
        $timer.Dispose()
        $mutex.ReleaseMutex() | Out-Null
        $mutex.Dispose()
        $context.ExitThread()
    })

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = [Math]::Max(30, $RefreshSeconds) * 1000
    $timer.Add_Tick({ Update-Tray })
    $timer.Start()

    Update-Tray
    $notifyIcon.BalloonTipTitle = $AppName
    $notifyIcon.BalloonTipText = "Codex usage tray is running. Right-click the tray icon for details."
    $notifyIcon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
    $notifyIcon.ShowBalloonTip(3000)

    [System.Windows.Forms.Application]::Run($context)
} catch {
    Write-Log "Fatal error: $($_.Exception.Message)"
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, $AppName, "OK", "Error") | Out-Null
    } catch {
    }
    exit 1
}

# Start Cloudflare quick tunnels for the phone scenarios and wire them in.
#
#   .\tunnels.ps1          start all containers and ensure 6 tunnels (2 providers, 2 requesters, share portal, media storage) are running, reusing existing ones
#   .\tunnels.ps1 -Fresh   stop existing tunnels and start 6 fresh tunnels
#   .\tunnels.ps1 -Stop    stop all tunnels
#
# Quick tunnel URLs change on every fresh start, so just run this again after a restart.

param(
    [switch]$Stop,
    [switch]$Fresh
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$logDir = Join-Path $root ".tunnels"
$authEnv = Join-Path $root "..\cross-provider-ekyc-auth-portal\apps\auth-service\.env"

if ($Stop) {
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host "Tunnels stopped."
    exit 0
}

# --- make sure every container is up (tunnels point at their ports) ---
Push-Location $root
try {
    docker compose up -d --build
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}

# --- find cloudflared ---
$cf = (Get-Command cloudflared -ErrorAction SilentlyContinue).Source
if (-not $cf) {
    $cf = @(
        "${env:ProgramFiles(x86)}\cloudflared\cloudflared.exe",
        "$env:ProgramFiles\cloudflared\cloudflared.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $cf) { throw "cloudflared not found. Install it: winget install Cloudflare.cloudflared" }

# --- start or reuse tunnels ---
if ($Fresh) {
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force
}
New-Item -ItemType Directory -Force $logDir | Out-Null

$tunnels = [ordered]@{
    "Apple Bank (provider)"       = 4010
    "Banana Bank (provider)"      = 4013
    "Banana Bank (requester)"     = 4011
    "Mango Insurance (requester)" = 4012
    "Share Portal (auth-web)"     = 3001
    "Media Storage (seaweedfs)"   = 9000
}

function Get-TunnelUrlFromLog {
    [OutputType([string])]
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return "" }
    $m = Select-String -Path $LogPath -Pattern "https://[a-z0-9-]+\.trycloudflare\.com" | Select-Object -First 1
    if ($m) { return [string]$m.Matches[0].Value }
    return ""
}

function Get-RunningTunnelUrl {
    [OutputType([string])]
    param(
        [int]$Port,
        [string]$LogPath
    )
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'cloudflared.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match "http://localhost:$Port(?![0-9])" })
    if ($procs.Count -eq 0) { return "" }

    $url = Get-TunnelUrlFromLog -LogPath $LogPath
    if ($url) { return $url }

    # Orphaned process without a usable URL in its log: clean it up so a fresh one can start.
    foreach ($p in $procs) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    return ""
}

# Start one tunnel and wait for its URL. No retries: if Cloudflare fails (e.g. HTTP 429),
# print the error and stop so we don't extend the rate-limit window.
function Start-QuickTunnel {
    [OutputType([string])]
    param(
        [string]$Name,
        [int]$Port
    )
    $log = Join-Path $logDir "tunnel-$Port.log"
    if (Test-Path $log) { Remove-Item $log -Force }
    $proc = Start-Process -FilePath $cf -ArgumentList "tunnel", "--url", "http://localhost:$Port" `
        -RedirectStandardError $log -RedirectStandardOutput "$log.out" -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds(40)
    while ((Get-Date) -lt $deadline -and -not $proc.HasExited) {
        Start-Sleep -Milliseconds 500
        $url = Get-TunnelUrlFromLog -LogPath $log
        if ($url) { return $url }
    }
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    $reason = ""
    if (Test-Path $log) {
        $hit = Select-String -Path $log -Pattern "429|failed|error" | Select-Object -Last 1
        if ($hit) { $reason = $hit.Line }
    }
    Write-Host "$Name tunnel failed: $reason (See $log)"
    return ""
}

$urls = @{}
$startedNew = $false
foreach ($name in $tunnels.Keys) {
    $port = $tunnels[$name]
    $log = Join-Path $logDir "tunnel-$port.log"
    $existing = Get-RunningTunnelUrl -Port $port -LogPath $log
    if ($existing) {
        $urls[$name] = $existing
        Write-Host "$name -> $existing (reused)"
        continue
    }
    if ($startedNew) {
        Start-Sleep -Seconds 5 # gap between new requests to Cloudflare
    }
    $url = Start-QuickTunnel -Name $name -Port $port
    if (-not $url) {
        exit 1
    }
    $urls[$name] = $url
    $startedNew = $true
    Write-Host "$name -> $url"
}

$apple = $urls["Apple Bank (provider)"]
$bananaProv = $urls["Banana Bank (provider)"]
$bananaReq = $urls["Banana Bank (requester)"]
$mango = $urls["Mango Insurance (requester)"]
$portal = $urls["Share Portal (auth-web)"]
$media = $urls["Media Storage (seaweedfs)"]
$appleLink = "$apple/app"
$bananaLink = "$bananaProv/app"

# --- wire Share Portal and Media Storage tunnel URLs into .env ---
$envFile = Join-Path $root ".env"
$oldLines = if (Test-Path $envFile) { @(Get-Content $envFile) } else { @() }
$targetPortalLine = "PORTAL_PUBLIC_URL=$portal"
$targetMediaLine = "MEDIA_PUBLIC_URL=$media"
$currentPortalLine = $oldLines | Where-Object { $_ -match '^PORTAL_PUBLIC_URL=' } | Select-Object -First 1
$currentMediaLine = $oldLines | Where-Object { $_ -match '^MEDIA_PUBLIC_URL=' } | Select-Object -First 1
if ($currentPortalLine -ne $targetPortalLine -or $currentMediaLine -ne $targetMediaLine) {
    $lines = @(
        $oldLines | Where-Object { $_ -notmatch '^(PORTAL_PUBLIC_URL|MEDIA_PUBLIC_URL)=' }
    ) + $targetPortalLine + $targetMediaLine
    # UTF-8 without BOM: a BOM would break the first variable for docker compose.
    [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
    Push-Location $root
    try { docker compose up -d auth-service banana-web mango-web } finally { Pop-Location }
}

# --- Auth Service: provider deeplinks (where tapping a bank in the list opens) ---
$db = @{}
Get-Content $authEnv | Where-Object { $_ -match '^(DATABASE_\w+)=(.*)$' } | ForEach-Object {
    $db[$Matches[1]] = $Matches[2].Trim('"', "'")
}
$psql = (Get-Command psql -ErrorAction SilentlyContinue).Source
if ($psql) {
    $env:PGPASSWORD = $db["DATABASE_PASSWORD"]
    & $psql -h $db["DATABASE_HOST"] -p $db["DATABASE_PORT"] -U $db["DATABASE_USER"] -d $db["DATABASE_NAME"] `
        -c "UPDATE member SET deeplink_scheme = '$appleLink' WHERE member_code = 'APPLE_BANK';" `
        -c "UPDATE member SET deeplink_scheme = '$bananaLink' WHERE member_code = 'BANANA_BANK';"
    Remove-Item Env:PGPASSWORD
} else {
    Write-Host "psql not found. Set the deeplinks by hand in the Auth Service backoffice: APPLE_BANK $appleLink, BANANA_BANK $bananaLink"
}

# --- summary ---
Write-Host ""
Write-Host "Providers"
Write-Host "  Apple Bank:      $apple"
Write-Host "  Banana Bank:     $bananaProv"
Write-Host "Requesters"
Write-Host "  Banana Bank:     $bananaReq"
Write-Host "  Mango Insurance: $mango"
Write-Host "Share Portal"
Write-Host "  Auth Web:        $portal"
Write-Host "Media Storage"
Write-Host "  SeaweedFS S3:    $media"
Write-Host ""
Write-Host "Stop tunnels: .\tunnels.ps1 -Stop"

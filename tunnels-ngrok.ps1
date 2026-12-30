# Start ngrok HTTPS tunnels for the phone scenarios and wire them in.
#
#   .\tunnels-ngrok.ps1          start all containers and ensure 4 tunnels (2 providers, 2 requesters) are running, reusing existing ones
#   .\tunnels-ngrok.ps1 -Fresh   stop existing ngrok agent and start 4 fresh tunnels
#   .\tunnels-ngrok.ps1 -Stop    stop ngrok tunnels
#
# Requires an ngrok authtoken (configured via `ngrok config add-authtoken <token>`,
# `.\ngrok.yml`, or `$env:NGROK_AUTHTOKEN`).
# Note: Free ngrok plans may limit the number of simultaneous endpoints and show a
# "Visit site" interstitial page the first time each domain opens.

param(
    [switch]$Stop,
    [switch]$Fresh
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$logDir = Join-Path $root ".tunnels"
$authEnv = Join-Path $root "..\cross-provider-ekyc-auth-portal\apps\auth-service\.env"
$ngrokApiUrl = "http://127.0.0.1:4040/api/tunnels"

if ($Stop) {
    Get-Process ngrok -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host "ngrok tunnels stopped."
    exit 0
}

# --- make sure every container is up (tunnels point at their ports) ---
Push-Location $root
try { docker compose up -d } finally { Pop-Location }

# --- find ngrok ---
function Find-NgrokExecutable {
    [OutputType([string])]
    param()
    $cmd = (Get-Command ngrok -ErrorAction SilentlyContinue).Source
    if ($cmd) { return [string]$cmd }
    $fallback = @(
        "$env:LOCALAPPDATA\Microsoft\WindowsApps\ngrok.exe",
        "$env:ProgramFiles\ngrok\ngrok.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($fallback) { return [string]$fallback }
    throw "ngrok not found. Install it: winget install ngrok.ngrok"
}

function Resolve-BaseNgrokConfig {
    [OutputType([string])]
    param(
        [string]$NgrokExe,
        [string]$RepoRoot
    )
    $localCfg = Join-Path $RepoRoot "ngrok.yml"
    if (Test-Path $localCfg) {
        return $localCfg
    }
    $checkOut = (& $NgrokExe config check 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and $checkOut -match 'Valid configuration file at (.+)') {
        return $Matches[1].Trim()
    }
    return ""
}

function Write-NgrokEndpointsConfig {
    [OutputType([string])]
    param(
        [System.Collections.Specialized.OrderedDictionary]$TunnelMap,
        [string]$OutputPath
    )
    $yamlLines = New-Object System.Collections.Generic.List[string]
    $yamlLines.Add('version: "3"')
    $yamlLines.Add('endpoints:')
    foreach ($label in $TunnelMap.Keys) {
        $entry = $TunnelMap[$label]
        $yamlLines.Add("  - name: $($entry.Endpoint)")
        $yamlLines.Add('    upstream:')
        $yamlLines.Add("      url: $($entry.Port)")
    }
    [System.IO.File]::WriteAllLines($OutputPath, $yamlLines.ToArray(), (New-Object System.Text.UTF8Encoding $false))
    return $OutputPath
}

function Get-RunningNgrokUrls {
    [OutputType([hashtable])]
    param(
        [System.Collections.Specialized.OrderedDictionary]$TunnelMap,
        [string]$ApiUrl
    )
    $found = @{}
    try {
        $resp = Invoke-RestMethod -Uri $ApiUrl -TimeoutSec 2 -ErrorAction Stop
    } catch {
        return $found
    }
    if (-not $resp -or -not $resp.tunnels) { return $found }

    foreach ($label in $TunnelMap.Keys) {
        $entry = $TunnelMap[$label]
        $epName = [string]$entry.Endpoint
        $port = [int]$entry.Port
        $match = $resp.tunnels | Where-Object {
            $_.public_url -like "https://*" -and (
                $_.name -eq $epName -or
                ($_.config -and $_.config.addr -match "(localhost|127\.0\.0\.1):$port(?![0-9])")
            )
        } | Select-Object -First 1
        if ($match) {
            $found[$label] = [string]$match.public_url
        }
    }
    return $found
}

function Get-NgrokLogError {
    [OutputType([string])]
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return "" }
    $hit = Select-String -Path $LogPath -Pattern "ERR_NGROK|lvl=eror|lvl=crit|error|failed" | Select-Object -Last 1
    if ($hit) { return [string]$hit.Line }
    $tail = Get-Content -Path $LogPath -Tail 5 -ErrorAction SilentlyContinue
    return ($tail -join " | ")
}

function Start-NgrokTunnels {
    [OutputType([hashtable])]
    param(
        [string]$NgrokExe,
        [System.Collections.Specialized.OrderedDictionary]$TunnelMap,
        [string]$BaseConfigPath,
        [string]$GeneratedConfigPath,
        [string]$LogPath,
        [string]$ApiUrl
    )
    if (Test-Path $LogPath) { Remove-Item $LogPath -Force }

    $endpointNames = @()
    foreach ($label in $TunnelMap.Keys) {
        $endpointNames += [string]$TunnelMap[$label].Endpoint
    }

    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("start")
    foreach ($ep in $endpointNames) {
        $argList.Add($ep)
    }
    if ($BaseConfigPath) {
        $argList.Add("--config")
        $argList.Add("`"$BaseConfigPath`"")
    }
    $argList.Add("--config")
    $argList.Add("`"$GeneratedConfigPath`"")
    $argList.Add("--log")
    $argList.Add("`"$LogPath`"")
    $argList.Add("--log-format")
    $argList.Add("logfmt")

    $proc = Start-Process -FilePath $NgrokExe -ArgumentList $argList.ToArray() `
        -RedirectStandardError "$LogPath.err" -RedirectStandardOutput "$LogPath.out" -WindowStyle Hidden -PassThru

    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline -and -not $proc.HasExited) {
        Start-Sleep -Milliseconds 500
        $running = Get-RunningNgrokUrls -TunnelMap $TunnelMap -ApiUrl $ApiUrl
        if ($running.Count -eq $TunnelMap.Count) {
            return $running
        }
    }

    $reason = Get-NgrokLogError -LogPath $LogPath
    if (-not $reason -and (Test-Path "$LogPath.err")) {
        $reason = (Get-Content -Path "$LogPath.err" -Tail 5 -ErrorAction SilentlyContinue) -join " | "
    }
    if (-not $proc.HasExited) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }
    throw "ngrok could not start all $($TunnelMap.Count) tunnels. $reason (See $LogPath)"
}

$ngrok = Find-NgrokExecutable

# --- start or reuse tunnels ---
if ($Fresh) {
    Get-Process ngrok -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 500
}
New-Item -ItemType Directory -Force $logDir | Out-Null

$tunnels = [ordered]@{
    "Apple Bank (provider)"       = @{ Endpoint = "apple";           Port = 4010 }
    "Banana Bank (provider)"      = @{ Endpoint = "banana-provider"; Port = 4013 }
    "Banana Bank (requester)"     = @{ Endpoint = "banana";          Port = 4011 }
    "Mango Insurance (requester)" = @{ Endpoint = "mango";           Port = 4012 }
}

$urls = Get-RunningNgrokUrls -TunnelMap $tunnels -ApiUrl $ngrokApiUrl
if ($urls.Count -eq $tunnels.Count) {
    foreach ($name in $tunnels.Keys) {
        Write-Host "$name -> $($urls[$name]) (reused)"
    }
} else {
    # ngrok free plan only allows one agent session; restart cleanly if incomplete.
    $existingNgrok = Get-Process ngrok -ErrorAction SilentlyContinue
    if ($existingNgrok) {
        $existingNgrok | Stop-Process -Force
        Start-Sleep -Milliseconds 500
    }

    $baseConfig = Resolve-BaseNgrokConfig -NgrokExe $ngrok -RepoRoot $root
    if (-not $baseConfig -and -not $env:NGROK_AUTHTOKEN) {
        throw "No ngrok config or NGROK_AUTHTOKEN found. Run: ngrok config add-authtoken <your-token>"
    }

    $generatedConfig = Write-NgrokEndpointsConfig -TunnelMap $tunnels -OutputPath (Join-Path $logDir "ngrok-demo.yml")
    $ngrokLog = Join-Path $logDir "ngrok.log"

    $urls = Start-NgrokTunnels `
        -NgrokExe $ngrok `
        -TunnelMap $tunnels `
        -BaseConfigPath $baseConfig `
        -GeneratedConfigPath $generatedConfig `
        -LogPath $ngrokLog `
        -ApiUrl $ngrokApiUrl

    foreach ($name in $tunnels.Keys) {
        Write-Host "$name -> $($urls[$name])"
    }
}

$apple = $urls["Apple Bank (provider)"]
$bananaProv = $urls["Banana Bank (provider)"]
$banana = $urls["Banana Bank (requester)"]
$mango = $urls["Mango Insurance (requester)"]
$appleLink = "$apple/app"
$bananaLink = "$bananaProv/app"

# --- the share portal is not tunnelled any more: drop an old PORTAL_PUBLIC_URL ---
$envFile = Join-Path $root ".env"
$oldLines = @(Get-Content $envFile)
$lines = @($oldLines | Where-Object { $_ -notmatch '^PORTAL_PUBLIC_URL=' })
if ($lines.Count -ne $oldLines.Count) {
    # UTF-8 without BOM: a BOM would break the first variable for docker compose.
    [System.IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object System.Text.UTF8Encoding $false))
    Push-Location $root
    try { docker compose up -d banana-web } finally { Pop-Location }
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
Write-Host "  Banana Bank:     $banana   (bank list: Apple Bank)"
Write-Host "  Mango Insurance: $mango   (bank list: Apple Bank, Banana Bank)"
Write-Host ""
Write-Host "Web to app (laptop + phone): laptop opens a requester, phone opens a provider /app and scans"
Write-Host "App to app (one phone):      phone opens a requester, taps a bank in the list"
Write-Host ""
Write-Host "Stop tunnels: .\tunnels-ngrok.ps1 -Stop"

[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Binary,
    [string] $ScratchRoot = [IO.Path]::GetTempPath(),
    [ValidateSet(0, 1, 31)] [int] $RetryAfterSeconds = 0,
    [switch] $StartupOnly
)

$ErrorActionPreference = 'Stop'
$exe = (Resolve-Path -LiteralPath $Binary).ProviderPath
$node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
$scratch = (Resolve-Path -LiteralPath $ScratchRoot).ProviderPath
$root = (New-Item -ItemType Directory -Path (Join-Path $scratch ('recovery-desktop-' + [Guid]::NewGuid().ToString('N')))).FullName
$state = Join-Path $root 'state'
$homeDir = Join-Path $root 'home'
$codex = Join-Path $homeDir '.codex'
$appData = Join-Path $homeDir 'Roaming'
$localData = Join-Path $homeDir 'Local'
$tempDir = Join-Path $root 'temp'
foreach ($dir in @($state, $codex, $appData, $localData, $tempDir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}

function New-LoopbackPort {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try { return $listener.LocalEndpoint.Port } finally { $listener.Stop() }
}

$port = New-LoopbackPort
do { $guard = New-LoopbackPort } while ($guard -eq $port)
do { $launcherGuard = New-LoopbackPort } while ($launcherGuard -in @($port, $guard))
$log = Join-Path $root 'fixture.log'
$process = $null
$fixtureScript = Join-Path $PSScriptRoot 'Recovery-Desktop-Fixture.mjs'
$fixture = Start-Process -FilePath $node -ArgumentList ('"{0}" {1}' -f $fixtureScript, $RetryAfterSeconds) -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru

function Start-IsolatedDesktop {
    $start = [Diagnostics.ProcessStartInfo]::new($exe)
    $start.UseShellExecute = $false
    $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    $start.WorkingDirectory = Split-Path -Parent $exe
    $start.Environment.Clear()
    foreach ($key in @('SystemRoot', 'WINDIR', 'COMSPEC', 'PATH', 'PATHEXT', 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'ProgramData', 'SystemDrive', 'USERNAME')) {
        $value = [Environment]::GetEnvironmentVariable($key)
        if ($value) { $start.Environment[$key] = $value }
    }
    $start.Environment['TEMP'] = $tempDir
    $start.Environment['TMP'] = $tempDir
    $start.Environment['HOME'] = $homeDir
    $start.Environment['USERPROFILE'] = $homeDir
    $start.Environment['APPDATA'] = $appData
    $start.Environment['LOCALAPPDATA'] = $localData
    $start.Environment['WEBVIEW2_USER_DATA_FOLDER'] = Join-Path $localData 'WebView'
    $start.Environment['CODEX_PLUS_TEST_SANDBOX'] = $root
    $start.Environment['CODEX_HOME'] = $codex
    $start.Environment['CODEX_SQLITE_HOME'] = $codex
    $start.Environment['CODEX_PLUS_STATE_DIR'] = $state
    $start.Environment['CODEX_PLUS_PROTOCOL_PROXY_PORT'] = [string] $port
    $start.Environment['CODEX_PLUS_MANAGER_GUARD_PORT'] = [string] $guard
    $start.Environment['CODEX_PLUS_LAUNCHER_GUARD_PORT'] = [string] $launcherGuard
    $start.Environment['NO_PROXY'] = '*'
    $start.Environment['CODEX_PLUS_PROXY'] = 'direct'
    [Diagnostics.Process]::Start($start)
}

function Wait-IsolatedGateway($App) {
    for ($i = 0; $i -lt 80; $i++) {
        if ($App.HasExited) { throw "Isolated manager exited: $($App.ExitCode)" }
        if (Get-NetTCPConnection -State Listen -LocalPort $port -OwningProcess $App.Id -ErrorAction SilentlyContinue) {
            return
        }
        Start-Sleep -Milliseconds 250
    }
    throw "No gateway listener owned by the isolated manager. Diagnostics: $root"
}

try {
    for ($i = 0; $i -lt 60; $i++) {
        if ($fixture.HasExited) { throw 'Fixture did not start' }
        $header = Get-Content -LiteralPath $log -TotalCount 1 -ErrorAction SilentlyContinue
        if ($header -match '^READY (\d+)$') { $relayPort = [int] $Matches[1]; break }
        Start-Sleep -Milliseconds 150
    }
    if (-not $relayPort) { throw 'No upstream fixture port' }
    $clientToken = 'fixture-local-client-only'
    $upstreamToken = 'fixture-upstream-only'
    $ciphertext = 'fixture-ciphertext'
    $prompt = 'desktop-user-message-fixture'
    $summary = 'desktop-reasoning-summary-fixture'
    @{
        version = 3
        providers = @(@{
            enabled = $true
            owner = 'codex'
            proxy = 'direct'
            relay = @{
                id = 'desktopfixture'; name = 'Desktop fixture'; protocol = 'responses'; relayMode = 'pureApi'
                upstreamBaseUrl = "http://127.0.0.1:$relayPort/v1"; apiKey = $upstreamToken
                model = 'gpt-5.4'; modelList = 'gpt-5.4'; noAuth = $true
            }
        })
        bindings = @{ codex = @{ enabled = $true; model = 'desktopfixture/gpt-5.4'; token = $clientToken } }
    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $state 'gateway.json') -Encoding utf8
    @{
        updateAutoCheck = $false
        updateAutoDownload = $false
        protocolProxyAutoRetry = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $state 'settings.json') -Encoding utf8
    $thread = [Guid]::NewGuid().ToString()
    $inputBody = @{
        model = 'desktopfixture/gpt-5.4'
        stream = $true
        input = @(
            @{
                type = 'reasoning'; id = 'rs_desktop'; encrypted_content = $ciphertext
                summary = @(@{ type = 'summary_text'; text = $summary })
            }
            @{ type = 'message'; role = 'user'; content = @(@{ type = 'input_text'; text = $prompt }) }
        )
    } | ConvertTo-Json -Depth 15 -Compress

    $seenPids = @()
    foreach ($expected in @(2, 3)) {
        @{
            status = 'fixture'; message = 'No Codex debug target'; started_at_ms = 0
            debug_port = 0; helper_port = $port
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $state 'latest-status.json') -Encoding utf8
        $process = Start-IsolatedDesktop
        $seenPids += $process.Id
        Wait-IsolatedGateway $process
        if ($StartupOnly) {
            Write-Output "Isolated manager started its own gateway (PID $($process.Id)). Evidence: $root"
            return
        }
        $response = Invoke-WebRequest -NoProxy -SkipHttpErrorCheck -TimeoutSec 25 -Uri "http://127.0.0.1:$port/gw/codex/v1/responses" -Method Post `
            -Headers @{ Authorization = "Bearer $clientToken"; 'thread-id' = $thread } `
            -ContentType 'application/json' -Body $inputBody
        $events = @($response.Content -split '\r?\n' | Where-Object { $_.StartsWith('data: {') } |
            ForEach-Object { ConvertFrom-Json -InputObject $_.Substring(6) })
        $requests = @(Get-Content -LiteralPath $log | Select-Object -Skip 1 | ForEach-Object { ConvertFrom-Json -InputObject $_ })
        if ($RetryAfterSeconds -eq 31) {
            if ($response.StatusCode -ne 200 -or $requests.Count -ne 1 -or -not $requests[0].original -or
                $requests[0].thread -cne $thread -or @($events | Where-Object {
                    $_.type -ceq 'response.failed' -and $_.response.id -ceq 'resp_desktop_original' -and
                    $_.response.error.code -ceq 'invalid_encrypted_content'
                }).Count -ne 1 -or @($events | Where-Object type -CEQ 'response.completed').Count -gt 0 -or
                (Test-Path -LiteralPath (Join-Path $state "portable-mode-v1/$thread"))) {
                throw "Over-budget Retry-After did not return just the original attempt. Diagnostics: $root"
            }
            Write-Output "Desktop honored the 31-second Retry-After budget: one upstream request and the original error. Evidence: $root"
            return
        }
        if ($response.StatusCode -ne 200 -or @($events | Where-Object {
            $_.type -ceq 'response.completed' -and $_.response.id -ceq 'resp_desktop_fixture'
        }).Count -ne 1 -or $response.Content -match 'resp_desktop_original|discard partial|invalid_encrypted_content' -or
        @($events | Where-Object type -In @('response.failed', 'response.incomplete', 'error')).Count -gt 0) {
            throw "Did not receive just the recovered response. Diagnostics: $root"
        }
        if ($requests.Count -ne $expected -or -not $requests[0].original -or
            @($requests | Where-Object thread -CNE $thread).Count -gt 0 -or
            @($requests | Select-Object -Skip 1 | Where-Object original).Count -gt 0) {
            throw "Unexpected retry sequence. Diagnostics: $root"
        }
        if ($RetryAfterSeconds -eq 1 -and
            ($requests[1].receivedAt - $requests[0].failedAt) -lt 950) {
            throw "Gateway retried before the advertised one-second delay. Diagnostics: $root"
        }
        $marker = Get-Item -LiteralPath (Join-Path $state "portable-mode-v1/$thread")
        if ($marker.Length -ne 0) { throw 'Invalid Portable Mode marker' }
        if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(3000)) {
            $process.Kill()
            $process.WaitForExit()
        }
        $process.Dispose()
        $process = $null
    }
    if ($seenPids[0] -eq $seenPids[1]) { throw 'Expected two distinct manager processes' }
    $diagnostics = Get-Content -LiteralPath (Join-Path $state 'codex-plus.log') -Raw
    foreach ($sensitive in @($clientToken, $upstreamToken, $ciphertext, $prompt, $summary)) {
        if ($diagnostics.Contains($sensitive)) { throw 'Synthetic sensitive input appeared in manager diagnostics' }
    }
    Write-Output "Desktop gateway restart passed (PIDs $($seenPids -join ', '); upstream requests 2 then 1). Evidence: $root"
} finally {
    if ($process) {
        if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
    if (-not $fixture.HasExited) { Stop-Process -InputObject $fixture }
    $fixture.Dispose()
}

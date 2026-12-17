[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Binary,
    [Parameter(Mandatory)] [string] $IsolatedHome,
    [Parameter(Mandatory)] [string] $WorkingDirectory,
    [string] $ApiKeyEnvironmentVariable = 'PORTABLE_E2E_API_KEY'
)

$ErrorActionPreference = 'Stop'
$binaryPath = (Resolve-Path -LiteralPath $Binary).ProviderPath
$homePath = (Resolve-Path -LiteralPath $IsolatedHome).ProviderPath
$workingPath = (Resolve-Path -LiteralPath $WorkingDirectory).ProviderPath
$apiKey = [Environment]::GetEnvironmentVariable($ApiKeyEnvironmentVariable, 'Process')
if ([string]::IsNullOrWhiteSpace($apiKey)) { throw 'The test API key environment variable is unset.' }
if (-not (Test-Path -LiteralPath (Join-Path $homePath 'config.toml'))) {
    throw 'An isolated runtime configuration is required.'
}

function Invoke-TestTurn([string] $Prompt, [string] $ThreadId) {
    $start = [Diagnostics.ProcessStartInfo]::new($binaryPath)
    $start.WorkingDirectory = $workingPath
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.Environment['CODEX_HOME'] = $homePath
    $start.Environment['OPENAI_API_KEY'] = $apiKey
    $start.ArgumentList.Add('exec')
    if ($ThreadId) {
        $start.ArgumentList.Add('resume')
        $start.ArgumentList.Add($ThreadId)
    } else {
        $start.ArgumentList.Add('--sandbox')
        $start.ArgumentList.Add('read-only')
    }
    $start.ArgumentList.Add('--json')
    $start.ArgumentList.Add('--skip-git-repo-check')
    $start.ArgumentList.Add($Prompt)
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    try {
        $null = $process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(1000)) {
            if ($clock.Elapsed.TotalMinutes -ge 5) {
                $process.Kill($true)
                $process.WaitForExit()
                throw 'Live runtime test timed out.'
            }
        }
        $output = $stdout.GetAwaiter().GetResult()
        $null = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) {
            throw "Live runtime exited with code $($process.ExitCode); raw output was suppressed."
        }
        $events = @($output -split '\r?\n' | Where-Object { $_.Trim() } | ForEach-Object {
            ConvertFrom-Json -InputObject $_
        })
        if ($events | Where-Object { $_.type -eq 'error' -or $_.type -eq 'turn.failed' }) {
            throw 'Live runtime reported a failed turn; raw output was suppressed.'
        }
        return $events
    } finally {
        $process.Dispose()
    }
}

function Find-ChildRollout([string] $ParentThreadId) {
    $sessions = Join-Path $homePath 'sessions'
    $children = @(Get-ChildItem -LiteralPath $sessions -Filter 'rollout-*.jsonl' -File -Recurse |
        Where-Object LastWriteTimeUtc -ge $testStarted |
        Where-Object {
            $line = Get-Content -LiteralPath $_.FullName -TotalCount 1
            if (-not $line) { return $false }
            $meta = (ConvertFrom-Json -InputObject $line).payload
            $spawn = $meta.source.subagent.thread_spawn
            $spawn.parent_thread_id -eq $ParentThreadId -and $spawn.agent_path -eq '/root/wire_child'
        })
    if ($children.Count -ne 1) {
        throw 'Expected one persisted child for the smoke test.'
    }
    return $children[0].FullName
}

function Assert-ChildReply([string] $Path, [int] $AfterLine, [string] $Expected) {
    $lines = @(Get-Content -LiteralPath $Path)
    foreach ($line in ($lines | Select-Object -Skip $AfterLine)) {
        if (-not $line) { continue }
        $record = ConvertFrom-Json -InputObject $line
        if ($record.type -eq 'event_msg' -and $record.payload.type -eq 'task_complete' -and
            ([string] $record.payload.last_agent_message).Trim() -ceq $Expected) {
            return $lines.Count
        }
    }
    throw 'The child did not complete with the expected exact response.'
}

$testStarted = [DateTime]::UtcNow
$initial = Invoke-TestTurn @'
This is a transport smoke test. Use agents.spawn_agent to start exactly one worker
with task_name wire_child, agent_type worker, fork_turns none, and message
"Reply with exactly PORTABLE_WIRE_CHILD_OK. Keep the session available for follow-up."
Wait for its actual reply. Do not close it. Your final answer must contain
PORTABLE_WIRE_CHILD_OK and its agent path. Do not change any files.
'@
$thread = @($initial | Where-Object type -eq 'thread.started')[0].thread_id
if (-not $thread) { throw 'No parent thread was created.' }
$child = Find-ChildRollout $thread
$afterInitial = Assert-ChildReply $child 0 'PORTABLE_WIRE_CHILD_OK'
Write-Output "Initial child turn passed. Parent thread: $thread"

$null = Invoke-TestTurn -ThreadId $thread -Prompt @'
Continue the transport test using the same existing wire_child. First use
agents.send_message to send exactly PARENT_MESSAGE_TOKEN_7K. Then use
agents.followup_task to ask it to reply with the token it just received followed
by FOLLOWUP_TOKEN_9M. Wait for its actual response and echo both tokens in your
final answer. Do not start a new child and do not change any files.
'@
if ((Find-ChildRollout $thread) -ne $child) {
    throw 'The resumed test did not keep the same child.'
}
$null = Assert-ChildReply $child $afterInitial 'PARENT_MESSAGE_TOKEN_7K FOLLOWUP_TOKEN_9M'
Write-Output 'Resumed child turn passed. Inspect the wire probe to verify user messages without encrypted parts.'

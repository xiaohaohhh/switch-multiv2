[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Binary,
    [Parameter(Mandatory)] [string] $IsolatedHome,
    [Parameter(Mandatory)] [string] $WorkingDirectory,
    [Parameter(Mandatory)] [string] $ProbeLog,
    [Parameter(Mandatory)] [string] $ChildModel,
    [switch] $ExpectUnknownTarget,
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
$probePath = (Resolve-Path -LiteralPath $ProbeLog).ProviderPath
$probeStart = @(Get-Content -LiteralPath $probePath).Count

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
function Read-TestRequests {
    Get-Content -LiteralPath $probePath | Select-Object -Skip $probeStart |
        Where-Object { $_.StartsWith('{') } | ForEach-Object { ConvertFrom-Json -InputObject $_ } |
        Where-Object event -eq 'request'
}

if ($ExpectUnknownTarget) {
    $events = Invoke-TestTurn 'Try agents.prepare_agent_spawn for wire_child. Do not spawn a child.'
    $expectedReply = @($events | Where-Object {
        $_.type -eq 'item.completed' -and $_.item.type -eq 'agent_message' -and
        $_.item.text.Trim() -ceq 'UNKNOWN_TARGET_RETAINED_ENCRYPTED'
    })
    $requests = @(Read-TestRequests)
    $tools = @($requests | ForEach-Object { $_.tools })
    if ($expectedReply.Count -ne 1 -or @($requests | Where-Object model -CEQ $ChildModel).Count -gt 0 -or
        @($tools | Where-Object { $_.name.EndsWith('_plaintext') }).Count -gt 0) {
        throw 'Unknown recipient did not stay on the encrypted path.'
    }
    foreach ($name in @('spawn_agent', 'send_message', 'followup_task')) {
        if (@($tools | Where-Object { $_.name -eq $name -and $_.messageEncrypted }).Count -eq 0) {
            throw "Expected encrypted schema for $name."
        }
    }
    Write-Output 'Unknown target rejected plaintext preparation; encrypted schemas remained and no child was started.'
    return
}

$initial = Invoke-TestTurn @'
This is a transport smoke test. First use agents.prepare_agent_spawn with
task_name wire_child, agent_type worker, and fork_turns none. Then use the returned
profile with agents.spawn_agent_plaintext to start exactly one worker with message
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
agents.prepare_agent_target for /root/wire_child. Use the returned profile with
agents.send_message_plaintext to send exactly PARENT_MESSAGE_TOKEN_7K. Then use
agents.followup_task_plaintext with that profile to ask it to reply with the token
it just received followed by FOLLOWUP_TOKEN_9M. Wait for its actual response and echo both tokens in your
final answer. Do not start a new child and do not change any files.
'@
if ((Find-ChildRollout $thread) -ne $child) {
    throw 'The resumed test did not keep the same child.'
}
$null = Assert-ChildReply $child $afterInitial 'PARENT_MESSAGE_TOKEN_7K FOLLOWUP_TOKEN_9M'
Write-Output 'Resumed child turn passed.'

$requests = @(Read-TestRequests)
foreach ($marker in @('PORTABLE_WIRE_CHILD_OK', 'PARENT_MESSAGE_TOKEN_7K', 'FOLLOWUP_TOKEN_9M')) {
    $items = @($requests | Where-Object model -CEQ $ChildModel | ForEach-Object { $_.input } |
        Where-Object { $_.markers -ccontains $marker })
    $portable = @($items | Where-Object {
        $_.type -eq 'message' -and $_.role -eq 'user' -and
        @($_.contentTypes).Count -eq 1 -and $_.contentTypes[0] -eq 'input_text' -and
        -not $_.hasEncryptedContent
    })
    if ($portable.Count -eq 0 -or @($items | Where-Object {
        $_.type -eq 'agent_message' -or $_.hasEncryptedContent
    }).Count -gt 0) {
        throw "Expected a portable user message without an encrypted part for $marker."
    }
}
foreach ($name in @('spawn_agent', 'send_message', 'followup_task')) {
    $encrypted = @($requests | ForEach-Object { $_.tools } |
        Where-Object { $_.name -eq $name -and $_.messageEncrypted -and $_.boundProfiles -eq 0 })
    $bound = @($requests | ForEach-Object { $_.tools } |
        Where-Object {
            $_.name -eq "${name}_plaintext" -and -not $_.messageEncrypted -and $_.boundProfiles -gt 0
        })
    if ($encrypted.Count -eq 0 -or $bound.Count -eq 0) {
        throw "Expected both encrypted and capability-bound plaintext schemas for $name."
    }
}
Write-Output 'Wire checks passed: original encrypted schemas retained; three portable messages reached the child.'

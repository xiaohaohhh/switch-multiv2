[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$patch = Join-Path $PSScriptRoot 'codex-v2-message-delivery.patch'
$apply = Join-Path $PSScriptRoot 'Apply-Codex-MessageDelivery.ps1'

git -C $root diff --quiet
if ($LASTEXITCODE -ne 0) {
    throw 'Source checkout must be clean before message-delivery patch verification.'
}

& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoLogo -NoProfile -File $apply -Source $root
if ($LASTEXITCODE -ne 0) {
    throw 'Message-delivery patch application failed.'
}

git -C $root diff --check
if ($LASTEXITCODE -ne 0) {
    throw 'Message-delivery patch introduced whitespace errors.'
}

$files = git -C $root diff --name-only
if ($files.Count -lt 10) {
    throw 'Expected the full producer, routing, config, and persistence patch.'
}

$requiredFiles = @(
    'codex-rs/features/src/feature_configs.rs',
    'codex-rs/core/src/config/mod.rs',
    'codex-rs/core/src/tools/handlers/multi_agents_spec.rs',
    'codex-rs/core/src/tools/handlers/multi_agents_v2.rs',
    'codex-rs/core/src/protocol.rs',
    'codex-rs/protocol/src/protocol.rs'
)
foreach ($relative in $requiredFiles) {
    if ($files -notcontains $relative) {
        throw "Message-delivery patch is missing $relative."
    }
}

$joined = ($files | ForEach-Object { Get-Content -LiteralPath (Join-Path $root $_) -Raw }) -join "`n"
foreach ($marker in @(
    'MultiAgentV2MessageDelivery',
    'message_delivery',
    'portable_plaintext',
    'new_portable_plaintext',
    'ResponseItem::Message'
)) {
    if ($joined -notmatch [regex]::Escape($marker)) {
        throw "Message-delivery patch is missing semantic marker $marker."
    }
}

git -C $root apply --reverse --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Message-delivery patch cannot be reversed cleanly.'
}
git -C $root apply --reverse -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Message-delivery patch cleanup failed.'
}
Write-Output 'Codex message-delivery patch verification passed.'

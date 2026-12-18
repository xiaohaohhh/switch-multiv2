[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$patch = Join-Path $PSScriptRoot 'codex-v2-portable-message-delivery.patch'
$apply = Join-Path $PSScriptRoot 'Apply-CodexPortableMessage.ps1'

git -C $root diff --quiet
if ($LASTEXITCODE -ne 0) {
    throw 'Source checkout must be clean before portable message verification.'
}

& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoLogo -NoProfile -File $apply -Source $root
if ($LASTEXITCODE -ne 0) {
    throw 'Portable message patch application failed.'
}

git -C $root diff --check
if ($LASTEXITCODE -ne 0) {
    throw 'Portable message patch introduced whitespace errors.'
}

$files = git -C $root diff --name-only
foreach ($required in @(
    'codex-rs/features/src/feature_configs.rs',
    'codex-rs/core/src/config/mod.rs',
    'codex-rs/core/src/tools/router.rs',
    'codex-rs/protocol/src/protocol.rs'
)) {
    if ($files -notcontains $required) {
        throw "Portable message patch is missing $required."
    }
}

$content = ($files | ForEach-Object {
    Get-Content -LiteralPath (Join-Path $root $_) -Raw
}) -join "`n"
foreach ($marker in @(
    'MultiAgentMessageDelivery',
    'portable_plaintext',
    'new_portable_plaintext',
    'ResponseItem::Message'
)) {
    if ($content -notmatch [regex]::Escape($marker)) {
        throw "Portable message patch is missing semantic marker $marker."
    }
}

git -C $root apply --reverse --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Portable message patch cannot be reversed cleanly.'
}
git -C $root apply --reverse -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Portable message patch cleanup failed.'
}
Write-Output 'Codex portable message patch verification passed.'

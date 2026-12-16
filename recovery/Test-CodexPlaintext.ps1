[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$patch = Join-Path $PSScriptRoot 'codex-v2-plaintext.patch'
$apply = Join-Path $PSScriptRoot 'Apply-Codex-Plaintext.ps1'

git -C $root diff --quiet
if ($LASTEXITCODE -ne 0) {
    throw 'Source checkout must be clean before plaintext patch verification.'
}

& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoLogo -NoProfile -File $apply -Source $root
if ($LASTEXITCODE -ne 0) {
    throw 'Plaintext patch application failed.'
}

$files = @(
    'codex-rs/core/src/tools/handlers/multi_agents_spec.rs',
    'codex-rs/core/src/tools/handlers/multi_agents_v2.rs'
)
foreach ($relative in $files) {
    $path = Join-Path $root $relative
    if (-not (Select-String -LiteralPath $path -Pattern 'plaintext_agent_messages_enabled' -Quiet)) {
        throw "Plaintext gate is missing from $relative."
    }
    rustfmt --check $path
    if ($LASTEXITCODE -ne 0) {
        throw "rustfmt rejected $relative."
    }
}

git -C $root diff --check
if ($LASTEXITCODE -ne 0) {
    throw 'Plaintext patch introduced whitespace errors.'
}

git -C $root apply --reverse --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Plaintext patch cannot be reversed cleanly.'
}
git -C $root apply --reverse -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Plaintext patch cleanup failed.'
}
Write-Output 'Codex plaintext patch verification passed.'

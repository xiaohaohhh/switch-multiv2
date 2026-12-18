[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $UpstreamSource,
    [Parameter(Mandatory = $true)]
    [string] $OfficialExe,
    [switch] $SkipRust
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath
$upstream = (Resolve-Path -LiteralPath $UpstreamSource).ProviderPath

if (-not $SkipRust) {
    $upstreamRoot = git -C $upstream rev-parse --show-toplevel
    if ($LASTEXITCODE -ne 0 -or (Resolve-Path -LiteralPath $upstreamRoot).ProviderPath -ne $upstream) {
        throw 'UpstreamSource must be the root of a Codex++ git checkout.'
    }
    $revision = git -C $upstream rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $revision -ne '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8') {
        throw 'Use the pinned Codex++ checkout with the recovery overlay applied.'
    }
    git -C $upstream apply --reverse --check (Join-Path $PSScriptRoot 'protocol-proxy.patch')
    if ($LASTEXITCODE -ne 0) { throw 'The pinned checkout is missing the recovery overlay.' }
}

& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoLogo -NoProfile `
    -File (Join-Path $PSScriptRoot 'Test-Installer.ps1') -OfficialExe $OfficialExe
if ($LASTEXITCODE -ne 0) {
    throw 'Installer lifecycle tests failed.'
}

node --test (Join-Path $root 'extension/tests/protocol.test.mjs')
if ($LASTEXITCODE -ne 0) {
    throw 'Extension protocol tests failed.'
}

& (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') -NoLogo -NoProfile `
    -File (Join-Path $PSScriptRoot 'Test-PortableMessageContract.ps1')
if ($LASTEXITCODE -ne 0) {
    throw 'Portable message wire contract failed.'
}

if (-not $SkipRust) {
    cargo test --locked -p codex-plus-core --lib protocol_proxy:: `
        --manifest-path (Join-Path $upstream 'Cargo.toml')
    if ($LASTEXITCODE -ne 0) {
        throw 'Codex++ gateway tests failed.'
    }
}

Write-Output 'Recovery verification suite passed.'

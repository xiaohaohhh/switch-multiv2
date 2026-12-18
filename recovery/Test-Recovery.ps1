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

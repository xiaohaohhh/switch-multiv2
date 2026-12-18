[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$expected = '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8'
$sourceRoot = (Resolve-Path -LiteralPath $Source).ProviderPath
$root = git -C $sourceRoot rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0 -or (Resolve-Path -LiteralPath $root).ProviderPath -ne $sourceRoot) {
    throw 'Source must be the root of a Codex++ git checkout.'
}
$revision = git -C $sourceRoot rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne $expected) {
    throw "The recovery overlay requires exact Codex++ v2.9.12 commit $expected."
}

$patch = Join-Path $PSScriptRoot 'protocol-proxy.patch'
$destination = Join-Path $sourceRoot 'crates/codex-plus-core/src/protocol_proxy'
$modules = 'opaque_failure.rs', 'portable_history.rs', 'portable_mode.rs'
foreach ($name in $modules) {
    if (Test-Path -LiteralPath (Join-Path $destination $name)) {
        throw "Refusing to replace existing upstream module: $name"
    }
}
git -C $sourceRoot apply --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'The pinned checkout does not accept the gateway patch.'
}
git -C $sourceRoot apply -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Could not apply Codex++ gateway patch.'
}
foreach ($name in $modules) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $destination
}

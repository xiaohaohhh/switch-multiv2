[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$expectedRevision = '6ff1e1ca3b30fc8b914720681fcf5fe62e95f856'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$gitRoot = git -C $root rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0 -or (Resolve-Path -LiteralPath $gitRoot).ProviderPath -ne $root) {
    throw 'Source must be the root of an OpenAI Codex checkout.'
}
$revision = git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne $expectedRevision) {
    throw "The portable message patch requires Codex rust-v0.166.0 commit $expectedRevision."
}

$patch = Join-Path $PSScriptRoot 'codex-v2-portable-message-delivery.patch'
git -C $root apply --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'The Codex checkout does not accept the portable message patch.'
}
git -C $root apply -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Could not apply the portable message patch.'
}
Write-Output 'Codex portable message patch applied. Explicitly configure the recipient provider capabilities.collaboration_transport = "plaintext", then use the preparation tools and their bound plaintext profiles.'

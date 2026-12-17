[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$expectedRevision = '065e18b04021008e2e7d504db8dc50275f589f73'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$gitRoot = git -C $root rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0 -or (Resolve-Path -LiteralPath $gitRoot).ProviderPath -ne $root) {
    throw 'Source must be the root of an OpenAI Codex git checkout.'
}
$revision = git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne $expectedRevision) {
    throw "The message-delivery patch requires exact Codex base revision $expectedRevision."
}

$patch = Join-Path $PSScriptRoot 'codex-v2-message-delivery.patch'
git -C $root apply --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'The Codex checkout does not accept the message-delivery patch.'
}
git -C $root apply -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Could not apply the Codex message-delivery patch.'
}
Write-Output 'Codex message-delivery patch applied. Configure [features.multi_agent_v2].message_delivery = "plaintext" only for explicitly compatible targets.'

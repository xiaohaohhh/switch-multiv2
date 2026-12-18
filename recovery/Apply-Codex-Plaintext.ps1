[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Source
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$gitRoot = git -C $root rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0 -or (Resolve-Path -LiteralPath $gitRoot).ProviderPath -ne $root) {
    throw 'Source must be the root of an OpenAI Codex git checkout.'
}

$required = @(
    'codex-rs/core/src/tools/handlers/multi_agents_spec.rs',
    'codex-rs/core/src/tools/handlers/multi_agents_v2.rs'
)
foreach ($relative in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $relative) -PathType Leaf)) {
        throw "Codex source is missing $relative."
    }
}

$patch = Join-Path $PSScriptRoot 'codex-v2-plaintext.patch'
git -C $root apply --check -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'The Codex checkout does not accept the plaintext collaboration patch.'
}
git -C $root apply -- $patch
if ($LASTEXITCODE -ne 0) {
    throw 'Could not apply the Codex plaintext collaboration patch.'
}
Write-Output 'Codex plaintext collaboration patch applied. Set CODEX_V2_PLAINTEXT=1 only for explicitly compatible child targets.'

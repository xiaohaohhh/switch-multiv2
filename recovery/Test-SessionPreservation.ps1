[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Source,
    [switch] $Release
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$revision = git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8') {
    throw 'Use the pinned Codex++ checkout with the recovery overlay applied.'
}
git -C $root apply --reverse --check (Join-Path $PSScriptRoot 'protocol-proxy.patch')
if ($LASTEXITCODE -ne 0) { throw 'The pinned checkout is missing the recovery overlay.' }

$name = 'recovery_session_preservation'
$fixture = Join-Path $PSScriptRoot "$name.rs"
$target = Join-Path $root "apps/codex-plus-manager/src-tauri/tests/$name.rs"
$fixtureHash = (Get-FileHash -LiteralPath $fixture).Hash
[IO.File]::Copy($fixture, $target, $false)
Push-Location -LiteralPath $root
try {
    $cargoArgs = @('test', '--locked', '-p', 'codex-plus-manager', '--test', $name)
    if ($Release) { $cargoArgs += '--release' }
    & cargo @cargoArgs
    if ($LASTEXITCODE -ne 0) { throw 'Session preservation regression failed.' }
} finally {
    Pop-Location
    if ((Test-Path -LiteralPath $target -PathType Leaf) -and
        (Get-FileHash -LiteralPath $target).Hash -eq $fixtureHash) {
        Remove-Item -LiteralPath $target
    }
}

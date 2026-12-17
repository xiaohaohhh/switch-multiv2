[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $Output,
    [Parameter(Mandatory)] [string] $OfficialExe
)

$ErrorActionPreference = 'Stop'
$commit = '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8'
$root = (Resolve-Path -LiteralPath $Source).ProviderPath
$officialPath = (Resolve-Path -LiteralPath $OfficialExe).ProviderPath
$revision = git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne $commit) { throw 'Unexpected upstream revision.' }
git -C $root apply --reverse --check (Join-Path $PSScriptRoot 'protocol-proxy.patch')
if ($LASTEXITCODE -ne 0) { throw 'Build source must include the recovery overlay.' }
$core = Join-Path $root 'target/release/codex-plus-plus.exe'
if (-not (Test-Path -LiteralPath $core -PathType Leaf)) { throw 'Release executable is missing.' }
if (Test-Path -LiteralPath $Output) { throw 'Output must be a new directory.' }
$officialHash = (Get-FileHash -LiteralPath $officialPath -Algorithm SHA256).Hash
if ($officialHash -ne '12BAB4AFAEC864EED6098941DDF18C514962DDD8191F9EEF564FF264F7CB8B8A') {
    throw 'Unsupported or modified official Codex++ executable.'
}

$extension = Join-Path (Split-Path -Parent $PSScriptRoot) 'extension'
$package = (New-Item -ItemType Directory -Path $Output).FullName
$packageExtension = Join-Path $package 'user_scripts/switch-multiv2'
New-Item -ItemType Directory -Path $packageExtension -Force | Out-Null
Copy-Item -LiteralPath $core,(Join-Path $root 'LICENSE'),(Join-Path $PSScriptRoot 'Install-Recovery.ps1'),(Join-Path $PSScriptRoot 'Install-and-Launch.cmd') -Destination $package
Copy-Item -LiteralPath (Join-Path $extension 'gateway'),(Join-Path $extension 'LICENSE') -Destination $packageExtension -Recurse
@{
    id = 'switch-multiv2'
    name = 'MultiAgent V2 Compatibility'
    version = '1.0.0'
    gateway = @{
        request = @(@{ script = 'gateway/request.mjs'; timeout = 5 })
        response = @(@{ script = 'gateway/response.mjs'; timeout = 5 })
    }
} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $packageExtension 'codexpp.json') -Encoding utf8

$hashes = [ordered]@{}
foreach ($file in Get-ChildItem -LiteralPath $package -File -Recurse | Sort-Object FullName) {
    if ($file.Name -in @('Install-Recovery.ps1', 'Install-and-Launch.cmd')) { continue }
    $relative = [IO.Path]::GetRelativePath($package, $file.FullName).Replace('\', '/')
    $hashes[$relative] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
}
@{
    schema = 1
    codexVersion = '2.9.12'
    upstreamCommit = $commit
    platform = 'windows-x64'
    officialExeSha256 = $officialHash
    files = $hashes
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $package 'recovery-package.json') -Encoding utf8

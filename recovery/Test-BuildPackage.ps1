[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Source,
    [Parameter(Mandatory)] [string] $OfficialExe
)

$ErrorActionPreference = 'Stop'
$sourceRoot = (Resolve-Path -LiteralPath $Source).ProviderPath
$officialPath = (Resolve-Path -LiteralPath $OfficialExe).ProviderPath
$tempParent = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).ProviderPath
$tempRoot = (New-Item -ItemType Directory -Path (Join-Path $tempParent "recovery-build-test-$([guid]::NewGuid().ToString('N'))")).FullName
$buildScript = Join-Path $PSScriptRoot 'Build-Package.ps1'
$fixture = Join-Path $tempRoot 'codex-plus-plus.exe'

function cargo {
    if ((Get-Location).ProviderPath -ne $sourceRoot -or
        ($args -join ' ') -ne 'build --locked --release -p codex-plus-manager --bin codex-plus-plus --message-format=json-render-diagnostics') {
        throw 'Unexpected Cargo invocation.'
    }
    $global:LASTEXITCODE = if ($case -eq 'failed-build') { 1 } else { 0 }
    if ($case -ne 'missing-artifact') {
        @{
            reason = 'compiler-artifact'
            executable = $fixture
            target = @{ name = 'codex-plus-plus'; kind = @('bin') }
            manifest_path = Join-Path $sourceRoot 'apps/codex-plus-manager/src-tauri/Cargo.toml'
        } | ConvertTo-Json -Depth 4 -Compress
    }
}

try {
    'Cargo-reported test artifact' | Set-Content -LiteralPath $fixture -Encoding ascii
    foreach ($case in 'failed-build', 'missing-artifact') {
        $output = Join-Path $tempRoot $case
        $expected = if ($case -eq 'failed-build') { '*release build failed*' } else { '*did not report*' }
        $rejected = $false
        try {
            & $buildScript -Source $sourceRoot -Output $output -OfficialExe $officialPath
        } catch {
            if ($_ -notlike $expected) { throw }
            $rejected = $true
        }
        if (-not $rejected -or (Test-Path -LiteralPath $output)) {
            throw "Packaging did not fail closed: $case."
        }
    }

    $case = 'reported-artifact'
    $output = Join-Path $tempRoot $case
    & $buildScript -Source $sourceRoot -Output $output -OfficialExe $officialPath
    $packaged = Join-Path $output 'codex-plus-plus.exe'
    if ((Get-FileHash -LiteralPath $packaged).Hash -ne (Get-FileHash -LiteralPath $fixture).Hash) {
        throw 'The package did not use the executable reported by Cargo.'
    }
    Write-Output 'Build package tests passed: failed, missing, and reported Cargo artifacts.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $tempRoot).ProviderPath
    if ((Split-Path -Parent $resolved) -eq $tempParent -and
        (Split-Path -Leaf $resolved) -match '^recovery-build-test-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

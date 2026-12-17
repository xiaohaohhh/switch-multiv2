[CmdletBinding()]
param(
    [ValidateSet('Install', 'Rollback', 'Uninstall', 'Launch')]
    [string] $Action = 'Install',
    [string] $InstallDir,
    [string] $PackageDir = $PSScriptRoot,
    [string] $StateRoot = (Join-Path $env:LOCALAPPDATA 'CodexPlusPlus\opaque-recovery')
)

$ErrorActionPreference = 'Stop'
$pinnedCommit = '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8'
$officialHash = '12BAB4AFAEC864EED6098941DDF18C514962DDD8191F9EEF564FF264F7CB8B8A'
$program = 'codex-plus-plus.exe'
$payloadFiles = @(
    $program,
    'user_scripts/switch-multiv2/codexpp.json',
    'user_scripts/switch-multiv2/gateway/protocol.mjs',
    'user_scripts/switch-multiv2/gateway/request.mjs',
    'user_scripts/switch-multiv2/gateway/response.mjs',
    'user_scripts/switch-multiv2/LICENSE',
    'LICENSE'
)
$StateRoot = [IO.Path]::GetFullPath($StateRoot)
$statePath = Join-Path $StateRoot 'state.json'

function Get-OfficialInstallDirectory {
    foreach ($id in 'CodexPlusPlus', 'Codex++') {
        $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$id"
        $registered = Get-ItemProperty -LiteralPath $key -Name InstallLocation -ErrorAction SilentlyContinue
        if ($registered.InstallLocation) { return $registered.InstallLocation }
    }
    throw 'Codex++ installation was not found. Specify -InstallDir for a portable copy.'
}

function Read-State {
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        if ($state.schema -ne 1 -or $state.current -notmatch '^[a-f0-9]{32}$' -or
            ($state.previous -and $state.previous -notmatch '^[a-f0-9]{32}$')) {
            throw 'Recovery launcher state is invalid.'
        }
        return $state
    }
}

function Save-State($State) {
    $temporary = "$statePath.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $State | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $temporary -Encoding UTF8
        [IO.File]::Move($temporary, $statePath, $true)
    } finally {
        if (Test-Path -LiteralPath $temporary) { [IO.File]::Delete($temporary) }
    }
}

function Get-Package($Root) {
    $manifestPath = Join-Path $Root 'recovery-package.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -AsHashtable
    if ($manifest.schema -ne 1 -or $manifest.codexVersion -ne '2.9.12' -or
        $manifest.upstreamCommit -ne $pinnedCommit -or $manifest.platform -ne 'windows-x64' -or
        $manifest.officialExeSha256 -ne $officialHash) {
        throw 'Unsupported recovery package.'
    }
    foreach ($relative in $payloadFiles) {
        $file = Join-Path $Root $relative
        $expected = $manifest.files[$relative]
        if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or
            $expected -notmatch '^[a-fA-F0-9]{64}$' -or
            (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) {
            throw "Recovery package checksum failed for $relative."
        }
    }
    return $manifest
}

function Assert-OfficialExe([string] $Path, [string] $Hash) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Hash) {
        throw 'Unsupported or modified official Codex++ executable.'
    }
}

if ($Action -eq 'Install') {
    $package = Get-Package $PackageDir
    if (-not $InstallDir) { $InstallDir = Get-OfficialInstallDirectory }
    $official = Join-Path ([IO.Path]::GetFullPath($InstallDir)) $program
    Assert-OfficialExe $official $package.officialExeSha256
} elseif (-not (Test-Path -LiteralPath $StateRoot -PathType Container)) {
    throw 'Recovery is not installed.'
}

New-Item -ItemType Directory -Path $StateRoot -Force | Out-Null
$lock = [IO.File]::Open((Join-Path $StateRoot 'launcher.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    $state = Read-State
    if ($Action -ne 'Install' -and -not $state) { throw 'Recovery is not installed.' }
    $versions = Join-Path $StateRoot 'versions'
    switch ($Action) {
        'Install' {
            if ($state -and $official -ne $state.official) {
                throw 'Recovery is already associated with another Codex++ installation.'
            }
            $id = [guid]::NewGuid().ToString('N')
            $destination = Join-Path $versions $id
            foreach ($relative in $payloadFiles + 'recovery-package.json') {
                $target = Join-Path $destination $relative
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                Copy-Item -LiteralPath (Join-Path $PackageDir $relative) -Destination $target
            }
            $null = Get-Package $destination
            $launcher = Join-Path $StateRoot 'Recovery.ps1'
            if ([IO.Path]::GetFullPath($PSCommandPath) -ne $launcher) {
                Copy-Item -LiteralPath $PSCommandPath -Destination $launcher -Force
            }
            Save-State @{
                schema = 1
                official = $official
                current = $id
                previous = $state.current
            }
            Write-Output "Recovery installed. Launcher script is $StateRoot\Recovery.ps1."
        }
        'Rollback' {
            if (-not $state.previous) { throw 'No previous recovery version is available.' }
            $previous = Get-Package (Join-Path $versions $state.previous)
            Assert-OfficialExe $state.official $previous.officialExeSha256
            $state.previous, $state.current = $state.current, $state.previous
            Save-State $state
            Write-Output 'Previous recovery version selected.'
        }
        'Uninstall' {
            [IO.File]::Delete($statePath)
            Write-Output "Recovery disabled. Launch official Codex++ from $($state.official)."
        }
        'Launch' {
            $selected = Join-Path $versions $state.current
            $package = Get-Package $selected
            Assert-OfficialExe $state.official $package.officialExeSha256
            Start-Process -FilePath (Join-Path $selected $program) -WorkingDirectory $selected -WindowStyle Normal
        }
    }
} finally {
    $lock.Dispose()
}

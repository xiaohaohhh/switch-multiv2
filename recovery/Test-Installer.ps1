[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $OfficialExe
)

$ErrorActionPreference = 'Stop'
$temp = Join-Path ([IO.Path]::GetTempPath()) "switch-multiv2-test-$([guid]::NewGuid().ToString('N'))"
$installer = Join-Path $PSScriptRoot 'Install-Recovery.ps1'
$official = New-Item -ItemType Directory -Path (Join-Path $temp 'official') -Force
$state = Join-Path $temp 'state'
$program = 'codex-plus-plus.exe'
$officialPath = Join-Path $official $program
Copy-Item -LiteralPath $OfficialExe -Destination $officialPath
$originalHash = (Get-FileHash -LiteralPath $officialPath).Hash

function Assert($Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}

function New-Fixture([string] $Name) {
    $root = Join-Path $temp $Name
    $files = [ordered]@{}
    foreach ($relative in @(
        $program, 'LICENSE', 'user_scripts/switch-multiv2/LICENSE',
        'user_scripts/switch-multiv2/codexpp.json',
        'user_scripts/switch-multiv2/gateway/protocol.mjs',
        'user_scripts/switch-multiv2/gateway/request.mjs',
        'user_scripts/switch-multiv2/gateway/response.mjs'
    )) {
        $file = Join-Path $root $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
        Set-Content -LiteralPath $file -Value $Name
        $files[$relative] = (Get-FileHash -LiteralPath $file).Hash
    }
    @{
        schema = 1
        codexVersion = '2.9.12'
        upstreamCommit = '75b4f1acba1c8ad571a1757a2bf5d2d7e2f752c8'
        platform = 'windows-x64'
        officialExeSha256 = $originalHash
        files = $files
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $root 'recovery-package.json')
    return $root
}

function Get-SelectedPayload {
    $receipt = Get-Content -LiteralPath (Join-Path $state 'state.json') -Raw | ConvertFrom-Json
    return Get-Content -LiteralPath (Join-Path $state "versions/$($receipt.current)/$program")
}

try {
    $first = New-Fixture 'version-one'
    $second = New-Fixture 'version-two'
    $badDir = New-Item -ItemType Directory -Path (Join-Path $temp 'unsupported')
    Set-Content -LiteralPath (Join-Path $badDir $program) -Value 'unknown build'
    $rejected = $false
    try {
        & $installer -InstallDir $badDir.FullName -PackageDir $first -StateRoot $state
    } catch {
        if ($_ -notlike '*Unsupported or modified official*') { throw }
        $rejected = $true
    }
    Assert ($rejected -and -not (Test-Path -LiteralPath $state)) 'Unsupported official build changed state.'

    $forged = New-Fixture 'forged'
    $manifestPath = Join-Path $forged 'recovery-package.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $manifest.officialExeSha256 = (Get-FileHash -LiteralPath (Join-Path $badDir $program)).Hash
    $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath
    $rejected = $false
    try {
        & $installer -InstallDir $badDir.FullName -PackageDir $forged -StateRoot $state
    } catch {
        if ($_ -notlike '*Unsupported recovery package*') { throw }
        $rejected = $true
    }
    Assert ($rejected -and -not (Test-Path -LiteralPath $state)) 'Manifest authorized an unknown official build.'

    & $installer -InstallDir $official.FullName -PackageDir $first -StateRoot $state
    Assert ((Get-SelectedPayload) -eq 'version-one') 'Initial package was not selected.'
    $tampered = New-Fixture 'tampered'
    Add-Content -LiteralPath (Join-Path $tampered 'user_scripts/switch-multiv2/gateway/request.mjs') -Value 'changed'
    $rejected = $false
    try {
        & $installer -InstallDir $official.FullName -PackageDir $tampered -StateRoot $state
    } catch {
        if ($_ -notlike '*Recovery package checksum failed*') { throw }
        $rejected = $true
    }
    Assert ($rejected -and (Get-SelectedPayload) -eq 'version-one') 'Tampered update changed the active release.'

    & $installer -InstallDir $official.FullName -PackageDir $second -StateRoot $state
    Assert ((Get-SelectedPayload) -eq 'version-two') 'Update was not selected.'
    & $installer -Action Rollback -StateRoot $state
    Assert ((Get-SelectedPayload) -eq 'version-one') 'Rollback did not select the previous package.'
    & $installer -Action Uninstall -StateRoot $state
    Assert (-not (Test-Path -LiteralPath (Join-Path $state 'state.json'))) 'Recovery is still selected.'
    Assert ((Get-FileHash -LiteralPath $officialPath).Hash -eq $originalHash) 'Official install was modified.'
    Write-Output 'Installer lifecycle passed.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $temp).ProviderPath
    $parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if ($resolved.StartsWith($parent, [StringComparison]::OrdinalIgnoreCase) -and
        [IO.Path]::GetFileName($resolved) -match '^switch-multiv2-test-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

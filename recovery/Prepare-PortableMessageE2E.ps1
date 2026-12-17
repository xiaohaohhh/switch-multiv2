[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [uri] $BaseUrl,
    [Parameter(Mandatory = $true)]
    [string] $ApiKeyEnvironmentVariable,
    [string] $ParentModel = 'gpt-5',
    [string] $ChildModel = 'third-party-model'
)

$ErrorActionPreference = 'Stop'
$apiKey = [Environment]::GetEnvironmentVariable($ApiKeyEnvironmentVariable, 'Process')
if ([string]::IsNullOrWhiteSpace($apiKey)) {
    throw "The process environment variable '$ApiKeyEnvironmentVariable' is not set."
}

$modelsUri = [Uri]::new($BaseUrl.AbsoluteUri.TrimEnd('/') + '/models')
$headers = @{ Authorization = "Bearer $apiKey" }
try {
    $response = Invoke-RestMethod -Uri $modelsUri -Headers $headers -Method Get -TimeoutSec 15
} catch {
    throw "Provider /models probe failed with HTTP $($_.Exception.Response.StatusCode.value__)."
}

$modelIds = @($response.data | ForEach-Object { $_.id })
if ($modelIds.Count -eq 0) {
    throw 'Provider returned no model ids.'
}

Write-Output "Provider probe passed: $($modelIds.Count) model ids returned."
Write-Output "Parent model: $ParentModel"
Write-Output "Child model: $ChildModel"
Write-Output ''
Write-Output 'Next isolated run settings:'
Write-Output '  [features.multi_agent_v2]'
Write-Output '  enabled = true'
Write-Output '  message_delivery = "plaintext"'
Write-Output '  tool_namespace = "agents"'
Write-Output "  PARENT_MODEL=$ParentModel"
Write-Output "  CHILD_MODEL=$ChildModel"
Write-Output ''
Write-Output 'The API key value was not printed or persisted.'

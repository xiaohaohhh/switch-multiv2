[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

function Assert-True([bool] $Condition, [string] $Message) {
    if (-not $Condition) {
        throw $Message
    }
}

function Convert-CommunicationToInput($Communication) {
    if ($Communication.portable_plaintext -and $null -eq $Communication.encrypted_content) {
        return @{
            type = 'message'
            role = 'user'
            content = @(@{ type = 'input_text'; text = $Communication.content })
        }
    }
    return @{
        type = 'agent_message'
        author = $Communication.author
        recipient = $Communication.recipient
        content = $Communication.content
        encrypted_content = $Communication.encrypted_content
    }
}

$plaintext = @{
    author = '/root'
    recipient = '/root/worker'
    content = 'Message Type: NEW_TASK`nPayload:`nwrite a fixture'
    encrypted_content = $null
    portable_plaintext = $true
}
$plainInput = Convert-CommunicationToInput $plaintext
Assert-True ($plainInput.type -eq 'message') 'Plaintext delivery must use a normal message item.'
Assert-True ($plainInput.role -eq 'user') 'Plaintext delivery must use user role.'
Assert-True ($plainInput.content[0].type -eq 'input_text') 'Plaintext delivery must use input_text.'
Assert-True ($plainInput.content[0].text -eq $plaintext.content) 'Plaintext content was changed.'

$encrypted = @{
    author = '/root'
    recipient = '/root/worker'
    content = 'opaque'
    encrypted_content = 'gAAAA-ciphertext'
    portable_plaintext = $true
}
$encryptedInput = Convert-CommunicationToInput $encrypted
Assert-True ($encryptedInput.type -eq 'agent_message') 'Ciphertext must remain an agent_message.'
Assert-True ($encryptedInput.encrypted_content -eq 'gAAAA-ciphertext') 'Ciphertext was downgraded.'

$legacy = @{
    author = '/root'
    recipient = '/root/worker'
    content = 'legacy'
    encrypted_content = $null
    portable_plaintext = $false
}
$legacyInput = Convert-CommunicationToInput $legacy
Assert-True ($legacyInput.type -eq 'agent_message') 'Legacy default must remain encrypted-path shape.'

Write-Output 'Portable message wire contract passed.'

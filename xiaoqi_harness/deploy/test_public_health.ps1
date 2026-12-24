$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'deploy_current.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$definition = $ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-VerifiedPublicHealth'}, $true)
if ($null -eq $definition) { throw 'Missing Get-VerifiedPublicHealth' }
. ([ScriptBlock]::Create($definition.Extent.Text))

$script:curlExit = 0
$script:curlBody = '{"status":"ok","release_id":"2026-12-08-conversation-notes","deployed_release_id":"2026-12-16-pi-agent","api_contract_version":"54"}'
function curl.exe {
    $global:LASTEXITCODE = $script:curlExit
    if ($script:curlExit -eq 0) { $script:curlBody }
}

$health = Get-VerifiedPublicHealth -Url 'https://example.com/health'
if ($health.verification_source -ne 'local' -or $health.deployed_release_id -ne '2026-12-16-pi-agent') { throw 'Local public health path failed' }

$script:curlExit = 35
$rejected = $false
try { Get-VerifiedPublicHealth -Url 'https://example.com/health' | Out-Null } catch { $rejected = $true }
if (-not $rejected) { throw 'Public health failure was not reported.' }

$script:curlExit = 0
foreach ($url in @(
    'http://example.com/health',
    'https://user:secret@example.com/health',
    'https://example.com/health?token=secret',
    'https://example.com/health#fragment',
    'https://example.com:8443/health',
    "https://example.com/health';touch /tmp/unsafe"
)) {
    $rejected = $false
    try { Get-VerifiedPublicHealth -Url $url | Out-Null } catch { $rejected = $true }
    if (-not $rejected) { throw "Unsafe health URL accepted: $url" }
}
Write-Output 'Public health: local HTTPS verification, failure reporting and URL safety checks passed.'

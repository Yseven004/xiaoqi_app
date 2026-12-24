$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$entry = Join-Path $PSScriptRoot 'deploy_current.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($entry, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$text = Get-Content -Raw -LiteralPath $entry

# The entry must be the local prepare/verify path; the cloud controller is
# retired under legacy/ and must not leak back into the active entry.
foreach ($forbidden in @('aliyun', 'aliyuncs', 'RunCommand', 'SendFile', 'Cloud Assistant', '/opt/xiaoqi-single-server', 'InstanceId', 'xiaoqi-remote-deploy', 'ecs.')) {
    if ($text -match [regex]::Escape($forbidden)) { throw "Active local entry still contains retired cloud deployment reference: $forbidden" }
}
if ($text -notmatch 'docs/engineering/local-runtime\.md') { throw 'The local entry must point to the local runtime runbook.' }
# Ensure no executed command starts, stops, tags or removes containers/images.
# Printed manual instructions are string arguments of Write-Host, not commands.
$activationCommands = @($ast.FindAll({
    param($node)
    if ($node -isnot [System.Management.Automation.Language.CommandAst]) { return $false }
    $commandName = $node.GetCommandName()
    if ($commandName -eq 'Invoke-Compose') { return ($node.Extent.Text -match "'up'") }
    if ($commandName -ne 'docker') { return $false }
    $elements = @($node.CommandElements | ForEach-Object { $_.Extent.Text.Trim("'`"") })
    if (($elements -contains 'compose') -and ($elements -contains 'up')) { return $true }
    if (($elements -contains 'compose') -or ($elements -contains 'info') -or ($elements -contains 'load') -or
        ($elements -contains 'inspect')) { return $false }
    return (@('tag', 'run', 'rm', 'stop', 'restart', 'kill') | Where-Object { $elements -contains $_ }).Count -gt 0
}, $true))
if ($activationCommands.Count) { throw 'The local prepare entry must not activate, stop, tag or remove containers/images; those steps are manual.' }

$paramNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
foreach ($name in @('RuntimeRoot', 'ActiveDeployDir', 'PublicHealthUrl', 'Verify', 'Push', 'ExpectedCommit')) {
    if ($paramNames -notcontains $name) { throw "Missing local entry parameter: $name" }
}
foreach ($name in @('Region', 'InstanceId', 'Profile', 'Endpoint', 'VerificationProfile')) {
    if ($paramNames -contains $name) { throw "Retired cloud parameter still present: $name" }
}
$runtimeParameter = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'RuntimeRoot' }
if ($runtimeParameter.DefaultValue.Value -ne 'D:\Pi-Runtime') { throw 'RuntimeRoot default must point at the local runtime.' }
$verifyParameter = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Verify' }
if ($verifyParameter.StaticType.Name -notin @('SwitchParameter', 'switch')) { throw 'Verify must be a switch.' }

foreach ($name in @('Get-OptionalField', 'Get-ReleaseIdentifiers', 'Test-ReleaseHealth', 'Test-ActiveArtifact', 'Assert-ArtifactMetadata')) {
    $definition = $ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name}, $true)
    if ($null -eq $definition) { throw "Missing helper function: $name" }
    . ([ScriptBlock]::Create($definition.Extent.Text))
}

if ((Get-OptionalField $null 'Missing' 'fallback') -ne 'fallback') { throw 'Null response fallback failed.' }

$server = "const releaseId = '2026-12-16-pi-agent';`nconst apiContractVersion = '54';"
$ids = Get-ReleaseIdentifiers -ServerSource $server -ClientSource $server
if ($ids.ProductRelease -ne '2026-12-16-pi-agent' -or $ids.ContractVersion -ne '54') { throw 'Release identifiers were not parsed.' }
$rejected = $false
try {
    Get-ReleaseIdentifiers -ServerSource $server -ClientSource "const releaseId = 'other';`nconst apiContractVersion = '54';" | Out-Null
} catch { $rejected = $true }
if (-not $rejected) { throw 'Client/server release mismatch was accepted.' }

$goodHealth = [pscustomobject]@{ status = 'ok'; release_id = '2026-12-08-conversation-notes'; deployed_release_id = '2026-12-16-pi-agent'; api_contract_version = '54' }
if (-not (Test-ReleaseHealth -Health $goodHealth -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54')) { throw 'Healthy deployed-release payload was rejected.' }
$legacyHealth = [pscustomobject]@{ status = 'ok'; release_id = '2026-12-16-pi-agent'; api_contract_version = '54' }
if (-not (Test-ReleaseHealth -Health $legacyHealth -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54')) { throw 'Legacy release_id fallback failed.' }
$staleHealth = [pscustomobject]@{ status = 'ok'; release_id = '2026-12-08-conversation-notes'; deployed_release_id = 'old-release'; api_contract_version = '54' }
if (Test-ReleaseHealth -Health $staleHealth -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54') { throw 'Stale deployed release was accepted.' }
$wrongContract = [pscustomobject]@{ status = 'ok'; release_id = '2026-12-08-conversation-notes'; deployed_release_id = '2026-12-16-pi-agent'; api_contract_version = '53' }
if (Test-ReleaseHealth -Health $wrongContract -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54') { throw 'Wrong API contract was accepted.' }
$notOk = [pscustomobject]@{ status = 'degraded'; release_id = '2026-12-08-conversation-notes'; deployed_release_id = '2026-12-16-pi-agent'; api_contract_version = '54' }
if (Test-ReleaseHealth -Health $notOk -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54') { throw 'Non-ok health status was accepted.' }
if (Test-ReleaseHealth -Health $null -ProductRelease '2026-12-16-pi-agent' -ContractVersion '54') { throw 'Missing health payload was accepted.' }

$commit = 'a' * 40
$imageId = 'sha256:' + ('b' * 64)
$images = @('xiaoqi-genkit-server', 'xiaoqi-sandbox-runner', 'xiaoqi-code-sandbox', 'xiaoqi-sandbox-proxy') | ForEach-Object {
    [pscustomobject]@{ name = $_; tag = "$($_):build-$commit"; id = $imageId; os = 'linux'; architecture = 'amd64' }
}
$manifest = [pscustomobject]@{ schema = 2; source_commit = $commit; release_id = 'product'; api_contract_version = '54'; images = $images }
if (-not (Test-ActiveArtifact -Manifest $manifest -Commit $commit -ProductRelease 'product' -ContractVersion '54')) { throw 'Valid artifact manifest was rejected.' }
if (Test-ActiveArtifact -Manifest $manifest -Commit ('c' * 40) -ProductRelease 'product' -ContractVersion '54') { throw 'Manifest from another commit was accepted.' }
if (Test-ActiveArtifact -Manifest $manifest -Commit $commit -ProductRelease 'other' -ContractVersion '54') { throw 'Manifest with another release was accepted.' }
$missingImage = [pscustomobject]@{ schema = 2; source_commit = $commit; release_id = 'product'; api_contract_version = '54'; images = @($images | Select-Object -First 3) }
if (Test-ActiveArtifact -Manifest $missingImage -Commit $commit -ProductRelease 'product' -ContractVersion '54') { throw 'Manifest missing a component image was accepted.' }

$digest = 'sha256:' + ('d' * 64)
$metadata = [pscustomobject]@{
    name = 'server-release'; id = 123; expired = $false; size_in_bytes = 100; digest = $digest
    workflow_run = [pscustomobject]@{ head_sha = $commit }
}
$resolved = Assert-ArtifactMetadata -Metadata $metadata -Commit $commit -ArtifactId 123
if ($resolved.Size -ne 100 -or $resolved.Sha256 -ne ('d' * 64)) { throw 'Artifact metadata was not resolved.' }
foreach ($bad in @(
    [pscustomobject]@{ name = 'server-release'; id = 123; expired = $true; size_in_bytes = 100; digest = $digest; workflow_run = [pscustomobject]@{ head_sha = $commit } },
    [pscustomobject]@{ name = 'other'; id = 123; expired = $false; size_in_bytes = 100; digest = $digest; workflow_run = [pscustomobject]@{ head_sha = $commit } },
    [pscustomobject]@{ name = 'server-release'; id = 123; expired = $false; size_in_bytes = 0; digest = $digest; workflow_run = [pscustomobject]@{ head_sha = $commit } },
    [pscustomobject]@{ name = 'server-release'; id = 123; expired = $false; size_in_bytes = 100; digest = 'sha256:short'; workflow_run = [pscustomobject]@{ head_sha = $commit } },
    [pscustomobject]@{ name = 'server-release'; id = 123; expired = $false; size_in_bytes = 100; digest = $digest; workflow_run = [pscustomobject]@{ head_sha = ('e' * 40) } }
)) {
    $rejected = $false
    try { Assert-ArtifactMetadata -Metadata $bad -Commit $commit -ArtifactId 123 | Out-Null } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid artifact metadata was accepted.' }
}
Write-Output 'Local controller checks passed: no cloud controller, prepare-only, release/health/artifact/manifest identity checks.'

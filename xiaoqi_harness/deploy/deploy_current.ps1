<#
.SYNOPSIS
  Prepares or verifies a local π server release. This entry does NOT activate.

.DESCRIPTION
  Production runs on this Windows host: Docker Desktop Compose project
  "xiaoqi-single-server" (started from the runtime deploy directory) behind an
  outbound Cloudflare Tunnel. There is no cloud deployment target.

  Default mode (without -Verify) PREPARES a release only:
    - requires clean local main matching origin/main;
    - runs read-only runtime preflight (Docker engine, current containers,
      current local health, disk space);
    - waits for the GitHub Actions artifact of the exact main commit;
    - downloads it with SHA-256 verification, unpacks/validates it with
      release_artifact.py, loads the images and verifies their identity against
      the CI manifest;
    - stops there. It never retags :local, restarts a container, touches a
      data volume, or edits the tunnel.

  On success it prints the exact activation, verification and rollback
  commands (with the prepared commit filled in). The local switch, restore
  point, data verification, rollback and cleanup are manual; they are
  documented in docs/engineering/local-runtime.md. That is deliberate: the
  2026-12-22 local bring-up was performed manually and no local scripted
  backup/rollback path has been verified. Do not "just automate" the remaining
  steps without rehearsing them on this host.

  -Verify is read-only: it checks the active manifest, the running app/runner
  images, and local + public health. Without -ExpectedCommit it checks the
  current main commit (clean main, and the manifest release/contract must match
  the checkout). With -ExpectedCommit <sha> it checks that specific active
  commit using the active manifest's release/contract, which also covers a
  rollback to an older release.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1
  powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1 -Verify -ExpectedCommit <sha>
#>
[CmdletBinding()]
param(
    [string]$RuntimeRoot = 'D:\Pi-Runtime',
    [string]$ActiveDeployDir = '',
    [string]$PublicHealthUrl = 'https://pi.xiaoqiapp.cn/health',
    [string]$GatewayHealthUrl = 'http://127.0.0.1:18888/health',
    [string]$AppHealthUrl = 'http://127.0.0.1:18180/health',
    [string]$Python = '',
    [string]$ExpectedCommit = '',
    [switch]$Push,
    [switch]$Verify
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$DeployDir = $PSScriptRoot
$HarnessDir = Split-Path -Parent $DeployDir
$RepositoryRoot = Split-Path -Parent $HarnessDir
if (-not $ActiveDeployDir) {
    $ActiveDeployDir = Join-Path (Join-Path $RuntimeRoot 'restore-2026-12-21-HK') 'current\deploy'
}
$ActiveCurrentDir = Split-Path -Parent $ActiveDeployDir
$ActiveManifestPath = Join-Path $ActiveCurrentDir '.xiaoqi-artifact.json'
. (Join-Path $DeployDir 'github_build.ps1')

function Get-OptionalField {
    param($Value, [string]$Name, $Default = $null)
    if ($null -ne $Value) {
        $property = $Value.PSObject.Properties[$Name]
        if ($null -ne $property) { return $property.Value }
    }
    return $Default
}

function Get-ReleaseIdentifiers {
    param(
        [Parameter(Mandatory)][string]$ServerSource,
        [Parameter(Mandatory)][string]$ClientSource
    )
    $productRelease = [regex]::Match($ServerSource, "const releaseId = '([^']+)'").Groups[1].Value
    $contractVersion = [regex]::Match($ServerSource, "const apiContractVersion = '([^']+)'").Groups[1].Value
    if (-not $productRelease -or -not $contractVersion) {
        throw 'Could not read the server release/contract identifiers.'
    }
    if ($ClientSource -notmatch [regex]::Escape("const releaseId = '$productRelease'") -or
        $ClientSource -notmatch [regex]::Escape("const apiContractVersion = '$contractVersion'")) {
        throw 'Client and server release/contract identifiers must match before deployment.'
    }
    return [pscustomobject]@{ ProductRelease = $productRelease; ContractVersion = $contractVersion }
}

function Test-ReleaseHealth {
    param(
        $Health,
        [Parameter(Mandatory)][string]$ProductRelease,
        [Parameter(Mandatory)][string]$ContractVersion
    )
    if ($null -eq $Health) { return $false }
    $status = [string](Get-OptionalField $Health 'status' '')
    # release_id is the legacy Android release id; the deployed product is
    # reported as deployed_release_id (older servers may only have release_id).
    $deployed = [string](Get-OptionalField $Health 'deployed_release_id' (Get-OptionalField $Health 'release_id' ''))
    $contract = [string](Get-OptionalField $Health 'api_contract_version' '')
    return ($status -eq 'ok' -and $deployed -eq $ProductRelease -and $contract -eq $ContractVersion)
}

function Test-ActiveArtifact {
    param(
        $Manifest,
        [Parameter(Mandatory)][string]$Commit,
        [Parameter(Mandatory)][string]$ProductRelease,
        [Parameter(Mandatory)][string]$ContractVersion
    )
    if ($null -eq $Manifest) { return $false }
    if ([string](Get-OptionalField $Manifest 'schema' '') -ne '2') { return $false }
    if ([string](Get-OptionalField $Manifest 'source_commit' '') -ne $Commit) { return $false }
    if ([string](Get-OptionalField $Manifest 'release_id' '') -ne $ProductRelease) { return $false }
    if ([string](Get-OptionalField $Manifest 'api_contract_version' '') -ne $ContractVersion) { return $false }
    $images = @(Get-OptionalField $Manifest 'images' @())
    foreach ($name in @('xiaoqi-genkit-server', 'xiaoqi-sandbox-runner', 'xiaoqi-code-sandbox', 'xiaoqi-sandbox-proxy')) {
        $found = $false
        foreach ($image in $images) {
            if ([string](Get-OptionalField $image 'name' '') -eq $name -and
                [string](Get-OptionalField $image 'tag' '') -eq ($name + ':build-' + $Commit) -and
                ([string](Get-OptionalField $image 'id' '')) -match '^sha256:[a-f0-9]{64}$') {
                $found = $true
                break
            }
        }
        if (-not $found) { return $false }
    }
    return $true
}

function Assert-ArtifactMetadata {
    param(
        $Metadata,
        [Parameter(Mandatory)][string]$Commit,
        [Parameter(Mandatory)][long]$ArtifactId
    )
    if ($null -eq $Metadata) { throw 'GitHub did not return artifact metadata.' }
    if ([string](Get-OptionalField $Metadata 'name' '') -ne 'server-release') { throw 'Unexpected GitHub artifact name.' }
    if ([long](Get-OptionalField $Metadata 'id' 0) -ne $ArtifactId) { throw 'GitHub artifact identity mismatch.' }
    if ([bool](Get-OptionalField $Metadata 'expired' $true)) { throw 'GitHub artifact is expired; rebuild the same main commit with workflow_dispatch.' }
    $run = Get-OptionalField $Metadata 'workflow_run' $null
    if ([string](Get-OptionalField $run 'head_sha' '') -ne $Commit) { throw 'GitHub artifact was not built from the expected main commit.' }
    $size = [long](Get-OptionalField $Metadata 'size_in_bytes' 0)
    if ($size -le 0) { throw 'GitHub artifact size is invalid.' }
    $digest = [string](Get-OptionalField $Metadata 'digest' '')
    if ($digest -notmatch '^sha256:[a-f0-9]{64}$') { throw 'GitHub artifact SHA-256 digest is unavailable.' }
    return [pscustomobject]@{ Size = $size; Sha256 = $digest.Substring(7) }
}

function Get-LocalHealth {
    param([Parameter(Mandatory)][string]$Url)
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'http' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
        $uri.AbsolutePath -ne '/health') {
        throw 'Local health must be an HTTP /health URL without credentials or query parameters.'
    }
    $body = & curl.exe --fail --silent --show-error --max-time 15 --url $Url 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "Local health check failed: $Url" }
    return ($body | ConvertFrom-Json)
}

function Get-VerifiedPublicHealth {
    param([Parameter(Mandatory)][string]$Url)
    # Only the public HTTPS /health endpoint is accepted; the tunnel is part of
    # the end-to-end check. A failure here does not fall back to any remote shell.
    $healthUri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$healthUri) -or
        $healthUri.Scheme -ne 'https' -or $healthUri.Port -ne 443 -or
        $healthUri.UserInfo -or $healthUri.Query -or $healthUri.Fragment -or
        $healthUri.AbsolutePath -ne '/health' -or
        $healthUri.DnsSafeHost -notmatch '^[A-Za-z0-9.-]+$') {
        throw 'Public health must be an HTTPS /health URL without credentials or query parameters.'
    }
    $healthBody = & curl.exe --fail --silent --show-error --max-time 20 --url $Url 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw 'Public health check failed; verify the Cloudflare Tunnel and local stack (docs/engineering/local-runtime.md).' }
    $health = $healthBody | ConvertFrom-Json
    $health | Add-Member -NotePropertyName verification_source -NotePropertyValue 'local' -Force
    return $health
}

function Invoke-Compose {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [switch]$AllowFailure
    )
    Push-Location -LiteralPath $ActiveDeployDir
    try {
        $output = & docker compose -f '.\compose.yaml' -f '.\compose.local.yaml' --env-file '.\single-server.env' @Arguments 2>&1 | Out-String
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    if (-not $AllowFailure -and $exitCode -ne 0) {
        throw "docker compose $($Arguments -join ' ') failed (exit $exitCode): $($output.Trim())"
    }
    return $output.Trim()
}

function Assert-HealthyStack {
    $states = Invoke-Compose -Arguments @('ps', '--format', '{{.Service}} {{.State}} {{.Health}}')
    if ($states -notmatch '(?m)^app running healthy\b' -or
        $states -notmatch '(?m)^sandbox-runner running healthy\b' -or
        $states -notmatch '(?m)^gateway running\b') {
        throw "The local stack is not healthy; refusing to continue:`n$states"
    }
    $appHealth = Get-LocalHealth -Url $AppHealthUrl
    if ([string](Get-OptionalField $appHealth 'status' '') -ne 'ok') { throw 'The local app health endpoint is not ok.' }
    $gatewayHealth = Get-LocalHealth -Url $GatewayHealthUrl
    if ([string](Get-OptionalField $gatewayHealth 'status' '') -ne 'ok') { throw 'The local gateway health endpoint is not ok.' }
    return $states
}

function Assert-PreparePrerequisites {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker CLI is not available.' }
    & docker info --format '{{.ServerVersion}}' 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Docker engine is not running. Start Docker Desktop and sign in, then retry.' }
    foreach ($name in @('compose.yaml', 'compose.local.yaml', 'single-server.env')) {
        $path = Join-Path $ActiveDeployDir $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing local runtime file: $path" }
    }
    $downloader = Join-Path $DeployDir 'download_artifact.py'
    if (-not (Test-Path -LiteralPath $downloader -PathType Leaf)) { throw "Missing verified artifact downloader: $downloader" }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw 'curl.exe is required for health checks.' }
    $driveLetter = (Split-Path -Qualifier $RuntimeRoot).TrimEnd(':')
    $freeBytes = [IO.DriveInfo]::new($driveLetter).AvailableFreeSpace
    if ($freeBytes -lt 8GB) { throw "Less than 8 GB free on $driveLetter`:; a verified artifact plus images needs space." }
    $states = Assert-HealthyStack
    Write-Host "PREFLIGHT_OK drive_free_gb=$([math]::Round($freeBytes / 1GB, 1))"
    Write-Host $states
}

# --- repository / release identity -----------------------------------------
$serverReleaseSource = Get-Content -Raw -LiteralPath (Join-Path $HarnessDir 'genkit_server/lib/src/release.dart')
$clientReleaseSource = Get-Content -Raw -LiteralPath (Join-Path $RepositoryRoot 'lib/config/release.dart')
$release = Get-ReleaseIdentifiers -ServerSource $serverReleaseSource -ClientSource $clientReleaseSource

if ($Verify) {
    if ($Push) { throw '-Push is not valid with -Verify.' }
    $commit = $ExpectedCommit
    if ($commit) {
        if ($commit -notmatch '^[a-f0-9]{40}$') { throw '-ExpectedCommit must be a 40-character lowercase Git commit.' }
    } else {
        $commit = Get-MainReleaseCommit -RepositoryRoot $RepositoryRoot
    }
    if (-not (Test-Path -LiteralPath $ActiveManifestPath -PathType Leaf)) { throw "Active artifact manifest is missing: $ActiveManifestPath" }
    $activeManifest = Get-Content -Raw -LiteralPath $ActiveManifestPath -Encoding UTF8 | ConvertFrom-Json
    if ($ExpectedCommit) {
        # Verifying a specific active commit (also after a rollback): use the
        # active manifest's release/contract for the health comparison. The
        # manifest, running image IDs and health report are checked against
        # each other, so a rollback to an older contract can still be verified.
        $expectedRelease = [string](Get-OptionalField $activeManifest 'release_id' '')
        $expectedContract = [string](Get-OptionalField $activeManifest 'api_contract_version' '')
    } else {
        # Verifying current main: the active manifest must also match the
        # checkout's release/contract.
        $expectedRelease = $release.ProductRelease
        $expectedContract = $release.ContractVersion
    }
    if (-not (Test-ActiveArtifact -Manifest $activeManifest -Commit $commit -ProductRelease $expectedRelease -ContractVersion $expectedContract)) {
        throw "The active manifest ($ActiveManifestPath) does not match commit $commit, release $expectedRelease, contract $expectedContract. Activation was not verified."
    }
    $states = Assert-HealthyStack
    $appId = (Invoke-Compose -Arguments @('ps', '-q', 'app')).Trim()
    $runnerId = (Invoke-Compose -Arguments @('ps', '-q', 'sandbox-runner')).Trim()
    if (-not $appId -or -not $runnerId) { throw 'Could not identify the running app/sandbox-runner containers.' }
    $imageFor = { param([string]$name) (@($activeManifest.images) | Where-Object { $_.name -eq $name } | Select-Object -First 1).id }
    $expectedApp = & $imageFor 'xiaoqi-genkit-server'
    $expectedRunner = & $imageFor 'xiaoqi-sandbox-runner'
    $actualApp = (& docker inspect --format '{{.Image}}' $appId 2>$null | Out-String).Trim()
    $actualRunner = (& docker inspect --format '{{.Image}}' $runnerId 2>$null | Out-String).Trim()
    if ($actualApp -ne $expectedApp) { throw 'The running app container image does not match the active manifest.' }
    if ($actualRunner -ne $expectedRunner) { throw 'The running sandbox-runner container image does not match the active manifest.' }
    $appHealth = Get-LocalHealth -Url $AppHealthUrl
    $gatewayHealth = Get-LocalHealth -Url $GatewayHealthUrl
    $publicHealth = Get-VerifiedPublicHealth -Url $PublicHealthUrl
    foreach ($pair in @(@('app', $appHealth), @('gateway', $gatewayHealth), @('public', $publicHealth))) {
        if (-not (Test-ReleaseHealth -Health $pair[1] -ProductRelease $expectedRelease -ContractVersion $expectedContract)) {
            throw "The $($pair[0]) health endpoint does not report release $expectedRelease / contract $expectedContract."
        }
    }
    Write-Host "LOCAL_DEPLOYMENT_VERIFIED commit=$commit release=$expectedRelease contract=$expectedContract app_image=$expectedApp"
    exit 0
}

if ($ExpectedCommit) { throw '-ExpectedCommit is only valid with -Verify.' }

$lockPath = Join-Path ([IO.Path]::GetTempPath()) 'xiaoqi-local-deploy.lock'
$lock = $null
try {
    try {
        $lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch {
        throw "Another local prepare is already running (lock: $lockPath)."
    }
    if ($Push) {
        Write-Host '[GitHub] Publishing the already-reviewed local main commit'
        $pushedCommit = Publish-ReviewedMain -RepositoryRoot $RepositoryRoot
    } else {
        $pushedCommit = $null
    }
    $mainCommit = Get-MainReleaseCommit -RepositoryRoot $RepositoryRoot
    if ($pushedCommit -and $mainCommit -ne $pushedCommit) { throw 'Main changed after push; no prepare was started.' }

    Write-Host '[1/4] Checking the local runtime before any change'
    Assert-PreparePrerequisites
    $activeCommit = 'unknown'
    if (Test-Path -LiteralPath $ActiveManifestPath -PathType Leaf) {
        try { $activeCommit = [string](Get-OptionalField ((Get-Content -Raw -LiteralPath $ActiveManifestPath -Encoding UTF8 | ConvertFrom-Json)) 'source_commit' 'unknown') } catch { }
    }
    Write-Host "ACTIVE_MANIFEST commit=$activeCommit target=$mainCommit release=$($release.ProductRelease) contract=$($release.ContractVersion)"

    Write-Host '[2/4] Waiting for the GitHub Actions artifact of the exact main commit'
    $build = Get-ServerBuildArtifact -RepositoryRoot $RepositoryRoot -ExpectedCommit $mainCommit
    if ($build.Commit -ne $mainCommit -or (Get-MainReleaseCommit -RepositoryRoot $RepositoryRoot) -ne $mainCommit) {
        throw 'Main changed while the artifact was being built. The running service was not changed.'
    }
    $metadata = Invoke-GitHubBuildApi -Path "/repos/Yseven004/xiaoqi_app/actions/artifacts/$($build.ArtifactId)"
    $artifact = Assert-ArtifactMetadata -Metadata $metadata -Commit $mainCommit -ArtifactId $build.ArtifactId
    Write-Host "ARTIFACT_READY run=$($build.RunUrl) artifact_id=$($build.ArtifactId) size=$($artifact.Size)"

    if (-not $Python) {
        $pythonCommand = Get-Command python -ErrorAction SilentlyContinue
        if (-not $pythonCommand) { throw 'Python 3 is required to unpack and verify the artifact.' }
        $Python = $pythonCommand.Source
    }
    if (-not (Test-Path -LiteralPath $Python -PathType Leaf)) {
        $pythonCommand = Get-Command $Python -ErrorAction SilentlyContinue
        if (-not $pythonCommand) { throw "Python executable not found: $Python" }
        $Python = $pythonCommand.Source
    }

    Write-Host '[3/4] Downloading, hashing and unpacking the artifact'
    $releaseRoot = Join-Path $RuntimeRoot 'release'
    $artifactDir = Join-Path (Join-Path $releaseRoot 'artifacts') $mainCommit
    New-Item -ItemType Directory -Path $artifactDir -Force | Out-Null
    $zipPath = Join-Path $artifactDir 'server-release.zip'
    $needDownload = $true
    if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
        $existing = Get-Item -LiteralPath $zipPath
        if ($existing.Length -eq $artifact.Size -and ((Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant() -eq $artifact.Sha256)) {
            $needDownload = $false
            Write-Host "ARTIFACT_DOWNLOAD_REUSED $zipPath"
        } else {
            Remove-Item -LiteralPath $zipPath -Force
        }
    }
    if ($needDownload) {
        Write-Host "ARTIFACT_DOWNLOAD starting bytes=$($artifact.Size) (resumable; may take several minutes)"
        $authHeader = [string](Get-GitHubBuildHeaders).Authorization
        $token = $authHeader -replace '^Bearer\s+', ''
        if (-not $token) { throw 'GitHub authentication unavailable; sign in through Git Credential Manager.' }
        $downloader = Join-Path $DeployDir 'download_artifact.py'
        if (-not (Test-Path -LiteralPath $downloader -PathType Leaf)) { throw "Missing verified artifact downloader: $downloader" }
        $variables = @{
            GITHUB_TOKEN = $token
            XIAOQI_ARTIFACT_API = "https://api.github.com/repos/Yseven004/xiaoqi_app/actions/artifacts/$($build.ArtifactId)/zip"
            XIAOQI_ARTIFACT_SHA256 = $artifact.Sha256
            XIAOQI_ARTIFACT_SIZE = [string]$artifact.Size
            XIAOQI_ARTIFACT_OUTPUT = $zipPath
            XIAOQI_ARTIFACT_WORKERS = '16'
        }
        $saved = @{}
        try {
            foreach ($key in $variables.Keys) {
                $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
                [Environment]::SetEnvironmentVariable($key, $variables[$key], 'Process')
            }
            & $Python $downloader
            if ($LASTEXITCODE -ne 0) { throw 'Artifact download failed. The running service was not changed.' }
        } finally {
            foreach ($key in $variables.Keys) {
                [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process')
            }
        }
        $size = (Get-Item -LiteralPath $zipPath).Length
        $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($size -ne $artifact.Size -or $hash -ne $artifact.Sha256) { throw 'Downloaded artifact failed local size/SHA-256 verification.' }
        Write-Host "ARTIFACT_DOWNLOAD_VERIFIED size=$size sha256=$hash"
    }

    $filesDir = Join-Path $artifactDir 'files'
    if (Test-Path -LiteralPath $filesDir) { Remove-Item -LiteralPath $filesDir -Recurse -Force }
    New-Item -ItemType Directory -Path $filesDir -Force | Out-Null
    & $Python -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" $zipPath $filesDir
    if ($LASTEXITCODE -ne 0) { throw 'Artifact zip extraction failed.' }
    $releaseTgz = Join-Path $filesDir 'release.tgz'
    $releaseSha = Join-Path $filesDir 'release.sha256'
    foreach ($file in @($releaseTgz, $releaseSha)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Artifact is missing $([IO.Path]::GetFileName($file))." }
    }
    $expectedReleaseSha = (Get-Content -LiteralPath $releaseSha -Raw).Trim().ToLowerInvariant()
    if ($expectedReleaseSha -notmatch '^[a-f0-9]{64}$') { throw 'release.sha256 is not a SHA-256 digest.' }
    $actualReleaseSha = (Get-FileHash -LiteralPath $releaseTgz -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualReleaseSha -ne $expectedReleaseSha) { throw 'release.tgz checksum mismatch.' }

    $unpacked = Join-Path $artifactDir 'unpacked'
    if (Test-Path -LiteralPath $unpacked) { Remove-Item -LiteralPath $unpacked -Recurse -Force }
    & $Python (Join-Path $DeployDir 'release_artifact.py') unpack --archive $releaseTgz --output $unpacked --commit $mainCommit --product $release.ProductRelease --contract $release.ContractVersion
    if ($LASTEXITCODE -ne 0) { throw 'Artifact verification failed; nothing was loaded or activated.' }
    $manifest = Get-Content -Raw -LiteralPath (Join-Path $unpacked 'manifest.json') -Encoding UTF8 | ConvertFrom-Json
    if (-not (Test-ActiveArtifact -Manifest $manifest -Commit $mainCommit -ProductRelease $release.ProductRelease -ContractVersion $release.ContractVersion)) {
        throw 'Unpacked manifest failed commit/release/contract/image checks.'
    }
    Write-Host "ARTIFACT_VERIFIED commit=$mainCommit release=$($release.ProductRelease) contract=$($release.ContractVersion) unpacked=$unpacked"

    Write-Host '[4/4] Loading the verified images (running service is not changed)'
    $imagesArchive = Join-Path $unpacked 'images.tar.gz'
    if (-not (Test-Path -LiteralPath $imagesArchive -PathType Leaf)) { throw 'Unpacked artifact is missing images.tar.gz.' }
    & docker load --input $imagesArchive 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw 'docker load failed; the running service was not changed.' }
    foreach ($image in @($manifest.images)) {
        $name = [string](Get-OptionalField $image 'name' '')
        $tag = [string](Get-OptionalField $image 'tag' '')
        $actual = (& docker inspect --format '{{.Id}}|{{.Os}}|{{.Architecture}}' $tag 2>$null | Out-String).Trim()
        $inspectExit = $LASTEXITCODE
        $expected = "$([string](Get-OptionalField $image 'id' ''))|$([string](Get-OptionalField $image 'os' ''))|$([string](Get-OptionalField $image 'architecture' ''))"
        if ($inspectExit -ne 0 -or $actual -ne $expected) { throw "Loaded image does not match the CI manifest: $name (actual=$actual expected=$expected)." }
        Write-Host "IMAGE_VERIFIED $name $tag"
    }

    Write-Host ''
    Write-Host 'PREPARED: artifact verified, images loaded, running service NOT changed.'
    Write-Host "  commit   : $mainCommit"
    Write-Host "  release  : $($release.ProductRelease)"
    Write-Host "  contract : $($release.ContractVersion)"
    Write-Host "  unpacked : $unpacked"
    Write-Host "  images   : loaded as <name>:build-$mainCommit"
    Write-Host ''
    Write-Host 'This entry does NOT activate. Remaining steps are manual; full detail is in'
    Write-Host 'docs/engineering/local-runtime.md ("Local release activation" and "Rollback"):'
    Write-Host '  1. Create the single restore point: stop app/sandbox-runner, copy the data volumes,'
    Write-Host '     and tag the current :local images as :restore for rollback.'
    Write-Host '  2. Tag and activate the prepared images:'
    foreach ($image in @($manifest.images)) {
        $imageName = [string](Get-OptionalField $image 'name' '')
        Write-Host "       docker tag ${imageName}:build-$mainCommit ${imageName}:local"
    }
    Write-Host "       Set-Location '$ActiveDeployDir'"
    Write-Host '       docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env up -d --no-build --pull never app sandbox-runner gateway'
    Write-Host '  3. Update the active manifest/release marker, then verify:'
    Write-Host "       powershell -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Verify -ExpectedCommit $mainCommit"
    Write-Host '  4. Run the health/data checks and cleanup in docs/engineering/local-runtime.md.'
    Write-Host '  Rollback (manual; use the restore point created in step 1):'
    Write-Host '       $restore = ''D:\Pi-Runtime\restore-points\<timestamp>'''
    Write-Host '       docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env stop app sandbox-runner'
    foreach ($image in @($manifest.images)) {
        $imageName = [string](Get-OptionalField $image 'name' '')
        Write-Host "       docker tag ${imageName}:restore ${imageName}:local"
    }
    Write-Host '       copy $restore\deploy\compose*.yaml, active-artifact.json and active-release.txt back,'
    Write-Host '       restore xiaoqi-data/sandbox-results only if the failed activation served no new data, then:'
    Write-Host '       docker compose -f .\compose.yaml -f .\compose.local.yaml --env-file .\single-server.env up -d --no-build --pull never app sandbox-runner gateway'
    Write-Host '  Full commands and verification: docs/engineering/local-runtime.md "Rollback".'
    Write-Host '  Never run docker compose down -v (it deletes the business data volume).'
}
finally {
    if ($null -ne $lock) { $lock.Dispose() }
}

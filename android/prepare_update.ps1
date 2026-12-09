# Produces a local static update directory. Does not build, sign or publish.
[CmdletBinding(DefaultParameterSetName = 'FromPrevious')]
param(
    [Parameter(Mandatory)][string]$Apk,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$Notes,
    [Parameter(Mandatory, ParameterSetName = 'FromPrevious')][string]$ReferenceApk,
    [Parameter(Mandatory, ParameterSetName = 'PinnedIdentity')][string]$ExpectedPackageName,
    [Parameter(Mandatory, ParameterSetName = 'PinnedIdentity')][string[]]$ExpectedSignerSha256,
    [string]$BuildToolsDirectory
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (!$BuildToolsDirectory) {
    $sdk = $env:ANDROID_HOME
    if (!$sdk) { $sdk = $env:ANDROID_SDK_ROOT }
    if (!$sdk) {
        $setting = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'local.properties') |
            Where-Object { $_ -like 'sdk.dir=*' } | Select-Object -First 1
        if ($setting) { $sdk = $setting.Substring(8).Replace('\\', '\') }
    }
    if (!$sdk) { throw 'Specify -BuildToolsDirectory or ANDROID_HOME.' }
    $build = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
    if (!$build) { throw 'Android SDK Build Tools not found.' }
    $BuildToolsDirectory = $build.FullName
}
$aapt = (Get-Item -LiteralPath (Join-Path $BuildToolsDirectory 'aapt2.exe')).FullName
$apksigner = (Get-Item -LiteralPath (Join-Path $BuildToolsDirectory 'apksigner.bat')).FullName

function Read-SignedApk([string]$Path) {
    $fullPath = (Get-Item -LiteralPath $Path).FullName
    $badging = @(& $aapt dump badging $fullPath)
    if ($LASTEXITCODE -ne 0) { throw 'Failed to read APK metadata.' }
    $header = $badging | Where-Object { $_ -like 'package: *' } | Select-Object -First 1
    if ($header -notmatch "^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'") {
        throw 'Expected a standalone APK with a package name, version code and version name.'
    }
    $packageName = $Matches[1]
    $code = [long]$Matches[2]
    $version = $Matches[3]
    if ($header -match "versionCodeMajor='(\d+)'") {
        $code = (([long]$Matches[1]) -shl 32) -bor $code
    }
    if (($header -match " split='") -or $code -le 0) { throw 'Standalone APK with a positive version code required.' }
    $sdkLine = $badging | Where-Object { $_ -match '^(?:minSdkVersion|sdkVersion):' } | Select-Object -First 1
    if ($sdkLine -notmatch "^(?:minSdkVersion|sdkVersion):\s*'(\d+)'") { throw 'Cannot detect numeric minimum SDK.' }
    $minSdk = [int]$Matches[1]
    $abiLine = $badging | Where-Object { $_ -like 'native-code:*' } | Select-Object -First 1
    $abis = if ($abiLine) {
        [regex]::Matches($abiLine, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value }
    } else { 'universal' }
    $signing = @(& $apksigner verify --print-certs $fullPath)
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed.' }
    $signers = @($signing | ForEach-Object {
        if ($_ -match '^(?:V\d+(?:\.\d+)? )?Signer(?: #\d+)?:? certificate SHA-256 digest: ([a-fA-F0-9]{64})$') {
            $Matches[1].ToLowerInvariant()
        }
    } | Sort-Object -Unique)
    if ($signers.Count -eq 0) { throw 'No verified signing certificate.' }
    [pscustomobject]@{ Path=$fullPath; Package=$packageName; Code=$code; Version=$version
        MinSdk=$minSdk; Abis=@($abis); Signers=$signers }
}

$candidate = Read-SignedApk $Apk
if ($PSCmdlet.ParameterSetName -eq 'FromPrevious') {
    $previous = Read-SignedApk $ReferenceApk
    if ($candidate.Code -le $previous.Code) { throw 'Update versionCode must exceed the previous APK.' }
    $ExpectedPackageName = $previous.Package
    $ExpectedSignerSha256 = $previous.Signers
}
$pins = @($ExpectedSignerSha256 | ForEach-Object {
    $pin = $_.Replace(':', '').ToLowerInvariant()
    if ($pin -notmatch '^[a-f0-9]{64}$') { throw 'Invalid SHA-256 certificate fingerprint.' }
    $pin
} | Sort-Object -Unique)
if ($ExpectedPackageName -cne $candidate.Package -or (Compare-Object $pins $candidate.Signers)) {
    throw 'APK identity does not match the trusted package and signing certificate(s).'
}
$size = (Get-Item -LiteralPath $candidate.Path).Length
if ($size -le 0 -or $size -gt 1GB) { throw 'APK exceeds the supported size (1 GiB).' }
$hash = (Get-FileHash -LiteralPath $candidate.Path -Algorithm SHA256).Hash.ToLowerInvariant()
$leaf = "pi-$($candidate.Code)-$hash.apk"
$manifest = [ordered]@{
    versionCode=$candidate.Code; versionName=$candidate.Version; packageName=$candidate.Package
    minSdk=$candidate.MinSdk; abis=$candidate.Abis; size=$size; sha256=$hash; url=$leaf; notes=$Notes
} | ConvertTo-Json
$utf8 = [Text.UTF8Encoding]::new($false)
if ($utf8.GetByteCount($manifest) -gt 65536) { throw 'Release notes exceed the manifest size limit.' }
$directory = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
$target = Join-Path $directory $leaf
$stage = Join-Path $directory ([guid]::NewGuid().ToString() + '.tmp')
$latest = Join-Path $directory 'latest.json'
try {
    if (!(Test-Path -LiteralPath $target)) {
        [IO.File]::Copy($candidate.Path, $stage)
        if ((Get-FileHash -LiteralPath $stage).Hash -ne $hash) { throw 'Staged APK digest mismatch.' }
        [IO.File]::Move($stage, $target)
    } elseif ((Get-FileHash -LiteralPath $target).Hash -ne $hash) {
        throw 'An existing immutable APK failed its digest check.'
    }
    [IO.File]::WriteAllText($stage, $manifest, $utf8)
    if ([IO.File]::Exists($latest)) {
        [IO.File]::Replace($stage, $latest, [System.Management.Automation.Language.NullString]::Value)
    } else {
        [IO.File]::Move($stage, $latest)
    }
    Write-Output $latest
} finally {
    if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
}

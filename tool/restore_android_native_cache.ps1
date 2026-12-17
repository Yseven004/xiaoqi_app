# Restore verified native assets after flutter clean or switching worktrees.
# Cache misses leave the package's normal download and validation in charge.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$shared = Join-Path $root '.dart_tool/hooks_runner/shared'
$cache = Join-Path $env:LOCALAPPDATA 'PiBuildCache'
$lock = Get-Content -Raw -LiteralPath (Join-Path $root 'pubspec.lock')
function Get-NativeDigest($path) {
    $hash = [System.Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($path)
    try { [BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-', '') }
    finally { $stream.Dispose(); $hash.Dispose() }
}
function Restore-NativeAsset($source, $target, $digest) {
    $file = Join-Path $shared $target
    $saved = Join-Path $cache $source
    if ((Test-Path -LiteralPath $file) -and (Get-NativeDigest $file) -eq $digest) {
        if (Test-Path -LiteralPath $saved) { return }
        $from = $file
        $to = $saved
    } elseif ((Test-Path -LiteralPath $saved) -and (Get-NativeDigest $saved) -eq $digest) {
        $from = $saved
        $to = $file
    } else { return }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
    $tmp = "$to.$PID.tmp"
    Copy-Item -LiteralPath $from -Destination $tmp
    if ((Get-NativeDigest $tmp) -ne $digest) { throw 'Native asset mismatch' }
    Move-Item -LiteralPath $tmp -Destination $to -Force
}
$pdf = @{
    arm64='EF8C440D29E2A0820A65554487D23020BD88756EE2D6AAD8F8FB59BAB3B2EB14'
    arm='3D67BE8A7F8A4F77E5A91530FBAB69E0B27A8F4F4DB5D4A0DF512FBFAF40BD27'
    x64='DD8C2880D41BAF4C6406D5D2BF0C1BEFFE42B45E756FF08A9C612AD35D5A5C64'
}
$sql = @{
    arm64='0c2d3bfc8c87abceb21ed72a4bb49964121c5fe1a8ef3848d83ba907d01b6161'
    arm='a42fa9d0f5c006d30b000d4904bc497705191c5d7330b178618546004295bb49'
    x64='949965f0eba976f707ae364cdcb42c342b5f0626081f8d7f0378fb7b52848772'
}
foreach ($abi in $pdf.Keys) {
    if ($lock -match '(?m)^  pdfium_dart:\r?\n(?:    .*\n)*?    version: "0\.2\.5"') {
        Restore-NativeAsset "pdfium-7811/$abi/lib/libpdfium.so" "pdfium_dart/build/chromium_7811/android-$abi/libpdfium.so" $pdf[$abi]
    }
    if ($lock -match '(?m)^  sqlite3:\r?\n(?:    .*\n)*?    version: "3\.5\.2"') {
        $prefix = $sql[$abi].Substring(0,8)
        Restore-NativeAsset "sqlite3-3.5.2/$abi.so" "sqlite3/build/download-$prefix/libsqlite3.so" $sql[$abi]
    }
}

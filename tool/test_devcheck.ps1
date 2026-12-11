#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
$check = Join-Path $root 'devcheck.ps1'
$shell = (Get-Process -Id $PID).Path
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('xiaoqi-devcheck-' + [Guid]::NewGuid())
$missing = 'xiaoqi-test-missing-' + [Guid]::NewGuid()
$repo = Join-Path $fixture 'project with spaces'

function Invoke-GitSetup {
    & git @args
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the temporary Git repository.' }
}

try {
    New-Item -ItemType Directory -Path $repo -Force | Out-Null
    Invoke-GitSetup -C $repo init --quiet
    Invoke-GitSetup -C $repo -c user.email=devcheck@example.invalid -c user.name=Devcheck commit --quiet --allow-empty -m fixture

    $out = (& $shell -NoProfile -NonInteractive -File $check -ProjectRoot $repo -OptionalTools $missing | Out-String)
    if ($LASTEXITCODE -ne 0 -or $out -notmatch 'No matching guidance files\.' -or
        -not $out.Contains("${missing}: not in PATH (optional)")) {
        throw "Missing optional CLI or no-match search was treated as failure: $out"
    }

    Set-Content -LiteralPath (Join-Path $repo 'AGENTS.md') -Value 'Fixture'
    $out = (& $shell -NoProfile -NonInteractive -File $check -ProjectRoot $repo | Out-String)
    if ($LASTEXITCODE -ne 0 -or $out -notmatch 'AGENTS\.md' -or $out -notmatch 'Recent commits:') {
        throw "The successful check did not show repository and guidance details: $out"
    }

    # Preserve native stderr without making it a terminating PowerShell error.
    $stdout = Join-Path $fixture 'stdout.txt'
    $stderr = Join-Path $fixture 'stderr.txt'
    $argumentLine = '-NoProfile -NonInteractive -File "{0}" -ProjectRoot "{1}"' -f $check, $fixture
    $process = Start-Process -FilePath $shell -ArgumentList $argumentLine -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $errors = Get-Content -LiteralPath $stderr -Raw
    if ($process.ExitCode -eq 0 -or $errors -notmatch 'Git status failed') {
        throw "The real Git failure was not preserved (exit $($process.ExitCode)): $errors"
    }
    Write-Output 'Devcheck: optional missing, search no-match, match, and real Git failure passed.'
} finally {
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}

#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ProjectRoot = $PSScriptRoot,
    [string[]]$OptionalTools = @('gh', 'dart')
)

$ErrorActionPreference = 'Stop'
# Classify native exit codes directly, including rg's no-match status.
$PSNativeCommandUseErrorActionPreference = $false

function Find-Application([string]$Name) {
    try {
        Get-Command -Name $Name -CommandType Application -ErrorAction Stop |
            Select-Object -First 1
    } catch [System.Management.Automation.CommandNotFoundException] {
        return $null
    }
}

try {
    Push-Location -LiteralPath $ProjectRoot
} catch {
    [Console]::Error.WriteLine("Cannot open project directory: $ProjectRoot. $($_.Exception.Message)")
    exit 2
}

$previousGitOptionalLocks = $env:GIT_OPTIONAL_LOCKS
try {
    $env:GIT_OPTIONAL_LOCKS = '0'
    Write-Output "Project: $((Get-Location).Path)"
    $git = Find-Application 'git'
    if (-not $git) {
        [Console]::Error.WriteLine('Required command git was not found in this shell.')
        exit 2
    }

    $checks = @(
        @{ Name = 'Git status'; Args = @('status', '--porcelain=v1', '-b') }
        @{ Name = 'Recent commits'; Args = @('log', '-4', '--oneline') }
        @{ Name = 'Git remotes (names only)'; Args = @('remote') }
    )
    foreach ($check in $checks) {
        $arguments = $check.Args
        Write-Output "$($check.Name):"
        & $git.Source @arguments
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            [Console]::Error.WriteLine("$($check.Name) failed (exit $code).")
            exit $code
        }
    }

    Write-Output 'Project guidance files:'
    $rg = Find-Application 'rg'
    if ($rg) {
        & $rg.Source --no-config --files -g 'AGENTS.md' -g '!build/**' -g '!**/.dart_tool/**' .
        $code = $LASTEXITCODE
        if ($code -eq 1) {
            Write-Output 'No matching guidance files.'
        } elseif ($code -ne 0) {
            [Console]::Error.WriteLine("ripgrep failed (exit $code).")
            exit $code
        }
    } else {
        Write-Output 'rg not in PATH; listing tracked and unignored guidance files with Git.'
        $paths = @(& $git.Source ls-files --cached --others --exclude-standard -- 'AGENTS.md' ':(glob)**/AGENTS.md')
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            [Console]::Error.WriteLine("Git file listing failed (exit $code).")
            exit $code
        }
        if ($paths.Count -eq 0) { Write-Output 'No matching guidance files.' }
        else { $paths | Sort-Object -Unique }
    }

    Write-Output 'Optional tools (this shell):'
    foreach ($name in $OptionalTools) {
        $tool = Find-Application $name
        if ($tool) { Write-Output ("${name}: {0}" -f $tool.Source) }
        else { Write-Output ("${name}: not in PATH (optional)") }
    }
    exit 0
} finally {
    $env:GIT_OPTIONAL_LOCKS = $previousGitOptionalLocks
    Pop-Location
}

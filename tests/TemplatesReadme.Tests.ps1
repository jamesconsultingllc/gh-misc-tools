#Requires -Version 7.4
# Runs the "Updating Stack-Specific Rules" commands from agents/templates/README.md
# against fake gh and git executables, so nothing touches GitHub or a real repository.
# Needs 7.4: only from 7.4 does a failed native command stop the blocks.

BeforeAll {
    $readme = Join-Path $PSScriptRoot '..' 'agents' 'templates' 'README.md'
    $section = ((Get-Content -LiteralPath $readme -Raw) -split '## Updating Stack-Specific Rules')[1]
    $section = ($section -split '\r?\n## ')[0]
    $script:Blocks = @([regex]::Matches($section, '```powershell\r?\n(.*?)```', 'Singleline') |
        ForEach-Object { $_.Groups[1].Value })

    $script:Bin = Join-Path ([IO.Path]::GetTempPath()) ("fakebin-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:Bin | Out-Null
    if ($IsWindows) {
        Set-Content -LiteralPath (Join-Path $script:Bin 'git.cmd') -Value @(
            '@echo off'
            '>>"%FAKE_LOG%" echo git %*'
            'if "%1"=="switch" if not defined FAKE_SWITCH_OK exit /b 128'
            'if "%1"=="branch" echo(%FAKE_CURRENT%'
            'exit /b 0')
        Set-Content -LiteralPath (Join-Path $script:Bin 'gh.cmd') -Value @(
            '@echo off'
            '>>"%FAKE_LOG%" echo gh %*'
            'if "%1 %2"=="repo clone" mkdir template-client'
            'if "%1 %2"=="repo view" echo(%FAKE_BASE%'
            'exit /b 0')
    }
    else {
        Set-Content -LiteralPath (Join-Path $script:Bin 'git') -Value @(
            '#!/bin/sh'
            'echo "git $*" >> "$FAKE_LOG"'
            'case "$1" in switch) [ -n "$FAKE_SWITCH_OK" ] || exit 128 ;; branch) echo "$FAKE_CURRENT" ;; esac'
            'exit 0')
        Set-Content -LiteralPath (Join-Path $script:Bin 'gh') -Value @(
            '#!/bin/sh'
            'echo "gh $*" >> "$FAKE_LOG"'
            'case "$1 $2" in "repo clone") mkdir -p template-client ;; "repo view") echo "$FAKE_BASE" ;; esac'
            'exit 0')
        chmod +x (Join-Path $script:Bin 'git') (Join-Path $script:Bin 'gh')
    }

    # Runs both blocks in one scope, as a user pasting them into one session
    # would. The second block runs even when the first one stops. -PSVersion
    # makes the blocks see that version instead of the running one.
    function script:Invoke-Steps {
        param([string]$Base, [string]$Current, [switch]$SwitchOk, [string]$PSVersion)
        if ($script:Blocks.Count -ne 2) { throw "Expected two powershell blocks in the README section, found $($script:Blocks.Count)." }
        $blocks = $script:Blocks
        if ($PSVersion) {
            $blocks = $blocks -replace '\$PSVersionTable\.PSVersion', "([System.Management.Automation.SemanticVersion]'$PSVersion')"
        }
        $work = Join-Path ([IO.Path]::GetTempPath()) ("readme-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work | Out-Null
        $env:FAKE_LOG = Join-Path $work 'calls.log'
        $env:FAKE_BASE = $Base
        $env:FAKE_CURRENT = $Current
        $env:FAKE_SWITCH_OK = if ($SwitchOk) { '1' } else { $null }
        $oldPath = $env:PATH
        $env:PATH = $script:Bin + [IO.Path]::PathSeparator + $env:PATH
        Push-Location -LiteralPath $work
        $errors = [System.Collections.Generic.List[string]]::new()
        try {
            & {
                try { . ([scriptblock]::Create($blocks[0])) } catch { $errors.Add("1: $_") }
                try { . ([scriptblock]::Create($blocks[1])) } catch { $errors.Add("2: $_") }
            }
        }
        finally {
            Pop-Location
            $env:PATH = $oldPath
        }
        $calls = if (Test-Path -LiteralPath $env:FAKE_LOG) { @(Get-Content -LiteralPath $env:FAKE_LOG) } else { @() }
        Remove-Item -LiteralPath $work -Recurse -Force
        [pscustomobject]@{ Errors = @($errors); Calls = $calls }
    }
}

AfterAll {
    Remove-Item -LiteralPath $script:Bin -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_LOG, Env:FAKE_BASE, Env:FAKE_CURRENT, Env:FAKE_SWITCH_OK -ErrorAction SilentlyContinue
}

Describe 'templates README: updating stack-specific rules' {
    It 'has the two command blocks' {
        $script:Blocks.Count | Should -Be 2
    }

    It 'stops both blocks on PowerShell older than 7.4, before any command runs' {
        $r = Invoke-Steps -Base 'develop' -Current 'docs/update-client-rules' -SwitchOk -PSVersion '7.3.12'
        $r.Errors | Should -Be @(
            '1: Needs PowerShell 7.4 or later; this is 7.3.12. Nothing was run.'
            '2: Needs PowerShell 7.4 or later; this is 7.3.12. Nothing was committed.')
        $r.Calls | Should -BeNullOrEmpty
    }

    It 'runs on PowerShell 7.4.0' {
        $r = Invoke-Steps -Base 'develop' -Current 'docs/update-client-rules' -SwitchOk -PSVersion '7.4.0'
        $r.Errors | Should -BeNullOrEmpty
        $r.Calls | Where-Object { $_ -match '^git push' } | Should -Be 'git push -u origin docs/update-client-rules'
    }

    It 'stops when the branch cannot be created, and commits and pushes nothing' {
        $r = Invoke-Steps -Base 'develop' -Current 'develop'
        $r.Errors.Count | Should -Be 2
        $r.Calls | Where-Object { $_ -match '^git (commit|push|add)' } | Should -BeNullOrEmpty
        $r.Calls | Where-Object { $_ -match '^gh pr create' } | Should -BeNullOrEmpty
    }

    It 'stops before branching when GitHub returns no default branch' {
        $r = Invoke-Steps -Base '' -Current 'develop' -SwitchOk
        $r.Errors[0] | Should -Match '^1: '
        $r.Calls | Where-Object { $_ -match '^git (switch|commit|push)' } | Should -BeNullOrEmpty
    }

    It 'pushes the new branch by name and opens the pull request from it' {
        $r = Invoke-Steps -Base 'develop' -Current 'docs/update-client-rules' -SwitchOk
        $r.Errors | Should -BeNullOrEmpty
        $r.Calls | Should -Contain 'git switch -c docs/update-client-rules origin/develop'
        $r.Calls | Where-Object { $_ -match '^git push' } | Should -Be 'git push -u origin docs/update-client-rules'
        $r.Calls | Where-Object { $_ -match '^gh pr create' } | Should -Be 'gh pr create --base develop --head docs/update-client-rules --fill'
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:SourceScript = Join-Path $PSScriptRoot '..' 'agents' 'templates' 'Sync-SharedAgents.ps1'
    $script:Org = 'acme'
    $script:Base = 'c' * 40
    $script:Blob = 'd' * 40

    function ConvertTo-Lf { param([string]$Text) $Text -replace "`r`n", "`n" }

    $script:Shared = ConvertTo-Lf @'
# Agent Instructions

Intro.

## Alpha

Alpha rules.

## Beta

Beta rules.
'@
    $script:Shared += "`n"

    function Set-RepoRoute {
        param([string]$Name = 'template-client', $RemoteText)
        $repo = "repos/$script:Org/$Name"
        Set-GhRoute "GET $repo" (New-GhResult -Json @{ default_branch = 'main' })
        Set-GhRoute "GET $repo/git/ref/heads/main" (New-GhResult -Json @{ object = @{ sha = $script:Base } })
        $key = "GET $repo/contents/AGENTS.md?ref=$script:Base"
        if ($null -eq $RemoteText) { Set-GhRoute $key (New-GhError 404 'Not Found') }
        else { Set-GhRoute $key (New-GhResult -Json (New-GhContent -Path 'AGENTS.md' -Text $RemoteText -Sha $script:Blob)) }
    }

    # Routes for -Apply that behave like GitHub: the PUT stores the file and
    # the read-back returns it.
    function Set-ApplyRoute {
        param([string]$Name = 'template-client')
        $repo = "repos/$script:Org/$Name"
        $global:Written = @{}
        Set-GhRoute "POST $repo/git/refs" { param($b) New-GhResult -Json @{ ref = $b.ref } }
        Set-GhRoute "PUT $repo/contents/AGENTS.md" {
            param($b)
            $global:Written[$b.branch] = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b.content))
            New-GhResult -Json @{ content = @{ sha = 'e' * 40 } }
        }
        Add-GhPatternRoute "^GET $([regex]::Escape($repo))/contents/AGENTS\.md\?ref=(chore/sync-shared-agents-[0-9a-f]{12})$" {
            param($b)
            $branch = ($global:GhMockCalls[-1].Path -split 'ref=')[1]
            New-GhResult -Json (New-GhContent -Path 'AGENTS.md' -Text $global:Written[$branch])
        }
        Set-GhRoute "POST $repo/pulls" { param($b) New-GhResult -Json @{ html_url = "https://github.com/$script:Org/$Name/pull/7" } }
    }

    function Invoke-Sync {
        param([hashtable]$Parameters = @{})
        $p = @{ Org = $script:Org; Repos = @('template-client') }
        foreach ($key in $Parameters.Keys) { $p[$key] = $Parameters[$key] }
        Invoke-ScriptUnderTest -Path $script:SyncScript -Parameters $p
    }

    function Get-WriteCall { @($global:GhMockCalls | Where-Object Method -in 'POST', 'PUT') }

    # Commits each version of the shared file in order, then the current one,
    # so the script can tell outdated shared text from local edits.
    function Set-SharedHistory {
        param([string[]]$Versions)
        $file = Join-Path $script:Root '_shared' 'AGENTS.md'
        git -C $script:Root -c init.defaultBranch=main init -q
        foreach ($text in @($Versions) + $script:Shared) {
            [IO.File]::WriteAllText($file, $text)
            git -C $script:Root -c core.autocrlf=false add -- '_shared/AGENTS.md'
            git -C $script:Root -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit -q --no-verify -m 'version'
            if ($LASTEXITCODE -ne 0) { throw 'git commit failed in the test setup.' }
        }
    }
}

Describe 'Sync-SharedAgents.ps1' {
    BeforeEach {
        Initialize-GhMock
        Mock gh { Invoke-GhMock -Arguments $args }
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Root = $root
        New-Item -ItemType Directory -Path (Join-Path $root '_shared') -Force | Out-Null
        $script:SyncScript = Join-Path $root 'Sync-SharedAgents.ps1'
        Copy-Item -LiteralPath $script:SourceScript -Destination $script:SyncScript
        [IO.File]::WriteAllText((Join-Path $root '_shared' 'AGENTS.md'), $script:Shared)
    }

    Context 'reading and comparing' {
        It 'fails before calling GitHub when the shared source is missing' {
            Remove-Item -LiteralPath (Join-Path $root '_shared' 'AGENTS.md')
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'Shared source not found'
            $global:GhMockCalls.Count | Should -Be 0
        }

        It 'fails before reading history or calling GitHub when the shared source is <Case>' -ForEach @(
            @{ Case = 'empty'; Text = '' }
            @{ Case = 'only whitespace'; Text = " `r`n`t`n  `n" }
        ) {
            [IO.File]::WriteAllText((Join-Path $root '_shared' 'AGENTS.md'), $Text)
            Set-RepoRoute -RemoteText $script:Shared
            Set-ApplyRoute
            $r = Invoke-Sync @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'Cannot use .*AGENTS\.md: .*is empty'
            $r.Output | Should -Not -Match 'Known versions'
            $global:GhMockCalls.Count | Should -Be 0
        }

        It 'reports no change when the target already matches' {
            Set-RepoRoute -RemoteText ($script:Shared -replace "`n", "`r`n")
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'template-client\s+No changes'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'shows a change in letter case only as a difference and writes nothing' {
            $old = $script:Shared -replace 'Alpha rules', 'alpha rules'
            Set-SharedHistory -Versions $old
            Set-RepoRoute -RemoteText $old
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match '-alpha rules\.'
            $r.Output | Should -Match '\+Alpha rules\.'
            $r.Output | Should -Match 'template-client\s+Differs'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'fails and proposes nothing when a read fails' {
            Set-RepoRoute -RemoteText 'old'
            Set-GhRoute "GET repos/$script:Org/template-client/contents/AGENTS.md?ref=$script:Base" (New-GhError 403 'Forbidden')
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'template-client\s+Failed\s+Cannot read AGENTS\.md: .*HTTP 403'
            $r.Output | Should -Not -Match 'Differences in'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'does not treat an unreadable repository as a missing file' {
            Set-GhRoute "GET repos/$script:Org/template-client" (New-GhError 404 'Not Found')
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'Cannot read the repository'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'proposes the file when AGENTS.md is confirmed absent' {
            Set-RepoRoute -RemoteText $null
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'does not exist on main'
            $r.Output | Should -Match '\+## Alpha'
        }

        It 'keeps going after one repository fails, then exits 1' {
            Set-RepoRoute -Name 'template-client' -RemoteText 'x'
            Set-GhRoute "GET repos/$script:Org/template-client/git/ref/heads/main" (New-GhError 500 'Server Error')
            Set-RepoRoute -Name 'template-server' -RemoteText $script:Shared
            $r = Invoke-Sync -Parameters @{ Repos = @('template-client', 'template-server') }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'template-client\s+Failed'
            $r.Output | Should -Match 'template-server\s+No changes'
        }

        It 'rejects -Apply together with -DryRun' {
            $r = Invoke-Sync -Parameters @{ Apply = $true; DryRun = $true }

            $r.ExitCode | Should -Be 2
            $global:GhMockCalls.Count | Should -Be 0
        }
    }

    Context 'merging' {
        It 'updates outdated shared text and keeps sections that exist only in the target, in place' {
            Set-SharedHistory -Versions (ConvertTo-Lf "# Agent Instructions`n`nOld intro.`n`n## Alpha`n`nOld alpha.`n`n## Beta`n`nBeta rules.`n")
            $remote = ConvertTo-Lf @'
# Agent Instructions

Old intro.

## Alpha

Old alpha.

## Local

Keep me.

```text
## Not a heading
```

## Beta

Beta rules.
'@
            $expected = ConvertTo-Lf @'
# Agent Instructions

Intro.

## Alpha

Alpha rules.

## Local

Keep me.

```text
## Not a heading
```

## Beta

Beta rules.
'@
            Set-RepoRoute -RemoteText $remote
            Set-ApplyRoute
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'Keeping 1 section'
            @($global:Written.Values)[0] | Should -BeExactly "$expected`n"
        }

        It 'stops when a target heading differs from a shared heading only in letter case' {
            Set-RepoRoute -RemoteText ($script:Shared -replace '## Alpha', '## alpha')
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'template-client\s+Stopped\s+.*only in letter case'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'stops when the target repeats a heading' {
            Set-RepoRoute -RemoteText ($script:Shared + "`n## Local`n`nOne.`n`n## Local`n`nTwo.`n")
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match "Stopped\s+.*'## Local' more than once"
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'stops and shows the edit when a shared section has local edits' {
            Set-SharedHistory -Versions (ConvertTo-Lf "# Agent Instructions`n`nIntro.`n`n## Beta`n`nOld beta.`n")
            Set-RepoRoute -RemoteText ($script:Shared -replace 'Beta rules\.', "Beta rules.`n`nRepo-only note.")
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match "Differences in '## Beta' in acme/template-client"
            $r.Output | Should -Match '-Repo-only note\.'
            $r.Output | Should -Match "template-client\s+Stopped\s+Local edits in shared text: '## Beta'"
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'counts any other shared text as a local edit when there is no git history' {
            Set-RepoRoute -RemoteText ($script:Shared -replace 'Intro\.', 'Our intro.')
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'no git history found'
            $r.Output | Should -Match 'Stopped\s+Local edits in shared text: the text before the first ## heading'
        }

        # git rev-parse exits 128 outside a repository, and git diff exits 1
        # when the texts differ. Neither may stop the script.
        It 'handles expected git exit codes when the caller stops on failed native commands' {
            Set-RepoRoute -RemoteText ($script:Shared -replace 'Intro\.', 'Our intro.')
            $previous = $global:PSNativeCommandUseErrorActionPreference
            $global:PSNativeCommandUseErrorActionPreference = $true
            try { $r = Invoke-Sync }
            finally { $global:PSNativeCommandUseErrorActionPreference = $previous }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'Shared source: .*\(a local copy of gh-misc-tools\)'
            $r.Output | Should -Match '\+Intro\.'
            $r.Output | Should -Match 'Stopped\s+Local edits in shared text: the text before the first ## heading'
            $r.Error | Should -Not -Match 'non-zero exit code'
        }

        It 'removes a section that the shared copy no longer has' {
            $old = $script:Shared + "`n## Gamma`n`nGamma rules.`n"
            Set-SharedHistory -Versions $old
            Set-RepoRoute -RemoteText $old
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match "Removing 1 section\(s\) that the shared copy no longer has: '## Gamma'"
            $r.Output | Should -Match '-## Gamma'
            $r.Output | Should -Match 'template-client\s+Differs'
        }

        It 'stops when a section the shared copy no longer has was edited locally' {
            Set-SharedHistory -Versions ($script:Shared + "`n## Gamma`n`nGamma rules.`n")
            Set-RepoRoute -RemoteText ($script:Shared + "`n## Gamma`n`nGamma rules, changed here.`n")
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match "Stopped\s+Local edits in shared text: '## Gamma' \(removed from the shared copy\)"
        }
    }

    Context 'applying' {
        BeforeEach {
            # The target holds an old version of the shared file.
            Set-SharedHistory -Versions "# Old`n"
        }

        It 'opens a pull request from a new branch and never writes to the default branch' {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'template-client\s+PR opened\s+https://github\.com/acme/template-client/pull/7'

            $refCall = $global:GhMockCalls | Where-Object Key -eq "POST repos/$script:Org/template-client/git/refs"
            $refCall.Body.sha | Should -Be $script:Base
            $refCall.Body.ref | Should -Match '^refs/heads/chore/sync-shared-agents-[0-9a-f]{12}$'
            $branch = $refCall.Body.ref -replace '^refs/heads/', ''

            $put = @($global:GhMockCalls | Where-Object Method -eq 'PUT')
            $put.Count | Should -Be 1
            $put[0].Body.branch | Should -Be $branch
            $put[0].Body.branch | Should -Not -Be 'main'
            $put[0].Body.sha | Should -Be $script:Blob
            $global:Written[$branch] | Should -BeExactly $script:Shared

            $pr = $global:GhMockCalls | Where-Object Key -eq "POST repos/$script:Org/template-client/pulls"
            $pr.Body.base | Should -Be 'main'
            $pr.Body.head | Should -Be $branch
        }

        It 'fails and opens no pull request when the write fails' {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            Set-GhRoute "PUT repos/$script:Org/template-client/contents/AGENTS.md" (New-GhError 409 'Conflict')
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'template-client\s+Failed\s+Cannot commit to branch'
            $global:GhMockCalls.Key | Should -Not -Contain "POST repos/$script:Org/template-client/pulls"
        }

        It 'fails, opens no pull request and names the branch to delete when the read-back <Case>' -ForEach @(
            @{ Case = 'does not match'; Message = 'does not match what was sent'
                Response = { New-GhResult -Json (New-GhContent -Path 'AGENTS.md' -Text 'tampered') } }
            @{ Case = 'fails'; Message = 'Cannot read the file back from branch .*HTTP 502'
                Response = { New-GhError 502 'Bad Gateway' } }
        ) {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            Add-GhPatternRoute '^GET .*\?ref=chore/' (& $Response)
            $global:GhMockPatterns.Reverse()
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match $Message
            $r.Output | Should -Match 'Branch chore/sync-shared-agents-[0-9a-f]{12} was created; delete it before you run again'
            $global:GhMockCalls.Key | Should -Not -Contain "POST repos/$script:Org/template-client/pulls"
        }

        It 'removes the temporary request file when writing it fails' {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            $global:BodyFiles = [Collections.Generic.List[string]]::new()
            Mock Set-Content {
                $global:BodyFiles.Add($LiteralPath[0])
                [IO.File]::WriteAllText($LiteralPath[0], '{"ref":')
                throw 'simulated full disk'
            }
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'template-client\s+Failed\s+.*simulated full disk'
            @($global:GhMockCalls | Where-Object Method -ne 'GET').Count | Should -Be 0
            $global:BodyFiles.Count | Should -Be 1
            Test-Path -LiteralPath $global:BodyFiles[0] | Should -BeFalse
        }

        It 'reports a temporary request file it cannot remove' {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            $global:BodyFiles = [Collections.Generic.List[string]]::new()
            Mock Set-Content {
                $global:BodyFiles.Add($LiteralPath[0])
                Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters
            }
            Mock Remove-Item { Microsoft.PowerShell.Management\Remove-Item @PesterBoundParameters }
            Mock Remove-Item { throw 'simulated locked file' } -ParameterFilter { $global:BodyFiles -contains $LiteralPath[0] }
            try {
                $r = Invoke-Sync -Parameters @{ Apply = $true }

                $r.ExitCode | Should -Be 0
                $r.Output | Should -Match 'template-client\s+PR opened'
                $global:BodyFiles.Count | Should -BeGreaterThan 0
                $r.Error | Should -Match ('Could not remove the temporary file ' + [regex]::Escape($global:BodyFiles[0]))
            }
            finally {
                $global:BodyFiles | Where-Object { [IO.File]::Exists($_) } | ForEach-Object { [IO.File]::Delete($_) }
            }
        }
    }
}

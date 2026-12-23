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
}

Describe 'Sync-SharedAgents.ps1' {
    BeforeEach {
        Initialize-GhMock
        Mock gh { Invoke-GhMock -Arguments $args }
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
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

        It 'reports no change when the target already matches' {
            Set-RepoRoute -RemoteText ($script:Shared -replace "`n", "`r`n")
            $r = Invoke-Sync

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'template-client\s+No changes'
            Get-WriteCall | Should -BeNullOrEmpty
        }

        It 'shows a change in letter case only as a difference and writes nothing' {
            Set-RepoRoute -RemoteText ($script:Shared -replace 'Alpha rules', 'alpha rules')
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
        It 'keeps sections that exist only in the target, in place' {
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
    }

    Context 'applying' {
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

        It 'fails and opens no pull request when the file read back does not match' {
            Set-RepoRoute -RemoteText "# Old`n"
            Set-ApplyRoute
            Add-GhPatternRoute '^GET .*\?ref=chore/' (New-GhResult -Json (New-GhContent -Path 'AGENTS.md' -Text 'tampered'))
            $global:GhMockPatterns.Reverse()
            $r = Invoke-Sync -Parameters @{ Apply = $true }

            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'does not match what was sent'
            $global:GhMockCalls.Key | Should -Not -Contain "POST repos/$script:Org/template-client/pulls"
        }
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Deployer = Join-Path $PSScriptRoot '..' 'agents' 'skills' 'Deploy-Skill.ps1'
    $script:Repo = 'repos/jamesconsultingllc/gh-misc-tools'
    $script:Commit = 'c' * 40
    $script:TreeSha = 'd' * 40
    $script:Skill = 'my-skill'
    $script:Files = [ordered]@{
        'SKILL.md'            = "# My skill`n`nDo the thing.`n"
        'references/guide.md' = "Guide v1`n"
    }
    $script:Utf8 = [Text.UTF8Encoding]::new($false)

    # Git's own object id for the bytes, so the test does not reuse the
    # script's hashing code.
    function Get-GitId {
        param([byte[]]$Bytes)
        $tmp = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllBytes($tmp, $Bytes)
        try { (git hash-object --no-filters -- $tmp).Trim() }
        finally { Remove-Item -LiteralPath $tmp -Force }
    }

    # Registers the GitHub API responses for one skill at one commit.
    # -Blobs lets a test replace the blob response for one path.
    # -Executable lists the paths that git records with mode 100755.
    function Set-SkillSource {
        param(
            $Files = $script:Files,
            [string]$Ref = 'main',
            [object[]]$ExtraEntries = @(),
            [hashtable]$Blobs = @{},
            [string[]]$Executable = @()
        )
        Set-GhRoute "GET $script:Repo/commits/$Ref" (New-GhResult -Json @{ sha = $script:Commit })
        Set-GhRoute "GET $script:Repo/contents/agents/skills?ref=$script:Commit" (New-GhResult -Json @(
                @{ name = $script:Skill; path = "agents/skills/$script:Skill"; type = 'dir'; sha = $script:TreeSha }
                @{ name = 'other-skill'; path = 'agents/skills/other-skill'; type = 'dir'; sha = ('e' * 40) }
                @{ name = 'Deploy-Skill.ps1'; path = 'agents/skills/Deploy-Skill.ps1'; type = 'file'; sha = ('f' * 40) }
            ))
        $entries = [Collections.Generic.List[object]]::new()
        $dirs = [Collections.Generic.HashSet[string]]::new()
        foreach ($path in $Files.Keys) {
            $parts = $path.Split('/')
            for ($i = 1; $i -lt $parts.Count; $i++) {
                $dir = $parts[0..($i - 1)] -join '/'
                if ($dirs.Add($dir)) { $entries.Add(@{ path = $dir; mode = '040000'; type = 'tree'; sha = ('a' * 40) }) }
            }
            $bytes = $script:Utf8.GetBytes($Files[$path])
            $sha = Get-GitId $bytes
            $mode = if ($Executable -contains $path) { '100755' } else { '100644' }
            $entries.Add(@{ path = $path; mode = $mode; type = 'blob'; sha = $sha; size = $bytes.Length })
            $blob = if ($Blobs.ContainsKey($path)) { $Blobs[$path] } else {
                New-GhResult -Json @{ sha = $sha; size = $bytes.Length; encoding = 'base64'; content = [Convert]::ToBase64String($bytes) }
            }
            Set-GhRoute "GET $script:Repo/git/blobs/$sha" $blob
        }
        foreach ($e in $ExtraEntries) { $entries.Add($e) }
        Set-GhRoute "GET $script:Repo/git/trees/$($script:TreeSha)?recursive=1" (New-GhResult -Json @{
                sha = $script:TreeSha; truncated = $false; tree = $entries.ToArray()
            })
    }

    function Invoke-Deployer {
        param([hashtable]$Parameters)
        Invoke-ScriptUnderTest -Path $script:Deployer -Parameters $Parameters
    }

    function Write-Tree {
        param([string]$Root, $Files)
        foreach ($path in $Files.Keys) {
            $full = Join-Path $Root $path
            New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
            [IO.File]::WriteAllText($full, $Files[$path])
        }
    }

    # Relative path (exact letter case) => text, for every file under $Root.
    function Read-Tree {
        param([string]$Root)
        $map = [ordered]@{}
        if (-not (Test-Path -LiteralPath $Root)) { return $map }
        $prefix = (Get-Item -LiteralPath $Root -Force).FullName.TrimEnd([IO.Path]::DirectorySeparatorChar).Length + 1
        foreach ($f in Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Sort-Object FullName) {
            $map[$f.FullName.Substring($prefix).Replace('\', '/')] = [IO.File]::ReadAllText($f.FullName)
        }
        return $map
    }

    function Get-Leftover {
        param([string]$Root)
        @(Get-ChildItem -LiteralPath $Root -Recurse -Directory -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '\.(new|old)-[0-9a-f]{12}$' })
    }

    # A folder link that needs no admin rights: a junction on Windows, a
    # symbolic link elsewhere.
    function New-FolderLink {
        param([string]$Path, [string]$Target)
        $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $type -Path $Path -Target $Target | Out-Null
    }

    # Unix only: whether the owner may run the file.
    function Test-UserExecute {
        param([string]$Path)
        ([IO.File]::GetUnixFileMode($Path) -band [IO.UnixFileMode]::UserExecute) -ne 0
    }
}

Describe 'Deploy-Skill.ps1' {
    BeforeEach {
        Initialize-GhMock
        Mock gh { Invoke-GhMock -Arguments $args }
        $script:RealHome = $HOME
        $fakeHome = Join-Path $TestDrive ('home-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $fakeHome | Out-Null
        Set-Variable -Name HOME -Value $fakeHome -Scope Global -Force
        if ($HOME -ne $fakeHome) { throw 'Could not point HOME at the test folder.' }
        $repo = Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repo | Out-Null
    }
    AfterEach {
        Set-Variable -Name HOME -Value $script:RealHome -Scope Global -Force
    }

    Context 'install choices' {
        It 'installs per user under <Expected> for -Agent <Agent>' -ForEach @(
            @{ Agent = 'copilot'; Expected = '.copilot/skills' }
            @{ Agent = 'claude'; Expected = '.claude/skills' }
            @{ Agent = 'neutral'; Expected = '.agents/skills' }
        ) {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; Agent = $Agent }

            $r.ExitCode | Should -Be 0
            $installed = Read-Tree (Join-Path $fakeHome $Expected $script:Skill)
            $installed.Keys | Should -Be @($script:Files.Keys | Sort-Object)
            foreach ($k in $script:Files.Keys) { $installed[$k] | Should -BeExactly $script:Files[$k] }
            $others = @('.copilot', '.claude', '.agents') | Where-Object { -not $Expected.StartsWith($_) }
            foreach ($o in $others) { Join-Path $fakeHome $o | Should -Not -Exist }
        }

        It 'installs per user into all three folders by default' {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill }

            $r.ExitCode | Should -Be 0
            foreach ($root in '.copilot/skills', '.claude/skills', '.agents/skills') {
                (Read-Tree (Join-Path $fakeHome $root $script:Skill)).Keys | Should -Be @($script:Files.Keys | Sort-Object)
            }
        }

        It 'installs once when two per-user folders are one folder through a link (<Existing>)' -ForEach @(
            @{ Existing = 'new install' }, @{ Existing = 'update' }
        ) {
            $agents = Join-Path $fakeHome '.agents' 'skills'
            New-Item -ItemType Directory -Path $agents -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $fakeHome '.claude') | Out-Null
            $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            New-Item -ItemType $type -Path (Join-Path $fakeHome '.claude' 'skills') -Target $agents | Out-Null
            if ($Existing -eq 'update') {
                Write-Tree (Join-Path $agents $script:Skill) @{ 'SKILL.md' = "old`n"; 'stale.md' = "old`n" }
            }
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'is the same folder as'
            foreach ($root in '.copilot/skills', '.claude/skills', '.agents/skills') {
                (Read-Tree (Join-Path $fakeHome $root $script:Skill)).Keys | Should -Be @($script:Files.Keys | Sort-Object)
            }
            @(Get-ChildItem -LiteralPath $agents -Force | ForEach-Object Name) | Should -Be @($script:Skill)
        }

        It 'installs into a repository under .github, .claude and .agents' {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 0
            foreach ($root in '.github/skills', '.claude/skills', '.agents/skills') {
                (Read-Tree (Join-Path $repo $root $script:Skill))['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
            }
            Get-ChildItem -LiteralPath $fakeHome -Force | Should -BeNullOrEmpty
        }

        It 'reads every file from the one commit that -Ref resolved to' {
            Set-SkillSource -Ref 'v1.2.0'
            $r = Invoke-Deployer @{ SkillName = $script:Skill; Agent = 'copilot'; Ref = 'v1.2.0' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match "at $script:Commit \(v1\.2\.0\)"
            $refs = @($global:GhMockCalls | Where-Object { $_.Path -like '*ref=*' })
            $refs | Should -Not -BeNullOrEmpty
            $refs | ForEach-Object { $_.Path | Should -Match "ref=$script:Commit$" }
            $global:GhMockCalls | Where-Object { $_.Method -ne 'GET' } | Should -BeNullOrEmpty
        }
    }

    Context 'arguments' {
        It 'rejects an explicitly blank -TargetRepoPath (<Label>) instead of installing per user' -ForEach @(
            @{ Label = 'empty'; Value = '' }
            @{ Label = 'spaces'; Value = '   ' }
        ) {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $Value }

            $r.ExitCode | Should -Be 2
            $r.Error | Should -Match 'TargetRepoPath is blank'
            $global:GhMockCalls | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $fakeHome -Force | Should -BeNullOrEmpty
        }

        It 'rejects the skill name <Name>' -ForEach @(
            @{ Name = '' }, @{ Name = '.' }, @{ Name = '..' }, @{ Name = '../templates' }
            @{ Name = 'a/b' }, @{ Name = 'a\b' }, @{ Name = '-x' }, @{ Name = 'two words' }
        ) {
            $r = Invoke-Deployer @{ SkillName = $Name; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 2
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }

        It 'rejects <Label> with exit code 2 before reading anything' -ForEach @(
            @{ Label = 'an unknown -Agent'; Extra = @{ Agent = 'bogus' }; Match = '-Agent' }
            @{ Label = 'a bad -SourceOwner'; Extra = @{ SourceOwner = 'bad/owner' }; Match = '-SourceOwner' }
            @{ Label = 'a bad -SourceRepo'; Extra = @{ SourceRepo = '..' }; Match = '-SourceRepo' }
            @{ Label = 'a -Ref with ..'; Extra = @{ Ref = 'release..x' }; Match = '-Ref' }
            @{ Label = 'a blank -Ref'; Extra = @{ Ref = '' }; Match = '-Ref' }
        ) {
            $r = Invoke-Deployer (@{ SkillName = $script:Skill; TargetRepoPath = $repo } + $Extra)

            $r.ExitCode | Should -Be 2
            $r.Error | Should -Match ([regex]::Escape($Match))
            $global:GhMockCalls | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }

        It 'exits with 2 under pwsh -File for <Label>' -ForEach @(
            @{ Label = 'a bad -Ref'; Arguments = @('-SkillName', 'x', '-Ref', 'a..b') }
            @{ Label = 'an unknown -Agent'; Arguments = @('-SkillName', 'x', '-Agent', 'bogus') }
            @{ Label = 'an unknown parameter'; Arguments = @('-SkillName', 'x', '-Bogus', 'y') }
            @{ Label = 'an extra argument'; Arguments = @('x', 'y') }
        ) {
            $pwsh = (Get-Process -Id $PID).Path
            & $pwsh -NoProfile -NonInteractive -File $script:Deployer @Arguments 2>$null | Out-Null
            $LASTEXITCODE | Should -Be 2
        }

        It 'fails when the target repository folder does not exist' {
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = (Join-Path $TestDrive 'missing') }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'not found'
            $global:GhMockCalls | Should -BeNullOrEmpty
        }
    }

    Context 'source checks' {
        It 'fails when the skill does not exist and lists the available skills' {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = 'no-such-skill'; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match "Skill 'no-such-skill' was not found"
            $r.Error | Should -Match 'Available: my-skill, other-skill'
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }

        It 'fails on a skill name that differs only in letter case and suggests the right one' {
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = 'My-Skill'; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match "Did you mean 'my-skill'"
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }

        It 'fails and writes nothing when a read fails' {
            Set-GhRoute "GET $script:Repo/commits/main" (New-GhError -Status 502 -Text 'Bad Gateway')
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'HTTP 502'
            $r.Error | Should -Match 'Nothing was changed'
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }

        It 'fails when the file list is truncated' {
            Set-SkillSource
            Set-GhRoute "GET $script:Repo/git/trees/$($script:TreeSha)?recursive=1" (New-GhResult -Json @{ sha = $script:TreeSha; truncated = $true; tree = @() })
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'truncated'
        }

        It 'rejects the listed path <Path>' -ForEach @(
            @{ Path = '../escape.md' }, @{ Path = 'references/../../escape.md' }, @{ Path = '/abs.md' }
            @{ Path = 'C:/abs.md' }, @{ Path = 'a\b.md' }, @{ Path = 'trailing./x.md' }
        ) {
            Set-SkillSource -ExtraEntries @(@{ path = $Path; mode = '100644'; type = 'blob'; sha = ('1' * 40); size = 1 })
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'unsafe path'
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
            Join-Path $TestDrive 'escape.md' | Should -Not -Exist
        }

        It 'rejects two paths that differ only in letter case' {
            $files = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
            $files['SKILL.md'] = "a`n"; $files['Notes.md'] = "b`n"; $files['notes.md'] = "c`n"
            Set-SkillSource -Files $files
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'differ only in letter case'
        }

        It 'rejects a link (mode 120000) in the skill' {
            Set-SkillSource -ExtraEntries @(@{ path = 'link.md'; mode = '120000'; type = 'blob'; sha = ('1' * 40); size = 9 })
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'Links are not supported'
        }

        It 'fails when the skill has no SKILL.md' {
            Set-SkillSource -Files ([ordered]@{ 'README.md' = "x`n" })
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'no SKILL.md'
        }

        It 'keeps the installed skill when a download partly fails' {
            $root = Join-Path $repo '.github/skills' $script:Skill
            Write-Tree $root ([ordered]@{ 'SKILL.md' = "old`n"; 'references/guide.md' = "old guide`n" })
            $before = Get-TreeSnapshot $repo
            Set-SkillSource -Blobs @{ 'references/guide.md' = (New-GhError -Status 500 -Text 'Server Error') }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'references/guide.md: GET .* failed'
            $r.Error | Should -Match 'incomplete\. Nothing was changed'
            Get-TreeSnapshot $repo | Should -Be $before
            Get-Leftover $repo | Should -BeNullOrEmpty
        }

        It 'rejects a download whose content does not match its git hash' {
            $bytes = $script:Utf8.GetBytes("Guide v2`n")
            $bytes.Length | Should -Be $script:Utf8.GetByteCount($script:Files['references/guide.md'])
            Set-SkillSource -Blobs @{ 'references/guide.md' = (New-GhResult -Json @{
                        encoding = 'base64'; size = $bytes.Length; content = [Convert]::ToBase64String($bytes)
                    })
            }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'does not match its git hash'
            Get-ChildItem -LiteralPath $repo -Force | Should -BeNullOrEmpty
        }
    }

    Context 'existing installs' {
        It 'replaces the whole skill and removes files that were removed upstream' {
            $root = Join-Path $repo '.github/skills' $script:Skill
            Write-Tree $root ([ordered]@{ 'SKILL.md' = "old`n"; 'references/guide.md' = $script:Files['references/guide.md']; 'stale.md' = "gone`n" })
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $installed = Read-Tree $root
            $installed.Keys | Should -Be @($script:Files.Keys | Sort-Object)
            $installed['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
            $r.Output | Should -Match '0 added, 1 changed, 1 removed'
            $r.Output | Should -Match 'removed stale\.md'
            Get-Leftover $repo | Should -BeNullOrEmpty
        }

        It 'changes nothing when the installed skill already matches' {
            Set-SkillSource
            (Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }).ExitCode | Should -Be 0
            $before = Get-TreeSnapshot $repo
            $stamps = Get-ChildItem -LiteralPath $repo -Recurse -Force | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" }

            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'already up to date'
            Get-TreeSnapshot $repo | Should -Be $before
            Get-ChildItem -LiteralPath $repo -Recurse -Force | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" } | Should -Be $stamps
        }

        It 'fixes a file name that differs only in letter case' {
            $root = Join-Path $repo '.github/skills' $script:Skill
            Write-Tree $root ([ordered]@{ 'skill.md' = $script:Files['SKILL.md']; 'references/guide.md' = $script:Files['references/guide.md'] })
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match '1 added, 0 changed, 1 removed'
            @(Get-ChildItem -LiteralPath $root -File).Name | Should -BeExactly @('SKILL.md')
        }

        It 'puts every folder back when a later write fails' {
            $old = [ordered]@{ 'SKILL.md' = "old`n"; 'old-only.md' = "keep me`n" }
            foreach ($root in '.github/skills', '.claude/skills') { Write-Tree (Join-Path $repo $root $script:Skill) $old }
            $before = Get-TreeSnapshot $repo
            Set-SkillSource
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item { throw 'simulated write failure' } -ParameterFilter {
                $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.agents[\\/]skills[\\/]\.my-skill\.new-'
            }

            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'simulated write failure'
            $r.Error | Should -Match 'put back as it was'
            Get-TreeSnapshot $repo | Should -Be $before
            Get-Leftover $repo | Should -BeNullOrEmpty
            Join-Path $repo '.agents' | Should -Not -Exist
        }

        It 'fails when a folder it needs is a file' {
            New-Item -ItemType Directory -Path (Join-Path $repo '.claude') | Out-Null
            [IO.File]::WriteAllText((Join-Path $repo '.claude/skills'), 'not a folder')
            $before = Get-TreeSnapshot $repo
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'is a file, but a folder is needed'
            Get-TreeSnapshot $repo | Should -Be $before
            Join-Path $repo '.github' | Should -Not -Exist
        }

        It 'refuses to replace an install folder that is a link' {
            $elsewhere = Join-Path $TestDrive ('elsewhere-' + [guid]::NewGuid().ToString('N'))
            Write-Tree $elsewhere ([ordered]@{ 'SKILL.md' = "linked`n" })
            $parent = Join-Path $repo '.github/skills'
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
            $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            New-Item -ItemType $type -Path (Join-Path $parent $script:Skill) -Target $elsewhere | Out-Null
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'is a link'
            [IO.File]::ReadAllText((Join-Path $elsewhere 'SKILL.md')) | Should -BeExactly "linked`n"
        }
    }

    Context 'file modes' {
        BeforeEach {
            $script:WithHelper = [ordered]@{
                'SKILL.md'       = "# My skill`n`nRun scripts/run.sh.`n"
                'scripts/run.sh' = "#!/bin/sh`necho hi`n"
            }
            $script:HelperRoot = Join-Path $repo '.github/skills' $script:Skill
        }

        It 'installs a file with mode 100755, and the next run finds it up to date' {
            Set-SkillSource -Files $script:WithHelper -Executable 'scripts/run.sh'
            (Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }).ExitCode | Should -Be 0

            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'already up to date'
        }

        It 'sets the executable bit from the git mode' -Skip:$IsWindows {
            Set-SkillSource -Files $script:WithHelper -Executable 'scripts/run.sh'
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            Test-UserExecute (Join-Path $script:HelperRoot 'scripts/run.sh') | Should -BeTrue
            Test-UserExecute (Join-Path $script:HelperRoot 'SKILL.md') | Should -BeFalse
        }

        It 'keeps the executable bit when only SKILL.md changes' -Skip:$IsWindows {
            Set-SkillSource -Files $script:WithHelper -Executable 'scripts/run.sh'
            (Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }).ExitCode | Should -Be 0
            $updated = [ordered]@{ 'SKILL.md' = "# My skill v2`n"; 'scripts/run.sh' = $script:WithHelper['scripts/run.sh'] }
            Set-SkillSource -Files $updated -Executable 'scripts/run.sh'

            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match '0 added, 1 changed, 0 removed'
            Test-UserExecute (Join-Path $script:HelperRoot 'scripts/run.sh') | Should -BeTrue
        }

        It 'counts a changed executable bit as a change (<Label>)' -Skip:$IsWindows -ForEach @(
            @{ Label = 'lost here'; UpstreamExec = $true }
            @{ Label = 'dropped upstream'; UpstreamExec = $false }
        ) {
            Set-SkillSource -Files $script:WithHelper -Executable 'scripts/run.sh'
            (Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }).ExitCode | Should -Be 0
            $helper = Join-Path $script:HelperRoot 'scripts/run.sh'
            if ($UpstreamExec) {
                $noExec = [IO.UnixFileMode]'UserExecute, GroupExecute, OtherExecute'
                [IO.File]::SetUnixFileMode($helper, [IO.File]::GetUnixFileMode($helper) -band -bnot $noExec)
            }
            else {
                Set-SkillSource -Files $script:WithHelper
            }

            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match '0 added, 1 changed, 0 removed'
            Test-UserExecute $helper | Should -Be $UpstreamExec
        }
    }

    Context 'interrupted installs' {
        It 'names a folder it created but could not remove instead of reporting a full rollback' {
            Set-SkillSource
            $global:ForeignFile = Join-Path $repo '.github' 'skills' 'other-skill' 'SKILL.md'
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $global:ForeignFile))
                [IO.File]::WriteAllText($global:ForeignFile, "another skill`n")
                throw 'simulated write failure'
            } -ParameterFilter { $NewName -eq 'my-skill' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'simulated write failure'
            $r.Error | Should -Match ([regex]::Escape((Join-Path $repo '.github' 'skills')) + ', which this run created: it is not empty')
            $r.Error | Should -Match 'could not be restored'
            $r.Error | Should -Not -Match 'put back as it was'
            [IO.File]::ReadAllText($global:ForeignFile) | Should -BeExactly "another skill`n"
            Join-Path $repo '.github' 'skills' $script:Skill | Should -Not -Exist
            Get-Leftover $repo | Should -BeNullOrEmpty
        }

        It 'leaves a folder alone that appears at the install path after the plan was made' {
            New-Item -ItemType Directory -Path (Join-Path $repo '.github' 'skills') -Force | Out-Null
            Set-SkillSource
            $global:AppearingSkill = Join-Path $repo '.github' 'skills' $script:Skill
            Mock Rename-Item {
                [void][IO.Directory]::CreateDirectory($global:AppearingSkill)
                [IO.File]::WriteAllText((Join-Path $global:AppearingSkill 'SKILL.md'), "someone else's skill`n")
                Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName
            }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape($global:AppearingSkill) + ' appeared after the plan was made')
            $r.Error | Should -Match 'put back as it was'
            (Read-Tree $global:AppearingSkill).Keys | Should -Be @('SKILL.md')
            [IO.File]::ReadAllText((Join-Path $global:AppearingSkill 'SKILL.md')) | Should -BeExactly "someone else's skill`n"
            Get-Leftover $repo | Should -BeNullOrEmpty
        }

        It 'names the copy from before this run when a folder appears between the two renames' {
            Write-Tree (Join-Path $repo '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Set-SkillSource
            $global:AppearingSkill = Join-Path $repo '.github' 'skills' $script:Skill
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                [void][IO.Directory]::CreateDirectory($global:AppearingSkill)
                [IO.File]::WriteAllText((Join-Path $global:AppearingSkill 'SKILL.md'), "someone else's skill`n")
                Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape($global:AppearingSkill) + ' appeared after the plan was made')
            $r.Error | Should -Match ('The copy from before this run is at ' +
                [regex]::Escape((Join-Path $repo '.github' 'skills')) + '[\\/]\.my-skill\.old-[0-9a-f]{12}')
            [IO.File]::ReadAllText((Join-Path $global:AppearingSkill 'SKILL.md')) | Should -BeExactly "someone else's skill`n"
            $old = @(Get-Leftover $repo)
            $old.Count | Should -Be 1
            [IO.File]::ReadAllText((Join-Path $old[0].FullName 'SKILL.md')) | Should -BeExactly "old`n"
        }

        It 'puts the previous copy back even when its staged copy cannot be removed' {
            Write-Tree (Join-Path $repo '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Set-SkillSource
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item { throw 'simulated write failure' } -ParameterFilter {
                $NewName -eq 'my-skill' -and $LiteralPath -match '\.my-skill\.new-'
            }
            Mock Remove-Item { Microsoft.PowerShell.Management\Remove-Item @PesterBoundParameters }
            Mock Remove-Item { throw 'simulated remove failure' } -ParameterFilter { $LiteralPath -match '\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not remove this run''s staged copy ' +
                [regex]::Escape((Join-Path $repo '.github' 'skills')) + '[\\/]\.my-skill\.new-[0-9a-f]{12}: simulated remove failure')
            $r.Error | Should -Match 'could not be restored'
            [IO.File]::ReadAllText((Join-Path $repo '.github/skills' $script:Skill 'SKILL.md')) | Should -BeExactly "old`n"
            $left = @(Get-Leftover $repo)
            $left.Count | Should -Be 1
            $left[0].Name | Should -Match '^\.my-skill\.new-[0-9a-f]{12}$'
        }

        It 'leaves alone an installed skill that another process replaced after the plan was made' {
            foreach ($root in '.github/skills', '.claude/skills') { Write-Tree (Join-Path $repo $root $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" }) }
            Set-SkillSource
            $global:Replaced = Join-Path $repo '.claude' 'skills' $script:Skill
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName
                [IO.Directory]::Delete($global:Replaced, $true)
                [void][IO.Directory]::CreateDirectory($global:Replaced)
                [IO.File]::WriteAllText((Join-Path $global:Replaced 'SKILL.md'), "someone else's skill`n")
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.github[\\/]skills[\\/]\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape($global:Replaced) + ' changed after the plan was made\. It was left as it is')
            $r.Error | Should -Match 'put back as it was'
            (Read-Tree $global:Replaced).Keys | Should -Be @('SKILL.md')
            [IO.File]::ReadAllText((Join-Path $global:Replaced 'SKILL.md')) | Should -BeExactly "someone else's skill`n"
            [IO.File]::ReadAllText((Join-Path $repo '.github/skills' $script:Skill 'SKILL.md')) | Should -BeExactly "old`n"
            Get-Leftover $repo | Should -BeNullOrEmpty
            Join-Path $repo '.agents' | Should -Not -Exist
        }

        It 'leaves alone a skill that another process installed after this run swapped its copy in' {
            Write-Tree (Join-Path $repo '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Set-SkillSource
            $global:Replaced = Join-Path $repo '.github' 'skills' $script:Skill
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                [IO.Directory]::Delete($global:Replaced, $true)
                [void][IO.Directory]::CreateDirectory($global:Replaced)
                [IO.File]::WriteAllText((Join-Path $global:Replaced 'SKILL.md'), "someone else's skill`n")
                throw 'simulated write failure'
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.claude[\\/]skills[\\/]\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not restore ' + [regex]::Escape($global:Replaced) + ': ' +
                [regex]::Escape($global:Replaced) + ' was replaced after this run installed it\. It was left as it is')
            $r.Error | Should -Match ('The copy from before this run is at ' +
                [regex]::Escape((Join-Path $repo '.github' 'skills')) + '[\\/]\.my-skill\.old-[0-9a-f]{12}')
            $r.Error | Should -Match 'could not be restored'
            [IO.File]::ReadAllText((Join-Path $global:Replaced 'SKILL.md')) | Should -BeExactly "someone else's skill`n"
            $old = @(Get-Leftover $repo)
            $old.Count | Should -Be 1
            $old[0].Name | Should -Match '^\.my-skill\.old-[0-9a-f]{12}$'
            [IO.File]::ReadAllText((Join-Path $old[0].FullName 'SKILL.md')) | Should -BeExactly "old`n"
            Join-Path $repo '.claude' | Should -Not -Exist
            Join-Path $repo '.agents' | Should -Not -Exist
        }
    }

    Context 'repository folder that becomes a link' {
        BeforeEach {
            $global:Repo = $repo
            $global:Moved = Join-Path $TestDrive ('moved-' + [guid]::NewGuid().ToString('N'))
            $global:Outside = Join-Path $TestDrive ('outside-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $global:Outside | Out-Null
            function global:New-TestLink {
                param([string]$Path, [string]$Target)
                $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
                New-Item -ItemType $type -Path $Path -Target $Target | Out-Null
            }
            function global:Switch-RepoToLink {
                [IO.Directory]::Move($global:Repo, $global:Moved)
                New-TestLink -Path $global:Repo -Target $global:Outside
            }
        }

        It 'writes nothing when the repository folder becomes a link during the download' {
            Set-SkillSource
            Mock Write-Host { Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters }
            Mock Write-Host {
                Switch-RepoToLink
                Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters
            } -ParameterFilter { "$Object" -match '^Source: ' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape((Join-Path $repo '.github' 'skills')) + ' leads to ' +
                [regex]::Escape((Join-Path $global:Outside '.github' 'skills')))
            $r.Error | Should -Match 'Nothing was changed'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $global:Moved -Force | Should -BeNullOrEmpty
        }

        It 'does not roll back through a repository folder that became a link, and says so' {
            Write-Tree (Join-Path $global:Outside '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "not ours`n" })
            Set-SkillSource
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                Switch-RepoToLink
                throw 'simulated write failure'
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.claude[\\/]skills[\\/]\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not restore ' + [regex]::Escape((Join-Path $repo '.github' 'skills' $script:Skill)) +
                ': ' + [regex]::Escape((Join-Path $repo '.github' 'skills')) + ' leads to ' +
                [regex]::Escape((Join-Path $global:Outside '.github' 'skills')))
            $r.Error | Should -Match 'could not be restored'
            $r.Error | Should -Not -Match 'put back as it was'
            [IO.File]::ReadAllText((Join-Path $global:Outside '.github/skills' $script:Skill 'SKILL.md')) | Should -BeExactly "not ours`n"
            (Read-Tree (Join-Path $global:Moved '.github/skills' $script:Skill))['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
        }

        It 'refuses a repository install when a folder below the repository is a link' {
            New-FolderLink -Path (Join-Path $repo '.github') -Target $global:Outside
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape((Join-Path $repo '.github' 'skills')) + ' leads to ' +
                [regex]::Escape((Join-Path $global:Outside 'skills')))
            $r.Error | Should -Match 'Nothing was changed'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
        }

        It 'writes nothing outside when .github/skills becomes a link after the plan was made' {
            Write-Tree (Join-Path $repo '.github/skills/other-skill') ([ordered]@{ 'SKILL.md' = "other`n" })
            Set-SkillSource
            $global:Final = Join-Path $repo '.github' 'skills' $script:Skill
            $global:Fired = $false
            Mock Test-Path { Microsoft.PowerShell.Management\Test-Path @PesterBoundParameters }
            Mock Test-Path {
                $global:Fired = $true
                [IO.Directory]::Move((Join-Path $global:Repo '.github' 'skills'), $global:Moved)
                New-TestLink -Path (Join-Path $global:Repo '.github' 'skills') -Target $global:Outside
                Microsoft.PowerShell.Management\Test-Path @PesterBoundParameters
            } -ParameterFilter { -not $global:Fired -and $LiteralPath -eq $global:Final }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $global:Fired | Should -BeTrue
            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Install failed: ' + [regex]::Escape((Join-Path $repo '.github' 'skills')) + ' leads to ' +
                [regex]::Escape($global:Outside))
            $r.Error | Should -Match 'put back as it was'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
            (Read-Tree $global:Moved).Keys | Should -Be @('other-skill/SKILL.md')
            Join-Path $repo '.claude' | Should -Not -Exist
            Join-Path $repo '.agents' | Should -Not -Exist
        }

        It 'does not roll back through .github/skills after it became a link, and says so' {
            Write-Tree (Join-Path $repo '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Write-Tree (Join-Path $global:Outside $script:Skill) ([ordered]@{ 'SKILL.md' = "not ours`n" })
            Set-SkillSource
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                [IO.Directory]::Move((Join-Path $global:Repo '.github' 'skills'), $global:Moved)
                New-TestLink -Path (Join-Path $global:Repo '.github' 'skills') -Target $global:Outside
                throw 'simulated write failure'
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.claude[\\/]skills[\\/]\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not restore ' + [regex]::Escape((Join-Path $repo '.github' 'skills' $script:Skill)) +
                ': ' + [regex]::Escape((Join-Path $repo '.github' 'skills')) + ' leads to ' + [regex]::Escape($global:Outside))
            $r.Error | Should -Match ('The copy from before this run is still in the folder that was at ' +
                [regex]::Escape((Join-Path $repo '.github' 'skills')) + ' when the install started')
            $r.Error | Should -Not -Match 'The copy from before this run is at '
            $r.Error | Should -Match 'could not be restored'
            [IO.File]::ReadAllText((Join-Path $global:Outside $script:Skill 'SKILL.md')) | Should -BeExactly "not ours`n"
            (Read-Tree (Join-Path $global:Moved $script:Skill))['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
            $old = @(Get-Leftover $global:Moved)
            $old.Count | Should -Be 1
            [IO.File]::ReadAllText((Join-Path $old[0].FullName 'SKILL.md')) | Should -BeExactly "old`n"
            Join-Path $repo '.claude' | Should -Not -Exist
            Join-Path $repo '.agents' | Should -Not -Exist
        }

        It 'does not swap through .claude/skills after it became a link' {
            Write-Tree (Join-Path $repo '.claude/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Write-Tree (Join-Path $global:Outside $script:Skill) ([ordered]@{ 'SKILL.md' = "not ours`n" })
            Set-SkillSource
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName
                [IO.Directory]::Move((Join-Path $global:Repo '.claude' 'skills'), $global:Moved)
                New-TestLink -Path (Join-Path $global:Repo '.claude' 'skills') -Target $global:Outside
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '[\\/]\.github[\\/]skills[\\/]\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Install failed: ' + [regex]::Escape((Join-Path $repo '.claude' 'skills')) + ' leads to ' +
                [regex]::Escape($global:Outside))
            @(Get-ChildItem -LiteralPath $global:Outside -Force).Name | Should -Be @($script:Skill)
            (Read-Tree $global:Outside).Keys | Should -Be @("$script:Skill/SKILL.md")
            [IO.File]::ReadAllText((Join-Path $global:Outside $script:Skill 'SKILL.md')) | Should -BeExactly "not ours`n"
            (Read-Tree (Join-Path $global:Moved $script:Skill))['SKILL.md'] | Should -BeExactly "old`n"
            Join-Path $repo '.github' | Should -Not -Exist
        }

        It 'does not remove the previous copy through a repository folder that became a link' {
            Write-Tree (Join-Path $repo '.github/skills' $script:Skill) ([ordered]@{ 'SKILL.md' = "old`n" })
            Set-SkillSource
            $global:OldName = $null
            Mock Rename-Item { Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName }
            Mock Rename-Item {
                Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName
                $skills = Join-Path $global:Repo '.github' 'skills'
                $global:OldName = (Get-ChildItem -LiteralPath $skills -Directory -Force -Filter '.my-skill.old-*').Name
                Switch-RepoToLink
                $keep = Join-Path $global:Outside '.github' 'skills' $global:OldName
                [void][IO.Directory]::CreateDirectory($keep)
                [IO.File]::WriteAllText((Join-Path $keep 'keep.md'), "not ours`n")
            } -ParameterFilter { $NewName -eq 'my-skill' -and $LiteralPath -match '\.my-skill\.new-' }
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $repo; Agent = 'copilot' }

            $global:OldName | Should -Match '^\.my-skill\.old-[0-9a-f]{12}$'
            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Did not remove the previous copy ' +
                [regex]::Escape((Join-Path $repo '.github' 'skills' $global:OldName)) + ': .* leads to ')
            $r.Error | Should -Match ('not through ' + [regex]::Escape((Join-Path $repo '.github' 'skills')))
            $r.Error | Should -Not -Match 'Delete it by hand'
            [IO.File]::ReadAllText((Join-Path $global:Outside '.github' 'skills' $global:OldName 'keep.md')) | Should -BeExactly "not ours`n"
            (Read-Tree (Join-Path $global:Moved '.github/skills' $script:Skill))['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
            (Read-Tree (Join-Path $global:Moved '.github/skills' $global:OldName))['SKILL.md'] | Should -BeExactly "old`n"
        }

        It 'installs into the real folder when started from a linked repository folder' {
            $link = Join-Path $TestDrive ('link-' + [guid]::NewGuid().ToString('N'))
            $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            New-Item -ItemType $type -Path $link -Target $repo | Out-Null
            Set-SkillSource
            $r = Invoke-Deployer @{ SkillName = $script:Skill; TargetRepoPath = $link; Agent = 'copilot' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match ('Created:\s+' + [regex]::Escape((Join-Path $repo '.github' 'skills' $script:Skill)))
            (Read-Tree (Join-Path $repo '.github/skills' $script:Skill))['SKILL.md'] | Should -BeExactly $script:Files['SKILL.md']
        }
    }

    # Windows marks folders synced by OneDrive and other cloud providers as
    # reparse points that are not links. Tests cannot create such a folder,
    # so they pass Test-IsLink objects that look like one.
    Context 'link detection' {
        BeforeAll {
            $ast = [Management.Automation.Language.Parser]::ParseFile($script:Deployer, [ref]$null, [ref]$null)
            $definition = $ast.Find({
                    param($node)
                    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-IsLink'
                }, $true)
            . ([scriptblock]::Create($definition.Extent.Text))

            # A folder Windows marks as a reparse point that is not a link.
            function New-FakeItem {
                param([scriptblock]$Resolve)
                $item = [pscustomobject]@{ Attributes = [IO.FileAttributes]'Directory, ReparsePoint' }
                $item | Add-Member -MemberType ScriptMethod -Name ResolveLinkTarget -Value $Resolve
                $item
            }
        }

        It 'accepts a reparse point that is not a link, such as a OneDrive folder' {
            Test-IsLink (New-FakeItem { param($final) $null }) | Should -BeFalse
        }

        It 'refuses an item with a link target' {
            Test-IsLink (New-FakeItem { param($final) [IO.DirectoryInfo]::new($TestDrive) }) | Should -BeTrue
        }

        It 'refuses an item whose link target cannot be read' {
            Test-IsLink (New-FakeItem { param($final) throw 'simulated read failure' }) | Should -BeTrue
        }

        It 'tells real folders and files from real links' {
            $folder = Join-Path $TestDrive ('real-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $folder | Out-Null
            $file = Join-Path $folder 'file.txt'
            [IO.File]::WriteAllText($file, "text`n")
            $link = Join-Path $TestDrive ('link-' + [guid]::NewGuid().ToString('N'))
            $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            New-Item -ItemType $type -Path $link -Target $folder | Out-Null

            Test-IsLink (Get-Item -LiteralPath $folder -Force) | Should -BeFalse
            Test-IsLink (Get-Item -LiteralPath $file -Force) | Should -BeFalse
            Test-IsLink (Get-Item -LiteralPath $link -Force) | Should -BeTrue
        }
    }
}

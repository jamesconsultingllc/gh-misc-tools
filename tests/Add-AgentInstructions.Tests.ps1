BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Installer = Join-Path $PSScriptRoot '..' 'agents' 'templates' 'Add-AgentInstructions.ps1'
    $script:Owner = 'jamesconsultingllc'
    $script:Commit = 'a' * 40
    $script:DefaultFiles = [ordered]@{
        'AGENTS.md'                       = "# Shared rules`n`nUse tests.`n"
        'src/AGENTS.md'                   = "# Stack rules`n`nUse the stack.`n"
        'CLAUDE.md'                       = "Read and follow AGENTS.md at the repository root.`n"
        '.github/copilot-instructions.md' = "Read and follow AGENTS.md at the repository root.`n"
    }

    function Set-TemplateRoute {
        param([string]$Template = 'client', [string]$Ref = 'develop', $Files = $script:DefaultFiles)
        $repo = "repos/$script:Owner/template-$Template"
        Set-GhRoute "GET $repo" (New-GhResult -Json @{ default_branch = 'develop' })
        Set-GhRoute "GET $repo/commits/$Ref" (New-GhResult -Json @{ sha = $script:Commit })
        foreach ($path in $Files.Keys) {
            Set-GhRoute "GET $repo/contents/$($path)?ref=$script:Commit" (New-GhResult -Json (New-GhContent -Path $path -Text $Files[$path]))
        }
    }

    function New-Target {
        $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $path | Out-Null
        return $path
    }

    function Write-TargetFile {
        param([string]$Root, [string]$RelativePath, [string]$Text)
        $full = Join-Path $Root $RelativePath
        New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
        [IO.File]::WriteAllText($full, $Text)
    }

    function Invoke-Installer {
        param([hashtable]$Parameters)
        Invoke-ScriptUnderTest -Path $script:Installer -Parameters $Parameters
    }

    # A folder link that needs no admin rights: a junction on Windows, a
    # symbolic link elsewhere.
    function New-FolderLink {
        param([string]$Path, [string]$Target)
        $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $type -Path $Path -Target $Target | Out-Null
    }

    function New-OutsideFolder {
        $path = Join-Path $TestDrive ('outside-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $path | Out-Null
        return $path
    }
}

Describe 'Add-AgentInstructions.ps1' {
    BeforeEach {
        Initialize-GhMock
        Mock gh { Invoke-GhMock -Arguments $args }
        $target = New-Target
    }

    Context 'installer choices' {
        It 'installs all four files from template-<Template> at one commit' -ForEach @(
            @{ Template = 'client' }, @{ Template = 'server' }, @{ Template = 'library' }
        ) {
            Set-TemplateRoute -Template $Template
            $r = Invoke-Installer @{ TargetRepo = $target; Template = $Template }

            $r.ExitCode | Should -Be 0
            foreach ($path in $script:DefaultFiles.Keys) {
                [IO.File]::ReadAllText((Join-Path $target $path)) | Should -BeExactly $script:DefaultFiles[$path]
                $r.Output | Should -Match ([regex]::Escape("Created:   $path"))
            }
            $contentCalls = @($global:GhMockCalls | Where-Object Path -like '*/contents/*')
            $contentCalls.Count | Should -Be 4
            $contentCalls | ForEach-Object { $_.Path | Should -BeLike "repos/$script:Owner/template-$Template/*?ref=$script:Commit" }
            $global:GhMockCalls | ForEach-Object { $_.Method | Should -Be 'GET' }
        }

        It 'uses -Ref without looking up the default branch' {
            Set-TemplateRoute -Ref 'v1.2.3'
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; Ref = 'v1.2.3' }

            $r.ExitCode | Should -Be 0
            $global:GhMockCalls.Key | Should -Not -Contain "GET repos/$script:Owner/template-client"
            $r.Output | Should -Match "at $script:Commit \(v1\.2\.3\)"
        }
    }

    Context 'source problems' {
        It 'writes nothing when a source file is missing' {
            Set-TemplateRoute
            Set-GhRoute "GET repos/$script:Owner/template-client/contents/CLAUDE.md?ref=$script:Commit" (New-GhError 404 'Not Found')
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'CLAUDE\.md'
            $r.Error | Should -Match 'Nothing was written'
            Get-ChildItem -LiteralPath $target -Force | Should -BeNullOrEmpty
        }

        It 'writes nothing when a read fails' {
            Set-TemplateRoute
            Set-GhRoute "GET repos/$script:Owner/template-client/commits/develop" (New-GhError 403 'Forbidden')
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'HTTP 403'
            Get-ChildItem -LiteralPath $target -Force | Should -BeNullOrEmpty
        }

        It 'writes nothing when a source file <Case>' -ForEach @(
            @{ Case = 'is empty'; Text = "  `n" }
            @{ Case = 'holds only a byte order mark'; Text = "$([char]0xFEFF)" }
            @{ Case = 'holds only a byte order mark and blank lines'; Text = "$([char]0xFEFF)  `r`n" }
        ) {
            $files = [ordered]@{} + $script:DefaultFiles
            $files['src/AGENTS.md'] = $Text
            Set-TemplateRoute -Files $files
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'src/AGENTS\.md .*empty'
            Get-ChildItem -LiteralPath $target -Force | Should -BeNullOrEmpty
        }

        It 'fails before calling GitHub when the target folder does not exist' {
            $r = Invoke-Installer @{ TargetRepo = (Join-Path $TestDrive 'missing'); Template = 'client' }

            $r.ExitCode | Should -Be 1
            $global:GhMockCalls.Count | Should -Be 0
        }
    }

    Context 'existing files' {
        BeforeEach { Set-TemplateRoute }

        It 'stops and writes nothing when an existing file differs and -Replace is not given' {
            Write-TargetFile $target 'CLAUDE.md' "Local pointer`n"
            $before = Get-TreeSnapshot $target
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 2
            $r.Output | Should -Match 'differs\s+CLAUDE\.md'
            $r.Output | Should -Match '-Local pointer'
            $r.Error | Should -Match 'rerun with -Replace'
            Get-TreeSnapshot $target | Should -Be $before
        }

        It 'replaces the file and keeps a backup with -<Switch>' -ForEach @(@{ Switch = 'Replace' }, @{ Switch = 'Force' }) {
            Write-TargetFile $target 'CLAUDE.md' "Local pointer`n"
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; $Switch = $true }

            $r.ExitCode | Should -Be 0
            [IO.File]::ReadAllText((Join-Path $target 'CLAUDE.md')) | Should -BeExactly $script:DefaultFiles['CLAUDE.md']
            $backup = @(Get-ChildItem -LiteralPath $target -Filter 'CLAUDE.md.bak-*')
            $backup.Count | Should -Be 1
            [IO.File]::ReadAllText($backup[0].FullName) | Should -BeExactly "Local pointer`n"
            $r.Output | Should -Match 'Replaced:\s+CLAUDE\.md \(backup: CLAUDE\.md\.bak-'
        }

        It 'treats a change in letter case only as a difference' {
            Write-TargetFile $target 'CLAUDE.md' $script:DefaultFiles['CLAUDE.md'].ToUpperInvariant()
            $before = Get-TreeSnapshot $target
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 2
            $r.Output | Should -Match 'differs\s+CLAUDE\.md'
            Get-TreeSnapshot $target | Should -Be $before
        }

        It 'reports no change when every file already matches, even with CRLF line endings' {
            foreach ($path in $script:DefaultFiles.Keys) {
                Write-TargetFile $target $path ($script:DefaultFiles[$path] -replace "`n", "`r`n")
            }
            $before = Get-TreeSnapshot $target
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; Replace = $true }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'Nothing to change'
            Get-TreeSnapshot $target | Should -Be $before
        }

        It 'refuses to write where a folder stands in place of a file' {
            New-Item -ItemType Directory -Path (Join-Path $target 'CLAUDE.md') | Out-Null
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; Replace = $true }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'is a folder'
            Test-Path -LiteralPath (Join-Path $target 'AGENTS.md') | Should -BeFalse
        }

        It 'previews with -WhatIf and writes nothing' {
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; WhatIf = $true }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'create\s+AGENTS\.md'
            Get-ChildItem -LiteralPath $target -Force | Should -BeNullOrEmpty
        }
    }

    Context 'write failures' {
        It 'rolls back every change when a write fails' {
            Set-TemplateRoute
            Write-TargetFile $target 'src/AGENTS.md' "Old stack rules`n"
            Mock Set-Content { Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters }
            Mock Set-Content { throw 'simulated write failure' } -ParameterFilter { $LiteralPath -like '*CLAUDE.md.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client'; Replace = $true }

            $r.ExitCode | Should -Be 1
            # Two writes before the failure, then the restore of src/AGENTS.md.
            Should -Invoke Set-Content -Exactly -Times 3 -ParameterFilter { $LiteralPath -like '*AGENTS.md.tmp-*' }
            $r.Error | Should -Match 'simulated write failure'
            $r.Error | Should -Match 'All changes were rolled back'
            [IO.File]::ReadAllText((Join-Path $target 'src/AGENTS.md')) | Should -BeExactly "Old stack rules`n"
            Test-Path -LiteralPath (Join-Path $target 'AGENTS.md') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $target 'CLAUDE.md') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $target '.github') | Should -BeFalse
            Get-ChildItem -LiteralPath $target -Recurse -Force -Filter '*.tmp-*' | Should -BeNullOrEmpty
        }

        It 'removes a partly written temporary file and the folder it created when a write fails' {
            Set-TemplateRoute
            Mock Set-Content { Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters }
            Mock Set-Content {
                [IO.File]::WriteAllBytes($LiteralPath[0], [byte[]](35, 32))
                throw 'simulated full disk'
            } -ParameterFilter { $LiteralPath -like '*copilot-instructions.md.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'simulated full disk'
            $r.Error | Should -Match 'All changes were rolled back'
            Get-ChildItem -LiteralPath $target -Recurse -Force | Should -BeNullOrEmpty
        }

        It 'says what it could not undo instead of reporting a full rollback' {
            Set-TemplateRoute
            Mock Set-Content { Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters }
            Mock Set-Content {
                [IO.File]::WriteAllBytes($LiteralPath[0], [byte[]](35, 32))
                throw 'simulated full disk'
            } -ParameterFilter { $LiteralPath -like '*copilot-instructions.md.tmp-*' }
            Mock Remove-Item { Microsoft.PowerShell.Management\Remove-Item @PesterBoundParameters }
            Mock Remove-Item { throw 'simulated locked file' } -ParameterFilter { $LiteralPath -like '*.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'copilot-instructions\.md\.tmp-[0-9a-f]{32}'
            $r.Error | Should -Match ([regex]::Escape((Join-Path $target '.github')) + '.*not empty')
            $r.Error | Should -Match 'could not be rolled back'
            $r.Error | Should -Not -Match 'All changes were rolled back'
            Test-Path -LiteralPath (Join-Path $target 'AGENTS.md') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $target 'CLAUDE.md') | Should -BeFalse
        }

        It 'leaves a file alone that appears after the plan was made' {
            Set-TemplateRoute
            $global:AppearingFile = Join-Path $target 'CLAUDE.md'
            Mock Write-Host { Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters }
            Mock Write-Host {
                [IO.File]::WriteAllText($global:AppearingFile, "Written by someone else`n")
                Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters
            } -ParameterFilter { "$Object" -match '^\s*create\s+CLAUDE\.md$' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match 'CLAUDE\.md appeared after the plan was made'
            $r.Error | Should -Match 'All changes were rolled back'
            [IO.File]::ReadAllText($global:AppearingFile) | Should -BeExactly "Written by someone else`n"
            @(Get-ChildItem -LiteralPath $target -Recurse -Force).Name | Should -Be @('CLAUDE.md')
        }
    }

    Context 'folders that become links' {
        BeforeEach {
            Set-TemplateRoute
            $global:Outside = New-OutsideFolder
            Mock Set-Content { Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters }
        }

        It 'checks every destination again after confirmation and writes nothing through a new link' {
            $global:LinkPath = Join-Path $target 'src'
            New-Item -ItemType Directory -Path $global:LinkPath | Out-Null
            Mock Write-Host { Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters }
            Mock Write-Host {
                [IO.Directory]::Delete($global:LinkPath)
                New-FolderLink -Path $global:LinkPath -Target $global:Outside
                Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters
            } -ParameterFilter { "$Object" -match '^\s*create\s+\.github/copilot-instructions\.md$' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape($global:LinkPath) + ' is a link')
            $r.Error | Should -Match 'Nothing was written'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
            @(Get-ChildItem -LiteralPath $target -Force).Name | Should -Be @('src')
        }

        It 'stops before writing through a folder that becomes a link during the install' {
            $global:LinkPath = Join-Path $target '.github'
            New-Item -ItemType Directory -Path $global:LinkPath | Out-Null
            Mock Set-Content {
                [IO.Directory]::Delete($global:LinkPath)
                New-FolderLink -Path $global:LinkPath -Target $global:Outside
                Microsoft.PowerShell.Management\Set-Content @PesterBoundParameters
            } -ParameterFilter { $LiteralPath -like '*CLAUDE.md.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ([regex]::Escape($global:LinkPath) + ' is a link')
            $r.Error | Should -Match 'All changes were rolled back'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
            @(Get-ChildItem -LiteralPath $target -Force).Name | Should -Be @('.github')
        }

        It 'does not roll back through a folder that became a link, and says so' {
            $global:LinkPath = Join-Path $target 'src'
            $global:Moved = Join-Path $TestDrive ('moved-' + [guid]::NewGuid().ToString('N'))
            [IO.File]::WriteAllText((Join-Path $global:Outside 'AGENTS.md'), "Not ours`n")
            Mock Set-Content {
                [IO.Directory]::Move($global:LinkPath, $global:Moved)
                New-FolderLink -Path $global:LinkPath -Target $global:Outside
                throw 'simulated write failure'
            } -ParameterFilter { $LiteralPath -like '*CLAUDE.md.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not undo src/AGENTS\.md: ' + [regex]::Escape($global:LinkPath) + ' is a link')
            $r.Error | Should -Match 'could not be rolled back'
            $r.Error | Should -Not -Match 'All changes were rolled back'
            [IO.File]::ReadAllText((Join-Path $global:Outside 'AGENTS.md')) | Should -BeExactly "Not ours`n"
            Test-Path -LiteralPath (Join-Path $target 'AGENTS.md') | Should -BeFalse
            [IO.FileInfo]::new($global:LinkPath).LinkTarget | Should -Not -BeNullOrEmpty
        }

        It 'writes nothing when the repository folder <Change> while it waits' -ForEach @(
            @{ Change = 'becomes a link'; Link = $true }
            @{ Change = 'is gone'; Link = $false }
        ) {
            $global:Root = $target
            $global:Moved = Join-Path $TestDrive ('moved-' + [guid]::NewGuid().ToString('N'))
            $global:MakeLink = $Link
            Mock Write-Host { Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters }
            Mock Write-Host {
                [IO.Directory]::Move($global:Root, $global:Moved)
                if ($global:MakeLink) { New-FolderLink -Path $global:Root -Target $global:Outside }
                Microsoft.PowerShell.Utility\Write-Host @PesterBoundParameters
            } -ParameterFilter { "$Object" -match '^\s*create\s+\.github/copilot-instructions\.md$' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('The target repository folder ' + [regex]::Escape($target) + ' is gone or is now a link')
            $r.Error | Should -Match 'Nothing was written'
            Get-ChildItem -LiteralPath $global:Outside -Force | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $global:Moved -Force | Should -BeNullOrEmpty
            Test-Path -LiteralPath $target | Should -Be $Link
        }

        It 'does not roll back through a repository folder that became a link, and says so' {
            $global:Root = $target
            $global:Moved = Join-Path $TestDrive ('moved-' + [guid]::NewGuid().ToString('N'))
            [IO.File]::WriteAllText((Join-Path $global:Outside 'AGENTS.md'), "Not ours`n")
            Mock Set-Content {
                [IO.Directory]::Move($global:Root, $global:Moved)
                New-FolderLink -Path $global:Root -Target $global:Outside
                throw 'simulated write failure'
            } -ParameterFilter { $LiteralPath -like '*CLAUDE.md.tmp-*' }
            $r = Invoke-Installer @{ TargetRepo = $target; Template = 'client' }

            $r.ExitCode | Should -Be 1
            $r.Error | Should -Match ('Could not undo AGENTS\.md: The target repository folder ' + [regex]::Escape($target) + ' is gone or is now a link')
            $r.Error | Should -Match 'could not be rolled back'
            $r.Error | Should -Not -Match 'All changes were rolled back'
            [IO.File]::ReadAllText((Join-Path $global:Outside 'AGENTS.md')) | Should -BeExactly "Not ours`n"
            @(Get-ChildItem -LiteralPath $global:Outside -Force).Name | Should -Be @('AGENTS.md')
            Test-Path -LiteralPath (Join-Path $global:Moved 'AGENTS.md') | Should -BeTrue
        }

        It 'installs into the real folder when started from a linked repository folder' {
            $link = Join-Path $TestDrive ('link-' + [guid]::NewGuid().ToString('N'))
            New-FolderLink -Path $link -Target $target
            $r = Invoke-Installer @{ TargetRepo = $link; Template = 'client' }

            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match ('Target: ' + [regex]::Escape($target))
            foreach ($path in $script:DefaultFiles.Keys) {
                [IO.File]::ReadAllText((Join-Path $target $path)) | Should -BeExactly $script:DefaultFiles[$path]
            }
        }
    }
}

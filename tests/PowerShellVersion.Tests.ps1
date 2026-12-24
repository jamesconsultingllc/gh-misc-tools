BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Root = Join-Path $PSScriptRoot '..'

    # Copies a script into the test drive with $PSVersionTable.PSVersion
    # replaced by the given version, and runs it with gh mocked.
    function Invoke-AsVersion {
        param([string]$Script, [string]$Version, [hashtable]$Parameters)
        $source = Join-Path $script:Root $Script
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $folder | Out-Null
        $copy = Join-Path $folder (Split-Path -Leaf $source)
        $text = [IO.File]::ReadAllText($source) -replace '\$PSVersionTable\.PSVersion\b',
            "([System.Management.Automation.SemanticVersion]'$Version')"
        [IO.File]::WriteAllText($copy, $text)
        Invoke-ScriptUnderTest -Path $copy -Parameters $Parameters
    }
}

Describe 'PowerShell version check in <Script>' -ForEach @(
    @{
        Script     = 'agents/skills/Deploy-Skill.ps1'
        Parameters = @{ SkillName = '..' }
        Arguments  = @('-SkillName', 'x')
        Later      = 'Invalid skill name'
    }
    @{
        Script     = 'agents/templates/Add-AgentInstructions.ps1'
        Parameters = @{ TargetRepo = 'missing-folder'; Template = 'client' }
        Arguments  = @('-TargetRepo', 'missing-folder', '-Template', 'client')
        Later      = 'Target repository folder not found'
    }
    @{
        Script     = 'agents/templates/Sync-SharedAgents.ps1'
        Parameters = @{ Org = 'acme'; Repos = @('template-client') }
        Arguments  = @('-Org', 'acme')
        Later      = 'Shared source not found'
    }
) {
    BeforeEach {
        Initialize-GhMock
        Mock gh { Invoke-GhMock -Arguments $args }
        $name = Split-Path -Leaf $Script
    }

    It 'stops on PowerShell 7.1 before reading or writing anything' {
        $r = Invoke-AsVersion -Script $Script -Version '7.1.3' -Parameters $Parameters

        $r.ExitCode | Should -Be 1
        $r.Error | Should -Match ([regex]::Escape("error: $name needs PowerShell 7.2 or later; this is 7.1.3. Nothing was read or written."))
        $r.Error | Should -Not -Match $Later
        $global:GhMockCalls | Should -BeNullOrEmpty
    }

    It 'runs on PowerShell 7.2.0' {
        $r = Invoke-AsVersion -Script $Script -Version '7.2.0' -Parameters $Parameters

        $r.Error | Should -Not -Match 'needs PowerShell'
        $r.Error | Should -Match $Later
    }

    It 'stops with the same message under Windows PowerShell 5.1' -Skip:(-not $IsWindows -or -not (Get-Command powershell.exe -ErrorAction SilentlyContinue)) {
        Push-Location $TestDrive
        try {
            $err = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $script:Root $Script) @Arguments 2>&1 | Out-String
            $code = $LASTEXITCODE
        }
        finally { Pop-Location }

        $code | Should -Be 1
        $err | Should -Match ([regex]::Escape("error: $name needs PowerShell 7.2 or later; this is 5.1."))
    }
}

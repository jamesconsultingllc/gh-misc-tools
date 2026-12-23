#Requires -Version 7
# Checks command lines in the docs and skills that agents copy and run.

Describe 'gh pr create commands in the docs' {
    BeforeAll {
        $root = Join-Path $PSScriptRoot '..'
        $files = @(Get-Item -LiteralPath (Join-Path $root 'README.md')) +
            @(Get-ChildItem -LiteralPath (Join-Path $root 'agents') -Recurse -Filter '*.md' -File)
        $script:Commands = foreach ($f in $files) {
            $lines = @(Get-Content -LiteralPath $f.FullName)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -notmatch '^\s*gh pr create\b') { continue }
                $start = $i + 1
                $command = $lines[$i].Trim()
                # Join continuation lines (a trailing \ in bash, ` in PowerShell).
                while ($command -match '[\\`]$' -and $i + 1 -lt $lines.Count) {
                    $i++
                    $command = $command.Substring(0, $command.Length - 1) + ' ' + $lines[$i].Trim()
                }
                [pscustomobject]@{ Where = "$($f.Name):$start"; Line = $command }
            }
        }
    }

    It 'finds the commands' {
        $script:Commands.Count | Should -BeGreaterThan 0
    }

    # Without a terminal, which is how agents run commands, gh refuses to open
    # a pull request unless it gets a body or is told to fill one in.
    It 'gives every command a body, so it runs without a terminal' {
        $missing = $script:Commands |
            Where-Object { $_.Line -notmatch '\s(--body|--body-file|-b|-F|--fill|--fill-first|--fill-verbose)(\s|=|$)' } |
            ForEach-Object { "$($_.Where): $($_.Line)" }
        $missing | Should -BeNullOrEmpty
    }
}

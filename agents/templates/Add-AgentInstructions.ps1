<#
.SYNOPSIS
    Installs agent instruction files from a template repository into an
    existing repository.

.DESCRIPTION
    Downloads four files from one commit of <Owner>/template-<Template> on
    GitHub:

        AGENTS.md
        src/AGENTS.md
        CLAUDE.md
        .github/copilot-instructions.md

    The script downloads and checks all four files before it writes anything.
    If any download or check fails, nothing is written.

    Missing files are created. A missing file that appears before the script
    writes it is left alone, and the run fails. Files that already match are
    left alone. Files that exist and differ are not touched unless you pass
    -Replace. With -Replace, each replaced file is first copied to
    <name>.bak-<UTC timestamp>. Every file is written to a temporary file
    and then renamed into place. If a write fails, the script undoes the
    files it already wrote and says what, if anything, it could not undo.

    The script refuses to write through links. It checks every destination
    and its folders when it plans, again after confirmation, and again right
    before each change and each rollback step. You may start in a linked
    repository folder: the script resolves it to the real folder once, then
    stops if that folder is gone or has become a link.

    Use -WhatIf to see the plan without writing.

    Requires the GitHub CLI (gh) with read access to the template repository.
    Git is used to show differences when it is installed.

.PARAMETER TargetRepo
    Path to the root of the repository to update.

.PARAMETER Template
    Which template to install: client, server or library. The source
    repository is <Owner>/template-<Template>.

.PARAMETER Owner
    GitHub user or organization that owns the template repositories.

.PARAMETER Ref
    Branch, tag or commit to install from. Defaults to the template
    repository's default branch. The script resolves it to one commit and
    prints that commit. Pass a reviewed commit SHA to pin the source.

.PARAMETER Replace
    Replace existing files that differ from the template. Each one is backed
    up first. -Force is accepted as an alias.

.EXAMPLE
    ./Add-AgentInstructions.ps1 -TargetRepo ~/repos/my-app -Template client -WhatIf

.EXAMPLE
    ./Add-AgentInstructions.ps1 -TargetRepo ~/repos/my-api -Template server -Ref <commit-sha> -Replace

.NOTES
    Needs PowerShell 7.2 or later.

    Exit codes:
      0  Done, nothing to change, or -WhatIf.
      1  Failed. Nothing was changed, or every change was rolled back. If
         something could not be rolled back, the error output names it.
      2  Existing files differ. Nothing was written. Review the differences,
         then rerun with -Replace.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$TargetRepo,

    [Parameter(Mandatory)]
    [ValidateSet('client', 'server', 'library')]
    [string]$Template,

    [ValidatePattern('^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$')]
    [string]$Owner = 'jamesconsultingllc',

    [ValidatePattern('^(?!.*\.\.)[A-Za-z0-9][A-Za-z0-9._/-]*$')]
    [string]$Ref,

    [Alias('Force')]
    [switch]$Replace
)

# Before anything else, so older versions stop with a clear message.
# Link resolution needs .NET 6, which PowerShell 7.2 is the first to use.
if ($PSVersionTable.PSVersion -lt [version]'7.2') {
    [Console]::Error.WriteLine("error: Add-AgentInstructions.ps1 needs PowerShell 7.2 or later; this is $($PSVersionTable.PSVersion). Nothing was read or written.")
    exit 1
}

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# The script reads native exit codes itself, so a caller's setting must not
# turn an expected non-zero exit, such as git diff's 1, into a stop.
$PSNativeCommandUseErrorActionPreference = $false

$SourceFiles = @(
    'AGENTS.md'
    'src/AGENTS.md'
    'CLAUDE.md'
    '.github/copilot-instructions.md'
)

$Utf8NoBom = [Text.UTF8Encoding]::new($false)
$StrictUtf8 = [Text.UTF8Encoding]::new($false, $true)

function Write-Failure {
    param([string]$Message)
    [Console]::Error.WriteLine("error: $Message")
}

function Get-Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object -or $Object -is [array]) { return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if ($prop) { return $prop.Value }
    return $null
}

# Runs gh and returns its exit code, standard output and standard error.
# The exit code is checked by every caller.
function Invoke-Gh {
    param([Parameter(Mandatory)][string[]]$Arguments)
    # Collect stderr as error records instead of letting them stop the script.
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    $all = & gh @Arguments 2>&1
    $code = $LASTEXITCODE
    $out = foreach ($item in $all) { if ($item -isnot [Management.Automation.ErrorRecord]) { $item } }
    $err = (@(foreach ($item in $all) { if ($item -is [Management.Automation.ErrorRecord]) { $item.Exception.Message } }) -join ' ').Trim()
    [pscustomobject]@{
        ExitCode = $code
        Output   = (@($out) -join "`n")
        Error    = $err
        NotFound = ($code -ne 0 -and $err -match '\(HTTP 404\)')
    }
}

function Get-GhJson {
    param([Parameter(Mandatory)][string]$ApiPath)
    $r = Invoke-Gh -Arguments @('api', '-X', 'GET', $ApiPath)
    if ($r.ExitCode -ne 0) {
        $msg = if ($r.Error) { $r.Error } else { "gh exited with code $($r.ExitCode)" }
        throw "GET $ApiPath failed: $msg"
    }
    try {
        return ($r.Output | ConvertFrom-Json)
    }
    catch {
        throw "GET $ApiPath returned data that is not valid JSON."
    }
}

function ConvertTo-NormalizedText {
    param([string]$Text)
    return ($Text -replace "`r`n", "`n").TrimStart([char]0xFEFF)
}

function Get-TemplateFile {
    param([string]$Repo, [string]$Path, [string]$Commit)
    $data = Get-GhJson -ApiPath "repos/$Repo/contents/$($Path)?ref=$Commit"
    if ($data -is [array]) { throw "$Path is a folder in $Repo, not a file." }
    $type = Get-Prop $data 'type'
    $returnedPath = Get-Prop $data 'path'
    $encoding = Get-Prop $data 'encoding'
    $content = Get-Prop $data 'content'
    if ($type -ne 'file') { throw "$Path in $Repo is not a file (type '$type')." }
    if ($returnedPath -cne $Path) { throw "GitHub returned '$returnedPath' when '$Path' was requested." }
    if ($encoding -ne 'base64' -or [string]::IsNullOrEmpty($content)) {
        throw "$Path in $Repo has no base64 content (encoding '$encoding'). The file may be empty or too large."
    }
    try {
        $bytes = [Convert]::FromBase64String(($content -replace '\s', ''))
        $text = $StrictUtf8.GetString($bytes)
    }
    catch {
        throw "$Path in $Repo is not valid base64-encoded UTF-8 text."
    }
    $text = ConvertTo-NormalizedText $text
    if ([string]::IsNullOrWhiteSpace($text)) { throw "$Path in $Repo is empty." }
    [pscustomobject]@{ Path = $Path; Bytes = $bytes; Text = $text }
}

# True for a symbolic link or junction, and when the link target cannot be
# read. Other reparse points, such as folders synced by OneDrive, are
# ordinary folders and files, and a path that does not exist is not a link.
# A method call, not the LinkTarget property, because PowerShell hides
# errors thrown by property getters.
function Test-IsLink {
    param([string]$Path)
    $info = [IO.FileInfo]::new($Path)
    if ([int]$info.Attributes -eq -1) { return $false }
    try { return $null -ne $info.ResolveLinkTarget($false) }
    catch { return $true }
}

# Returns Path with every symbolic link or junction in it, its parent
# folders included, replaced by the link's target.
function Resolve-RealPath {
    param([string]$Path)
    $sep = [IO.Path]::DirectorySeparatorChar
    $current = [IO.Path]::GetFullPath($Path)
    for ($hops = 0; $hops -le 40; $hops++) {
        $prefix = [IO.Path]::GetPathRoot($current)
        $parts = $current.Substring($prefix.Length).Split($sep, [StringSplitOptions]::RemoveEmptyEntries)
        $next = $null
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $prefix = [IO.Path]::Combine($prefix, $parts[$i])
            $info = [IO.DirectoryInfo]::new($prefix)
            if ([int]$info.Attributes -eq -1) { break }
            $target = $info.ResolveLinkTarget($false)
            if ($null -ne $target) {
                $rest = @($target.FullName) + @($parts | Select-Object -Skip ($i + 1))
                $next = [IO.Path]::GetFullPath([IO.Path]::Combine([string[]]$rest))
                break
            }
        }
        if ($null -eq $next) { return $current }
        $current = $next
    }
    throw "$Path leads through too many links."
}

# Throws unless Root is still a real folder reached without links, every
# folder between Root and FullPath is a real folder (not a link or a file),
# and FullPath, if it exists, is a real file (or a real folder with
# -Folder). The script runs this when it plans, again after confirmation,
# and right before each change and each rollback step, because a folder,
# the repository folder included, can be swapped for a link while the
# script waits.
function Assert-SafePath {
    param([string]$Root, [string]$FullPath, [switch]$Folder)
    $sep = [IO.Path]::DirectorySeparatorChar
    $rootPrefix = if ($Root.EndsWith($sep)) { $Root } else { "$Root$sep" }
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not [IO.Directory]::Exists($Root) -or -not $Root.Equals((Resolve-RealPath $Root), $comparison)) {
        throw "The target repository folder $Root is gone or is now a link."
    }
    if (-not $FullPath.StartsWith($rootPrefix, $comparison)) {
        throw "$FullPath is outside the target repository."
    }
    $segments = $FullPath.Substring($rootPrefix.Length).Split($sep)
    $current = $Root
    for ($i = 0; $i -lt $segments.Count; $i++) {
        $current = [IO.Path]::Combine($current, $segments[$i])
        if (Test-IsLink $current) { throw "$current is a link. The script does not write through links." }
        if ($i -lt $segments.Count - 1 -or $Folder) {
            if ([IO.File]::Exists($current)) { throw "$current is a file, but a folder is needed there." }
        }
        elseif ([IO.Directory]::Exists($current)) {
            throw "$current is a folder, but a file is needed there."
        }
    }
}

# Resolves a repository-relative path under $Root and rejects anything that
# could send a write somewhere else: links, files where a folder is needed,
# or a folder where a file is needed.
function Resolve-Destination {
    param([string]$Root, [string]$RelativePath)
    $sep = [IO.Path]::DirectorySeparatorChar
    $rootPrefix = if ($Root.EndsWith($sep)) { $Root } else { "$Root$sep" }
    $full = [IO.Path]::GetFullPath([IO.Path]::Combine($Root, ($RelativePath -replace '/', $sep)))
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $full.StartsWith($rootPrefix, $comparison)) {
        throw "Destination $RelativePath resolves outside the target repository."
    }
    Assert-SafePath -Root $Root -FullPath $full
    return $full
}

function Show-Difference {
    param([string]$Label, [string]$Current, [string]$Proposed)
    $WhatIfPreference = $false
    Write-Host ''
    Write-Host "Differences in $Label (lines starting with - are current, + are from the template):"
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host '  Install git to see the line-by-line differences.'
        return
    }
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('agents-diff-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        [IO.File]::WriteAllText((Join-Path $dir 'current'), $Current, $Utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $dir 'template'), $Proposed, $Utf8NoBom)
        $lines = & git -C $dir -c core.autocrlf=false diff --no-index --no-color -- current template 2>&1
        if ($LASTEXITCODE -gt 1) { throw "git diff failed: $($lines -join ' ')" }
        foreach ($line in $lines) { Write-Host "  $line" }
    }
    finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Writes Bytes to Path through a temporary file in the same folder, then
# renames it into place. Path and its folders are checked for links first.
# With -NoOverwrite the rename fails if Path exists by then, so a file that
# appeared after the plan was made is never replaced. On failure the
# temporary file is removed; if that fails too, its path is added to
# $Leftovers so the rollback can report it.
function Write-FileSafely {
    param([string]$Root, [string]$Path, [byte[]]$Bytes, [switch]$NoOverwrite, $Leftovers)
    Assert-SafePath -Root $Root -FullPath $Path
    $tmp = "$Path.tmp-$([guid]::NewGuid().ToString('N'))"
    try {
        Set-Content -LiteralPath $tmp -Value $Bytes -AsByteStream
        [IO.File]::Move($tmp, $Path, -not $NoOverwrite)
    }
    catch {
        $failure = $_
        if (Test-Path -LiteralPath $tmp) {
            try { Remove-Item -LiteralPath $tmp -Force }
            catch { $Leftovers.Add($tmp) }
        }
        throw $failure
    }
}

# Undoes the writes in reverse order. Every step checks its path for links
# first and skips, with an error, anything that now leads through one.
function Undo-Writes {
    param([string]$Root, $Written, $CreatedDirs, $Leftovers)
    $ok = $true
    for ($i = $Written.Count - 1; $i -ge 0; $i--) {
        $item = $Written[$i]
        try {
            if ($item.Action -eq 'replace') {
                Assert-SafePath -Root $Root -FullPath $item.Backup
                Write-FileSafely -Root $Root -Path $item.FullPath -Bytes ([IO.File]::ReadAllBytes($item.Backup)) -Leftovers $Leftovers
            }
            else {
                Assert-SafePath -Root $Root -FullPath $item.FullPath
                Remove-Item -LiteralPath $item.FullPath -Force
            }
        }
        catch {
            $ok = $false
            Write-Failure "Could not undo $($item.Path): $($_.Exception.Message)"
        }
    }
    foreach ($tmp in @($Leftovers)) {
        try {
            Assert-SafePath -Root $Root -FullPath $tmp
            Remove-Item -LiteralPath $tmp -Force
        }
        catch {
            $ok = $false
            Write-Failure "Could not remove the temporary file ${tmp}: $($_.Exception.Message)"
        }
    }
    for ($i = $CreatedDirs.Count - 1; $i -ge 0; $i--) {
        $dir = $CreatedDirs[$i]
        try {
            Assert-SafePath -Root $Root -FullPath $dir -Folder
            if (-not (Test-Path -LiteralPath $dir)) { continue }
            if (Get-ChildItem -LiteralPath $dir -Force) {
                $ok = $false
                Write-Failure "Could not remove the folder $dir, which this run created: it is not empty."
                continue
            }
            Remove-Item -LiteralPath $dir -Force
        }
        catch {
            $ok = $false
            Write-Failure "Could not remove the folder $dir, which this run created: $($_.Exception.Message)"
        }
    }
    return $ok
}

try {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Failure 'The GitHub CLI (gh) is required. Install it from https://cli.github.com/'
        exit 1
    }
    if (-not (Test-Path -LiteralPath $TargetRepo -PathType Container)) {
        Write-Failure "Target repository folder not found: $TargetRepo"
        exit 1
    }
    # Resolve links once, so a user may start in a linked folder. Every later
    # check refuses if this real folder is gone or has become a link.
    $root = Resolve-RealPath (Resolve-Path -LiteralPath $TargetRepo).ProviderPath
    $sourceRepo = "$Owner/template-$($Template.ToLowerInvariant())"

    # 1. Resolve one commit so all four files come from the same revision.
    if (-not $Ref) {
        $repoInfo = Get-GhJson -ApiPath "repos/$sourceRepo"
        $Ref = Get-Prop $repoInfo 'default_branch'
        if (-not $Ref) { throw "Could not read the default branch of $sourceRepo." }
    }
    $commitInfo = Get-GhJson -ApiPath "repos/$sourceRepo/commits/$Ref"
    $commit = Get-Prop $commitInfo 'sha'
    if ($commit -notmatch '^[0-9a-f]{40}$') { throw "Could not resolve '$Ref' in $sourceRepo to a commit." }
    Write-Host "Source: $sourceRepo at $commit ($Ref)"
    Write-Host "Target: $root"

    # 2. Download and check every source file before touching the target.
    $sources = @()
    $failures = @()
    foreach ($path in $SourceFiles) {
        try { $sources += Get-TemplateFile -Repo $sourceRepo -Path $path -Commit $commit }
        catch { $failures += $_.Exception.Message }
    }
    if ($failures.Count -gt 0) {
        foreach ($f in $failures) { Write-Failure $f }
        Write-Failure "The template is incomplete. Nothing was written."
        exit 1
    }

    # 3. Check every destination and decide what to do with it.
    $plan = foreach ($src in $sources) {
        $full = Resolve-Destination -Root $root -RelativePath $src.Path
        $action = 'create'
        $current = $null
        if (Test-Path -LiteralPath $full) {
            try { $current = ConvertTo-NormalizedText ([IO.File]::ReadAllText($full)) }
            catch { throw "Cannot read $($src.Path): $($_.Exception.Message)" }
            $action = if ([string]::Equals($current, $src.Text, [StringComparison]::Ordinal)) { 'unchanged' } else { 'replace' }
        }
        [pscustomobject]@{
            Path = $src.Path; FullPath = $full; Action = $action
            Bytes = $src.Bytes; Text = $src.Text; Current = $current; Backup = $null
        }
    }

    Write-Host ''
    Write-Host 'Plan:'
    foreach ($item in $plan) {
        $label = switch ($item.Action) {
            'create' { 'create   ' }
            'unchanged' { 'unchanged' }
            'replace' { if ($Replace) { 'replace  ' } else { 'differs  ' } }
        }
        Write-Host "  $label $($item.Path)"
    }

    $toWrite = @($plan | Where-Object { $_.Action -ne 'unchanged' })
    $differing = @($plan | Where-Object { $_.Action -eq 'replace' })

    if ($toWrite.Count -eq 0) {
        Write-Host ''
        Write-Host 'Nothing to change. All files already match the template.'
        exit 0
    }

    if ($differing.Count -gt 0 -and (-not $Replace -or $WhatIfPreference)) {
        foreach ($item in $differing) { Show-Difference -Label $item.Path -Current $item.Current -Proposed $item.Text }
    }

    if ($WhatIfPreference) {
        Write-Host ''
        if ($differing.Count -gt 0 -and -not $Replace) {
            Write-Host 'The differing files block the install. Rerun with -Replace to replace them.'
        }
        [void]$PSCmdlet.ShouldProcess($root, "Write $($toWrite.Count) agent instruction file(s)")
        exit 0
    }

    if ($differing.Count -gt 0 -and -not $Replace) {
        Write-Host ''
        Write-Failure ("$($differing.Count) existing file(s) differ from the template. Nothing was written. " +
            'Review the differences, then rerun with -Replace. Each replaced file is backed up first.')
        exit 2
    }

    if (-not $PSCmdlet.ShouldProcess($root, "Write $($toWrite.Count) agent instruction file(s)")) {
        exit 0
    }

    # The destinations were checked before confirmation. Check them again,
    # because a folder may have been replaced by a link while it waited.
    try {
        foreach ($item in $toWrite) { Assert-SafePath -Root $root -FullPath $item.FullPath }
    }
    catch {
        Write-Failure "$($_.Exception.Message) Nothing was written."
        exit 1
    }

    # 4. Write. Undo everything already written if any step fails.
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
    $written = [Collections.Generic.List[object]]::new()
    $createdDirs = [Collections.Generic.List[string]]::new()
    $leftovers = [Collections.Generic.List[string]]::new()
    try {
        foreach ($item in $toWrite) {
            Assert-SafePath -Root $root -FullPath $item.FullPath
            $dir = Split-Path -Parent $item.FullPath
            $missing = [Collections.Generic.List[string]]::new()
            $probe = $dir
            while (-not (Test-Path -LiteralPath $probe)) { $missing.Insert(0, $probe); $probe = Split-Path -Parent $probe }
            foreach ($m in $missing) {
                Assert-SafePath -Root $root -FullPath $m -Folder
                [void][IO.Directory]::CreateDirectory($m)
                $createdDirs.Add($m)
            }

            if ($item.Action -eq 'replace') {
                $backup = "$($item.FullPath).bak-$stamp"
                try {
                    Write-FileSafely -Root $root -Path $backup -Bytes ([IO.File]::ReadAllBytes($item.FullPath)) -NoOverwrite -Leftovers $leftovers
                }
                catch {
                    if (Test-Path -LiteralPath $backup) { throw "Backup file already exists: $backup" }
                    throw
                }
                $item.Backup = $backup
            }
            try {
                Write-FileSafely -Root $root -Path $item.FullPath -Bytes $item.Bytes -NoOverwrite:($item.Action -eq 'create') -Leftovers $leftovers
            }
            catch {
                if ($item.Action -eq 'create' -and (Test-Path -LiteralPath $item.FullPath)) {
                    Assert-SafePath -Root $root -FullPath $item.FullPath
                    throw "$($item.Path) appeared after the plan was made. It was left as it is."
                }
                throw
            }
            $written.Add($item)
        }
    }
    catch {
        Write-Failure "Write failed: $($_.Exception.Message)"
        if (Undo-Writes -Root $root -Written $written -CreatedDirs $createdDirs -Leftovers $leftovers) {
            Write-Failure 'All changes were rolled back. Backups, if any, were kept.'
        }
        else {
            Write-Failure 'Some changes could not be rolled back. Check the items listed above and any .bak files.'
        }
        exit 1
    }

    Write-Host ''
    Write-Host "Installed from $sourceRepo at $commit."
    foreach ($item in $written) {
        if ($item.Action -eq 'create') { Write-Host "  Created:   $($item.Path)" }
        else { Write-Host "  Replaced:  $($item.Path) (backup: $(Split-Path -Leaf $item.Backup))" }
    }
    foreach ($item in @($plan | Where-Object { $_.Action -eq 'unchanged' })) {
        Write-Host "  Unchanged: $($item.Path)"
    }
    exit 0
}
catch {
    Write-Failure $_.Exception.Message
    Write-Failure 'Nothing was written.'
    exit 1
}

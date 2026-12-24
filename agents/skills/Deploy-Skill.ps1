<#
.SYNOPSIS
    Installs one agent skill from gh-misc-tools, per user or into a repository.

.DESCRIPTION
    Reads the folder agents/skills/<SkillName> from GitHub and installs it
    where local agents (Copilot, Claude and others) find it.

      1. Resolve -Ref to one commit. Every file comes from that commit.
      2. List the skill's files in one call and check every path.
      3. Download every file and check its size and git hash.
      4. Write the complete skill next to each install folder, then swap it
         in. An install folder that appears, or whose files change, after
         the plan was made is left alone, and so is one that replaces this
         run's copy before a rollback. If any step fails, every install
         folder is put back as it was, and anything that cannot be put back
         is named in the error.

    A repository install refuses to write through links. You may pass a
    linked repository folder: the script uses the real folder it points to.
    Per-user folders may be links. Two that are one folder through a link
    (such as ~/.claude/skills linked to ~/.agents/skills) get one install.

    Right before it writes a skill, swaps it in, rolls it back or removes
    the previous copy, the script checks that the install folder still
    leads where it did when the plan was made, from the root of the drive
    down, and stops if a folder on that path is gone, has become a link,
    or is a link that now points elsewhere. PowerShell cannot hold a folder
    open, so a folder swapped for a link or replaced between a check and
    the write right after it is not caught.

    The whole skill folder is replaced, so files removed upstream are removed
    here too. On macOS and Linux, files git records as executable get the
    executable bit, and a changed bit counts as a change. Skill files are
    owned upstream. For AGENTS.md content, which repositories customize,
    use the apply-agent-instructions skill instead.

    Leave out -TargetRepoPath for a per-user install:
        ~/.copilot/skills/<SkillName>/
        ~/.claude/skills/<SkillName>/
        ~/.agents/skills/<SkillName>/

    Pass -TargetRepoPath to install into that repository:
        <repo>/.github/skills/<SkillName>/   (copilot)
        <repo>/.claude/skills/<SkillName>/   (claude)
        <repo>/.agents/skills/<SkillName>/   (neutral)

    A blank -TargetRepoPath is an error. It never falls back to a per-user
    install.

.PARAMETER SkillName
    One skill folder name under agents/skills/ (for example
    'apply-agent-instructions'). Run 'gh misc-tools list' to see them.

.PARAMETER TargetRepoPath
    Path to a repository's working tree, absolute or relative to the current
    folder. Leave it out for a per-user install.

.PARAMETER Agent
    Which agent folders to install into: copilot, claude, neutral or all.
    Defaults to all.

.PARAMETER SourceOwner
    GitHub owner of the source repository. Defaults to 'jamesconsultingllc'.

.PARAMETER SourceRepo
    Source repository name. Defaults to 'gh-misc-tools'.

.PARAMETER Ref
    Branch, tag or commit to install from. Defaults to 'main'. It is resolved
    to one commit before any file is read.

.EXAMPLE
    ./Deploy-Skill.ps1 -SkillName iterate-pr-review
    # Per-user install: ~/.copilot/skills/iterate-pr-review and the others.

.EXAMPLE
    ./Deploy-Skill.ps1 -SkillName iterate-pr-review -Agent copilot
    # Per-user install for Copilot only.

.EXAMPLE
    ./Deploy-Skill.ps1 -TargetRepoPath ~/src/my-api -SkillName apply-agent-instructions
    # Installs under ~/src/my-api/.github/skills/ and the others.

.NOTES
    Needs PowerShell 7.2 or later.

    Exit codes:
      0  Installed, or already up to date.
      1  Failed. Nothing was changed, or every change was rolled back. If
         something could not be rolled back, the error output names it.
      2  Invalid arguments. Nothing was read or written. (A parameter given
         with no value is rejected by PowerShell before the script starts,
         and exits with 1.)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [AllowEmptyString()]
    [string]$SkillName,

    [AllowEmptyString()]
    [string]$TargetRepoPath,

    [string]$Agent = 'all',

    [string]$SourceOwner = 'jamesconsultingllc',

    [string]$SourceRepo = 'gh-misc-tools',

    [string]$Ref = 'main',

    # Collects unknown parameters and extra values, so they exit with code 2
    # like other invalid arguments.
    [Parameter(ValueFromRemainingArguments)]
    [string[]]$UnexpectedArguments
)

# Before anything else, so older versions stop with a clear message.
# Link resolution needs .NET 6, which PowerShell 7.2 is the first to use.
if ($PSVersionTable.PSVersion -lt [version]'7.2') {
    [Console]::Error.WriteLine("error: Deploy-Skill.ps1 needs PowerShell 7.2 or later; this is $($PSVersionTable.PSVersion). Nothing was read or written.")
    exit 1
}

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# Every native command's exit code is checked here, so a caller's setting
# must not turn an expected non-zero exit into a stop.
$PSNativeCommandUseErrorActionPreference = $false

$SkillNamePattern = '^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$'
$OwnerPattern = '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$'
$RepoPattern = '^(?!\.{1,2}$)[A-Za-z0-9._-]{1,100}$'
$RefPattern = '^(?!.*\.\.)(?!.*//)[A-Za-z0-9][A-Za-z0-9._/-]*(?<!/)$'
$Agents = @('copilot', 'claude', 'neutral', 'all')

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
    [pscustomobject]@{ ExitCode = $code; Output = (@($out) -join "`n"); Error = $err }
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

# A path from the source tree must be relative, use forward slashes and
# stay inside the skill folder on every operating system.
function Test-SafeRelativePath {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path) -or $Path.Length -gt 400) { return $false }
    if ($Path -match '[\\:*?"<>|\x00-\x1f]') { return $false }
    foreach ($segment in $Path.Split('/')) {
        if (($segment -in @('', '.', '..')) -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) { return $false }
    }
    return $true
}

# Git names each file by the hash of "blob <size>\0<content>": SHA-1 for a
# 40-character name, SHA-256 for a 64-character name. Matching it proves the
# download is the file the tree listed.
function Get-GitBlobId {
    param([byte[]]$Bytes, [int]$Length)
    $header = [Text.Encoding]::ASCII.GetBytes("blob $($Bytes.Length)`0")
    $data = [byte[]]::new($header.Length + $Bytes.Length)
    [Array]::Copy($header, $data, $header.Length)
    [Array]::Copy($Bytes, 0, $data, $header.Length, $Bytes.Length)
    $hash = if ($Length -eq 64) { [Security.Cryptography.SHA256]::HashData($data) } else { [Security.Cryptography.SHA1]::HashData($data) }
    return [Convert]::ToHexString($hash).ToLowerInvariant()
}

# True for a symbolic link or junction, and when the link target cannot be
# read. Other reparse points, such as folders synced by OneDrive, are
# ordinary folders and files. A method call, not the LinkTarget property,
# because PowerShell hides errors thrown by property getters.
function Test-IsLink {
    param($Item)
    try { return $null -ne $Item.ResolveLinkTarget($false) }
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

# Throws unless the target's base folder (the repository or home folder)
# still exists and its install folder still leads to the real folder found
# when the plan was made. Resolve-RealPath walks every folder from the root
# of the drive down, so a folder anywhere on that path that became a link,
# or a link that now points elsewhere, stops the run.
function Assert-Destination {
    param($Target)
    if (-not [IO.Directory]::Exists($Target.Base)) { throw "The folder $($Target.Base) is missing." }
    $now = Resolve-RealPath $Target.Parent
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $now.Equals($Target.RealParent, $comparison)) {
        throw "$($Target.Parent) leads to $now instead of $($Target.RealParent): a folder on that path is a link, or a link changed during the run."
    }
}

# Unix only: whether the owner execute bit is set, which is what git
# records as mode 100755. PowerShell 7.2 runs on .NET 6, which cannot read
# file modes, so this reads the mode column of ls(1) ("-rwxr-xr-x").
function Test-Executable {
    param([string]$Path)
    $ls = (Get-Command ls -CommandType Application -TotalCount 1 -ErrorAction Stop).Source
    $out = @(& $ls -ld $Path)
    if ($LASTEXITCODE -ne 0 -or $out.Count -eq 0 -or "$($out[0])".Length -lt 10) { throw "Could not read the mode of $Path." }
    return "$($out[0])"[3] -cin 'x', 's'
}

# Relative path (with forward slashes, exact letter case) to SHA-256 of
# every file in an installed skill folder. On macOS and Linux an executable
# file's value ends in ' executable', so a changed bit counts as a change.
function Get-InstalledFile {
    param([string]$Folder)
    $map = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    $prefix = $Folder.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    foreach ($item in Get-ChildItem -LiteralPath $Folder -Recurse -Force) {
        if (Test-IsLink $item) { throw "$($item.FullName) is a link. Remove it or install by hand." }
        if ($item.PSIsContainer) { continue }
        $relative = $item.FullName.Substring($prefix.Length).Replace([IO.Path]::DirectorySeparatorChar, '/')
        $value = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
        if (-not $IsWindows -and (Test-Executable $item.FullName)) { $value += ' executable' }
        $map[$relative] = $value
    }
    return $map
}

# True if Folder is still a real folder holding exactly Expected, a map
# from Get-InstalledFile. Used right before this run moves or deletes an
# install folder, so a copy someone else put there is kept.
function Test-SameInstall {
    param([string]$Folder, $Expected)
    try {
        $item = Get-Item -LiteralPath $Folder -Force
        if (-not $item.PSIsContainer -or (Test-IsLink $item)) { return $false }
        $now = Get-InstalledFile -Folder $Folder
    }
    catch { return $false }
    if ($now.Count -ne $Expected.Count) { return $false }
    foreach ($key in $Expected.Keys) {
        if (-not $now.ContainsKey($key) -or $now[$key] -ne $Expected[$key]) { return $false }
    }
    return $true
}

# Puts every target back, last one first, and removes the folders this run
# created for it. Each step checks the target's path first. Returns $false
# if anything could not be put back; each such item is named on stderr.
function Undo-Install {
    param($Targets)
    $ok = $true
    for ($i = $Targets.Count - 1; $i -ge 0; $i--) {
        $t = $Targets[$i]
        if ($t.State -ne 'planned') {
            $checked = $false
            try {
                Assert-Destination $t
                $checked = $true
                # This run's staged copy goes first, so a failed restore
                # below cannot leave it behind to load as a second skill.
                # Failing to remove it must not stop the restore.
                if (Test-Path -LiteralPath $t.New) {
                    try { Remove-Item -LiteralPath $t.New -Recurse -Force }
                    catch {
                        $ok = $false
                        Write-Failure "Could not remove this run's staged copy $($t.New): $($_.Exception.Message)"
                    }
                }
                if ($t.State -eq 'swapped') {
                    if (-not (Test-SameInstall $t.Final $t.Mine)) {
                        throw "$($t.Final) was replaced after this run installed it. It was left as it is."
                    }
                    Remove-Item -LiteralPath $t.Final -Recurse -Force
                    $t.State = if ($t.HadOld) { 'moved-old' } else { 'staged' }
                }
                if ($t.State -eq 'moved-old') { Rename-Item -LiteralPath $t.Old -NewName $t.Leaf }
                $t.State = 'planned'
            }
            catch {
                $ok = $false
                $msg = "Could not restore $($t.Final): $($_.Exception.Message)"
                if ($t.HadOld -and $t.State -in 'swapped', 'moved-old') {
                    $msg += if ($checked) { " The copy from before this run is at $($t.Old)." }
                    else { " The copy from before this run is still in the folder that was at $($t.Parent) when the install started." }
                }
                Write-Failure $msg
            }
        }
        for ($j = $t.Created.Count - 1; $j -ge 0; $j--) {
            $dir = $t.Created[$j]
            try {
                Assert-Destination $t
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
    }
    return $ok
}

try {
    # 1. Check the arguments before reading anything.
    $invalid = @(
        if ($UnexpectedArguments) { "Unknown argument(s): $($UnexpectedArguments -join ' ')." }
        if ($SkillName -notmatch $SkillNamePattern) {
            "Invalid skill name '$SkillName'. Pass one folder name from 'gh misc-tools list', such as iterate-pr-review."
        }
        if ($Agent -notin $Agents) { "-Agent must be one of: $($Agents -join ', '). Got '$Agent'." }
        if ($SourceOwner -notmatch $OwnerPattern) { "-SourceOwner '$SourceOwner' is not a GitHub account name." }
        if ($SourceRepo -notmatch $RepoPattern) { "-SourceRepo '$SourceRepo' is not a repository name." }
        if ($Ref -notmatch $RefPattern) { "-Ref '$Ref' is not a branch, tag or commit name." }
    )
    if ($invalid) {
        foreach ($m in $invalid) { Write-Failure $m }
        exit 2
    }
    $Agent = $Agent.ToLowerInvariant()
    $repoInstall = $PSBoundParameters.ContainsKey('TargetRepoPath')
    if ($repoInstall -and [string]::IsNullOrWhiteSpace($TargetRepoPath)) {
        Write-Failure '-TargetRepoPath is blank. Pass a repository folder, or leave the option out for a per-user install.'
        exit 2
    }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Failure 'The GitHub CLI (gh) is required. Install it from https://cli.github.com/'
        exit 1
    }

    if ($repoInstall) {
        if (-not (Test-Path -LiteralPath $TargetRepoPath -PathType Container)) {
            Write-Failure "Target repository folder not found: $TargetRepoPath"
            exit 1
        }
        # Resolve links once, so a user may start in a linked folder. Every
        # install folder below it must then be reached without links.
        $installBase = Resolve-RealPath (Resolve-Path -LiteralPath $TargetRepoPath).ProviderPath
        $rootsByAgent = [ordered]@{ copilot = '.github/skills'; claude = '.claude/skills'; neutral = '.agents/skills' }
    }
    else {
        $homeDir = $HOME
        if ([string]::IsNullOrWhiteSpace($homeDir)) { $homeDir = [Environment]::GetFolderPath('UserProfile') }
        if ([string]::IsNullOrWhiteSpace($homeDir)) { throw 'Could not find your home folder.' }
        $installBase = [IO.Path]::GetFullPath($homeDir)
        $rootsByAgent = [ordered]@{ copilot = '.copilot/skills'; claude = '.claude/skills'; neutral = '.agents/skills' }
    }
    $roots = if ($Agent -eq 'all') { @($rootsByAgent.Values) } else { @($rootsByAgent[$Agent]) }

    # 2. Resolve one commit so every file comes from the same revision.
    $source = "$SourceOwner/$SourceRepo"
    $commit = Get-Prop (Get-GhJson -ApiPath "repos/$source/commits/$Ref") 'sha'
    if ($commit -notmatch '^[0-9a-f]{40}(?:[0-9a-f]{24})?$') { throw "Could not resolve '$Ref' in $source to a commit." }
    Write-Host "Source: $source at $commit ($Ref)"

    # 3. Find the skill folder at that commit.
    $listing = @(Get-GhJson -ApiPath "repos/$source/contents/agents/skills?ref=$commit")
    $folders = @($listing | Where-Object { (Get-Prop $_ 'type') -eq 'dir' })
    $entry = $folders | Where-Object { (Get-Prop $_ 'name') -ceq $SkillName } | Select-Object -First 1
    if (-not $entry) {
        $message = "Skill '$SkillName' was not found in $source at $commit."
        $names = @($folders | ForEach-Object { Get-Prop $_ 'name' })
        $nearest = $names | Where-Object { $_ -ieq $SkillName } | Select-Object -First 1
        if ($nearest) { $message += " Names are case-sensitive. Did you mean '$nearest'?" }
        elseif ($names.Count -gt 0) { $message += " Available: $($names -join ', ')." }
        Write-Failure $message
        exit 1
    }
    $returnedPath = Get-Prop $entry 'path'
    if ($returnedPath -cne "agents/skills/$SkillName") {
        throw "GitHub returned '$returnedPath' when 'agents/skills/$SkillName' was requested."
    }
    $treeSha = Get-Prop $entry 'sha'
    if ($treeSha -notmatch '^[0-9a-f]{40}(?:[0-9a-f]{24})?$') { throw "GitHub returned no valid folder id for $SkillName." }

    # 4. List every file of the skill in one call and check each path.
    $tree = Get-GhJson -ApiPath "repos/$source/git/trees/$($treeSha)?recursive=1"
    if ((Get-Prop $tree 'truncated') -eq $true) { throw "GitHub truncated the file list of $SkillName. Install it from a local checkout." }
    $files = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($e in @(Get-Prop $tree 'tree')) {
        $path = [string](Get-Prop $e 'path')
        $type = Get-Prop $e 'type'
        if (-not (Test-SafeRelativePath $path)) { throw "The skill lists an unsafe path: '$path'." }
        if (-not $seen.Add($path)) { throw "The skill has two paths that differ only in letter case: '$path'." }
        if ($type -eq 'tree') { continue }
        if ($type -ne 'blob') { throw "'$path' is a $type, not a file. Submodules are not supported." }
        $mode = Get-Prop $e 'mode'
        if ($mode -notin '100644', '100755') { throw "'$path' has mode $mode. Links are not supported." }
        $sha = Get-Prop $e 'sha'
        $size = Get-Prop $e 'size'
        if (($sha -notmatch '^[0-9a-f]{40}(?:[0-9a-f]{24})?$') -or (($size -isnot [long]) -and ($size -isnot [int])) -or ($size -lt 0)) {
            throw "GitHub returned no valid id or size for '$path'."
        }
        $files.Add([pscustomobject]@{ Path = $path; Sha = $sha; Size = [long]$size; Executable = ($mode -eq '100755'); Bytes = $null })
    }
    if (-not ($files | Where-Object { $_.Path -ceq 'SKILL.md' })) {
        throw "agents/skills/$SkillName has no SKILL.md at $commit."
    }

    # 5. Download and check every file before anything is written.
    $failures = @()
    foreach ($f in $files) {
        try {
            $blob = Get-GhJson -ApiPath "repos/$source/git/blobs/$($f.Sha)"
            if ((Get-Prop $blob 'encoding') -ne 'base64') { throw 'GitHub did not return base64 content.' }
            $encoded = ([string](Get-Prop $blob 'content')) -replace '\s', ''
            $bytes = [Convert]::FromBase64String($encoded)
            if ($bytes.Length -ne $f.Size) { throw "got $($bytes.Length) bytes, expected $($f.Size)." }
            if ((Get-GitBlobId -Bytes $bytes -Length $f.Sha.Length) -ne $f.Sha) { throw 'the content does not match its git hash.' }
            $f.Bytes = $bytes
        }
        catch {
            $failures += "$($f.Path): $($_.Exception.Message)"
        }
    }
    if ($failures.Count -gt 0) {
        foreach ($m in $failures) { Write-Failure $m }
        Write-Failure "The download of $SkillName is incomplete. Nothing was changed."
        exit 1
    }
    Write-Host "Checked $($files.Count) file(s)."

    # 6. Check each install folder and compare it with the download. The
    #    download takes time, so every path is checked now.
    $id = [guid]::NewGuid().ToString('N').Substring(0, 12)
    $wanted = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($f in $files) {
        $value = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]]$f.Bytes))
        if ($f.Executable -and -not $IsWindows) { $value += ' executable' }
        $wanted[$f.Path] = $value
    }
    $planned = [Collections.Generic.Dictionary[string, string]]::new(
        $(if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }))
    $targets = foreach ($root in $roots) {
        $parent = [IO.Path]::GetFullPath([IO.Path]::Combine($installBase, $root))
        $probe = $parent
        while (-not (Test-Path -LiteralPath $probe)) { $probe = Split-Path -Parent $probe }
        if (-not (Test-Path -LiteralPath $probe -PathType Container)) { throw "$probe is a file, but a folder is needed there." }
        $final = Join-Path $parent $SkillName
        # RealParent is where the install folder must lead at every later
        # step. In a repository it is the path itself, so no link is
        # allowed below the repository folder. Per-user folders may be
        # links, as long as they do not change during the run.
        $t = [pscustomobject]@{
            Base = $installBase; Parent = $parent
            RealParent = $(if ($repoInstall) { $parent } else { Resolve-RealPath $parent })
            Final = $final; Leaf = $SkillName
            New = Join-Path $parent ".$SkillName.new-$id"; Old = Join-Path $parent ".$SkillName.old-$id"
            Created = [Collections.Generic.List[string]]::new()
            HadOld = $false; Seen = $null; Mine = $null; Added = @(); Changed = @(); Removed = @(); Unchanged = $false
            State = 'planned'
        }
        Assert-Destination $t
        # Per-user folders can be one folder through a link, for example
        # ~/.claude/skills linked to ~/.agents/skills. Install it once.
        $real = Resolve-RealPath $final
        if ($planned.ContainsKey($real)) {
            Write-Host "  $final is the same folder as $($planned[$real]). Installing it once."
            continue
        }
        $planned[$real] = $final
        $existing = $null
        if (Test-Path -LiteralPath $final) {
            $item = Get-Item -LiteralPath $final -Force
            if (-not $item.PSIsContainer) { throw "$final is a file, but a folder is needed there." }
            if (Test-IsLink $item) { throw "$final is a link. Remove the link or install by hand." }
            try { $existing = Get-InstalledFile -Folder $final }
            catch { throw "Cannot read the installed skill at ${final}: $($_.Exception.Message)" }
        }
        $added = @(); $changed = @(); $removed = @()
        foreach ($key in $wanted.Keys) {
            if ($null -eq $existing -or -not $existing.ContainsKey($key)) { $added += $key }
            elseif ($existing[$key] -ne $wanted[$key]) { $changed += $key }
        }
        if ($null -ne $existing) {
            foreach ($key in $existing.Keys) { if (-not $wanted.ContainsKey($key)) { $removed += $key } }
        }
        $t.HadOld = $null -ne $existing
        $t.Seen = $existing
        $t.Added = $added; $t.Changed = $changed; $t.Removed = $removed
        $t.Unchanged = $t.HadOld -and ($added.Count + $changed.Count + $removed.Count) -eq 0
        $t
    }
    $targets = @($targets)
    $toInstall = @($targets | Where-Object { -not $_.Unchanged })
    if ($toInstall.Count -eq 0) {
        foreach ($t in $targets) { Write-Host "  Unchanged: $($t.Final)" }
        Write-Host "Skill '$SkillName' is already up to date."
        exit 0
    }

    # 7. Write the complete skill next to each folder, then swap it in.
    #    Each write first checks that the folder still leads where it did.
    $sep = [IO.Path]::DirectorySeparatorChar
    try {
        foreach ($t in $toInstall) {
            Assert-Destination $t
            $t.State = 'staged'
            $missing = [Collections.Generic.List[string]]::new()
            $probe = $t.Parent
            while (-not (Test-Path -LiteralPath $probe)) { $missing.Insert(0, $probe); $probe = Split-Path -Parent $probe }
            foreach ($m in $missing) { [void][IO.Directory]::CreateDirectory($m); $t.Created.Add($m) }

            $newPrefix = $t.New + $sep
            foreach ($f in $files) {
                $dest = [IO.Path]::GetFullPath([IO.Path]::Combine($t.New, $f.Path.Replace('/', $sep)))
                if (-not $dest.StartsWith($newPrefix, [StringComparison]::Ordinal)) { throw "'$($f.Path)' resolves outside the skill folder." }
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
                [IO.File]::WriteAllBytes($dest, [byte[]]$f.Bytes)
                if ($f.Executable -and -not $IsWindows) {
                    & (Get-Command chmod -CommandType Application -TotalCount 1 -ErrorAction Stop).Source +x $dest
                    if ($LASTEXITCODE -ne 0) { throw "Could not make $dest executable." }
                }
            }
            # This copy as the filesystem reports it, which a rollback checks
            # before removing it (some filesystems show every file executable).
            $t.Mine = Get-InstalledFile -Folder $t.New
        }
        foreach ($t in $toInstall) {
            Assert-Destination $t
            if ($t.HadOld) {
                # Move aside only the copy that was planned against.
                if (-not (Test-SameInstall $t.Final $t.Seen)) { throw "$($t.Final) changed after the plan was made. It was left as it is." }
                Rename-Item -LiteralPath $t.Final -NewName (Split-Path -Leaf $t.Old)
                $t.State = 'moved-old'
            }
            # Rename-Item does not replace an existing folder, so a folder
            # that appeared after the plan was made stays as it is.
            try { Rename-Item -LiteralPath $t.New -NewName $t.Leaf }
            catch {
                if (Test-Path -LiteralPath $t.Final) { throw "$($t.Final) appeared after the plan was made. It was left as it is." }
                throw
            }
            $t.State = 'swapped'
        }
    }
    catch {
        Write-Failure "Install failed: $($_.Exception.Message)"
        if (Undo-Install -Targets $toInstall) {
            Write-Failure 'Every install folder was put back as it was.'
        }
        else {
            Write-Failure 'Some folders could not be restored. Check the folders listed above.'
        }
        exit 1
    }

    # 8. Remove the previous copies. A copy left behind could load as a
    #    second skill, so failing to remove one is an error.
    $leftovers = @()
    foreach ($t in $toInstall) {
        if (-not $t.HadOld) { continue }
        try { Assert-Destination $t }
        catch {
            # The path now leads elsewhere, so deleting through it would hit
            # someone else's folder.
            $leftovers += "Did not remove the previous copy $($t.Old): $($_.Exception.Message) It is still in the folder that was at $($t.Parent) when the install started. Delete it there, not through $($t.Parent) as it is now."
            continue
        }
        try { Remove-Item -LiteralPath $t.Old -Recurse -Force }
        catch { $leftovers += "Could not remove the previous copy at $($t.Old): $($_.Exception.Message) Delete it by hand." }
    }

    Write-Host ''
    Write-Host "Installed '$SkillName' from $source at $commit."
    foreach ($t in $targets) {
        if ($t.Unchanged) { Write-Host "  Unchanged: $($t.Final)"; continue }
        $verb = if ($t.HadOld) { 'Replaced: ' } else { 'Created:  ' }
        Write-Host "  $verb $($t.Final) ($($t.Added.Count) added, $($t.Changed.Count) changed, $($t.Removed.Count) removed)"
        foreach ($r in $t.Removed) { Write-Host "    removed $r" }
    }
    if ($leftovers.Count -gt 0) {
        foreach ($l in $leftovers) { Write-Failure $l }
        exit 1
    }
    if ($repoInstall) {
        Write-Host 'Review and commit the changes in the target repository.'
    }
    exit 0
}
catch {
    Write-Failure $_.Exception.Message
    Write-Failure 'Nothing was changed.'
    exit 1
}

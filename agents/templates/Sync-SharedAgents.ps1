<#
.SYNOPSIS
    Proposes the shared AGENTS.md to the template repositories as pull
    requests.

.DESCRIPTION
    Compares agents/templates/_shared/AGENTS.md with the root AGENTS.md on
    the default branch of each template repository, and shows the
    differences.

    By default the script only reads. It never writes to a default branch.
    With -Apply, for each repository that needs a change, it:

      1. creates a new branch from the commit it compared against,
      2. commits the new AGENTS.md to that branch,
      3. reads the file back to check it, and
      4. opens a pull request for review.

    Sections (## headings) that exist only in a target repository are kept
    where they are. Text before the first ## heading, and every shared
    section, come from the shared copy. The script stops for a repository
    when it cannot merge safely: a repeated heading, a heading that matches a
    shared heading except for letter case, or a code block that is never
    closed.

    Requires the GitHub CLI (gh). Reading needs read access. -Apply needs
    permission to push branches and open pull requests. Git is used to show
    differences.

.PARAMETER Org
    GitHub user or organization that owns the template repositories.

.PARAMETER Repos
    Repository names to check.

.PARAMETER Apply
    Open a pull request in each repository that needs a change. Without this
    switch the script only shows differences.

.PARAMETER DryRun
    Accepted for compatibility. Showing differences is now the default.

.EXAMPLE
    ./Sync-SharedAgents.ps1

.EXAMPLE
    ./Sync-SharedAgents.ps1 -Apply

.NOTES
    Exit codes:
      0  Every repository was read and handled. Differences may exist.
      1  At least one repository failed or was stopped, or setup failed.
      2  Invalid combination of switches.
#>
[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$')]
    [string]$Org = 'jamesconsultingllc',

    [ValidateNotNullOrEmpty()]
    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string[]]$Repos = @('template-client', 'template-server', 'template-library'),

    [switch]$Apply,

    [switch]$DryRun
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$TargetPath = 'AGENTS.md'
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
function Invoke-Gh {
    param([Parameter(Mandatory)][string[]]$Arguments)
    # Collect stderr as error records instead of letting them stop the script.
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    $all = & gh @Arguments 2>&1
    $code = $LASTEXITCODE
    $out = foreach ($item in $all) { if ($item -isnot [Management.Automation.ErrorRecord]) { $item } }
    $err = foreach ($item in $all) { if ($item -is [Management.Automation.ErrorRecord]) { $item.Exception.Message } }
    [pscustomobject]@{
        ExitCode = $code
        Output   = (@($out) -join "`n")
        Error    = (@($err) -join ' ').Trim()
    }
}

# Calls the GitHub REST API through gh. Never throws for HTTP errors; the
# caller checks Ok and NotFound.
function Invoke-GhApi {
    param(
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'PUT')][string]$Method,
        [Parameter(Mandatory)][string]$ApiPath,
        [hashtable]$Body
    )
    $arguments = @('api', '-X', $Method, $ApiPath)
    $bodyFile = $null
    if ($Body) {
        $bodyFile = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($bodyFile, ($Body | ConvertTo-Json -Compress -Depth 5), $Utf8NoBom)
        $arguments += @('--input', $bodyFile)
    }
    try {
        $r = Invoke-Gh -Arguments $arguments
    }
    finally {
        if ($bodyFile) { Remove-Item -LiteralPath $bodyFile -Force -ErrorAction SilentlyContinue }
    }
    $result = [pscustomobject]@{
        Ok       = $false
        NotFound = $false
        Error    = ''
        Data     = $null
    }
    if ($r.ExitCode -ne 0) {
        $result.NotFound = $r.Error -match '\(HTTP 404\)'
        $result.Error = if ($r.Error) { $r.Error } else { "gh exited with code $($r.ExitCode)" }
        return $result
    }
    try {
        $result.Data = $r.Output | ConvertFrom-Json
        $result.Ok = $true
    }
    catch {
        $result.Error = "$Method $ApiPath returned data that is not valid JSON."
    }
    return $result
}

function ConvertTo-NormalizedText {
    param([string]$Text)
    return (($Text -replace "`r`n", "`n").TrimStart([char]0xFEFF).TrimEnd("`n")) + "`n"
}

function ConvertFrom-GhContent {
    param($Data, [string]$Where)
    if ($Data -is [array]) { throw "$Where is a folder, not a file." }
    $encoding = Get-Prop $Data 'encoding'
    $content = Get-Prop $Data 'content'
    if ((Get-Prop $Data 'type') -ne 'file' -or $encoding -ne 'base64' -or $null -eq $content) {
        throw "$Where has no base64 file content (encoding '$encoding')."
    }
    try {
        $bytes = [Convert]::FromBase64String(($content -replace '\s', ''))
        return (ConvertTo-NormalizedText $StrictUtf8.GetString($bytes))
    }
    catch {
        throw "$Where is not valid base64-encoded UTF-8 text."
    }
}

# Splits Markdown into the text before the first "## " heading and one
# chunk per "## " heading. Headings inside fenced code blocks are ignored.
function Split-Section {
    param([string]$Text, [string]$Name)
    $preamble = [Collections.Generic.List[string]]::new()
    $sections = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $current = $null
    $fence = $null
    foreach ($line in ($Text.TrimEnd("`n") -split "`n")) {
        if ($fence) {
            if ($line -match '^ {0,3}(`{3,}|~{3,})[ \t]*$' -and $Matches[1][0] -eq $fence[0] -and $Matches[1].Length -ge $fence.Length) {
                $fence = $null
            }
        }
        elseif ($line -match '^ {0,3}(`{3,}|~{3,})') {
            $fence = $Matches[1]
        }
        elseif ($line -match '^##[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$') {
            $heading = $Matches[1]
            if (-not $seen.Add($heading)) { throw "$Name has the heading '## $heading' more than once." }
            $current = [pscustomobject]@{ Heading = $heading; Lines = [Collections.Generic.List[string]]::new() }
            $sections.Add($current)
        }
        if ($current) { $current.Lines.Add($line) } else { $preamble.Add($line) }
    }
    if ($fence) { throw "$Name has a code block that is never closed." }
    [pscustomobject]@{ Preamble = $preamble; Sections = $sections }
}

# Builds the proposed file: the shared copy, plus every section that exists
# only in the target, placed after the shared section it followed before.
function Merge-SharedAgent {
    param([string]$Shared, [string]$Target, [string]$TargetName)
    $s = Split-Section -Text $Shared -Name 'The shared AGENTS.md'
    $t = Split-Section -Text $Target -Name "AGENTS.md in $TargetName"
    $sharedExact = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $sharedFolded = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($section in $s.Sections) {
        [void]$sharedExact.Add($section.Heading)
        $sharedFolded[$section.Heading] = $section.Heading
    }
    $anchors = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $after = ''
    $kept = 0
    foreach ($section in $t.Sections) {
        if ($sharedExact.Contains($section.Heading)) { $after = $section.Heading; continue }
        if ($sharedFolded.ContainsKey($section.Heading)) {
            throw ("AGENTS.md in $TargetName has '## $($section.Heading)', which differs from the shared " +
                "heading '## $($sharedFolded[$section.Heading])' only in letter case. Fix the heading by hand.")
        }
        if (-not $anchors.ContainsKey($after)) { $anchors[$after] = [Collections.Generic.List[object]]::new() }
        $anchors[$after].Add($section)
        $kept++
    }
    $out = [Collections.Generic.List[string]]::new()
    $out.AddRange($s.Preamble)
    if ($anchors.ContainsKey('')) { foreach ($local in $anchors['']) { $out.AddRange($local.Lines) } }
    foreach ($section in $s.Sections) {
        $out.AddRange($section.Lines)
        if ($anchors.ContainsKey($section.Heading)) {
            foreach ($local in $anchors[$section.Heading]) { $out.AddRange($local.Lines) }
        }
    }
    [pscustomobject]@{ Text = (ConvertTo-NormalizedText ($out -join "`n")); Kept = $kept }
}

function Show-Difference {
    param([string]$Label, [string]$Current, [string]$Proposed)
    Write-Host "Differences in $Label (lines starting with - are current, + are proposed):"
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('agents-sync-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        [IO.File]::WriteAllText((Join-Path $dir 'current'), $Current, $Utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $dir 'proposed'), $Proposed, $Utf8NoBom)
        $lines = & git -C $dir -c core.autocrlf=false diff --no-index --no-color -- current proposed 2>&1
        if ($LASTEXITCODE -gt 1) { throw "git diff failed: $($lines -join ' ')" }
        foreach ($line in $lines) { Write-Host "  $line" }
    }
    finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-SourceDescription {
    param([string]$Directory)
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return 'a local copy of gh-misc-tools' }
    $sha = & git -C $Directory rev-parse HEAD 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $sha) { return 'a local copy of gh-misc-tools' }
    $dirty = & git -C $Directory status --porcelain -- '_shared/AGENTS.md' 2>$null
    $suffix = if ($dirty) { ', with uncommitted edits' } else { '' }
    return "gh-misc-tools at $sha$suffix"
}

function Sync-Repository {
    param([string]$Name, [string]$Shared, [string]$SourceText)
    $repo = "$Org/$Name"
    $result = [pscustomobject]@{ Repo = $Name; Status = 'Failed'; Detail = '' }
    Write-Host ''
    Write-Host "--- $repo ---"

    $info = Invoke-GhApi -Method GET -ApiPath "repos/$repo"
    if (-not $info.Ok) { $result.Detail = "Cannot read the repository: $($info.Error)"; return $result }
    $defaultBranch = Get-Prop $info.Data 'default_branch'
    if (-not $defaultBranch) { $result.Detail = 'The repository has no default branch.'; return $result }

    $ref = Invoke-GhApi -Method GET -ApiPath "repos/$repo/git/ref/heads/$defaultBranch"
    $baseSha = Get-Prop (Get-Prop $ref.Data 'object') 'sha'
    if (-not $ref.Ok -or $baseSha -notmatch '^[0-9a-f]{40}$') {
        $result.Detail = "Cannot read branch ${defaultBranch}: $($ref.Error)"
        return $result
    }

    $file = Invoke-GhApi -Method GET -ApiPath "repos/$repo/contents/$($TargetPath)?ref=$baseSha"
    $remoteText = $null
    $blobSha = $null
    if ($file.Ok) {
        try { $remoteText = ConvertFrom-GhContent -Data $file.Data -Where "$TargetPath in $repo" }
        catch { $result.Detail = $_.Exception.Message; return $result }
        $blobSha = Get-Prop $file.Data 'sha'
    }
    elseif (-not $file.NotFound) {
        $result.Detail = "Cannot read ${TargetPath}: $($file.Error)"
        return $result
    }

    if ($null -eq $remoteText) {
        $proposed = $Shared
        Write-Host "$TargetPath does not exist on $defaultBranch."
    }
    else {
        try { $merge = Merge-SharedAgent -Shared $Shared -Target $remoteText -TargetName $repo }
        catch { $result.Status = 'Stopped'; $result.Detail = $_.Exception.Message; return $result }
        $proposed = $merge.Text
        if ($merge.Kept -gt 0) { Write-Host "Keeping $($merge.Kept) section(s) that exist only in $repo." }
        if ([string]::Equals($proposed, $remoteText, [StringComparison]::Ordinal)) {
            $result.Status = 'No changes'
            $result.Detail = "Matches $defaultBranch at $baseSha."
            Write-Host 'No changes.'
            return $result
        }
    }

    Show-Difference -Label "$repo/$TargetPath" -Current ($(if ($null -eq $remoteText) { '' } else { $remoteText })) -Proposed $proposed

    if (-not $Apply) {
        $result.Status = 'Differs'
        $result.Detail = 'Rerun with -Apply to open a pull request.'
        return $result
    }

    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Utf8NoBom.GetBytes($proposed))).ToLowerInvariant()
    $branch = "chore/sync-shared-agents-$($hash.Substring(0, 12))"
    if ($branch -ceq $defaultBranch) {
        $result.Detail = 'Refusing to write: the new branch name equals the default branch.'
        return $result
    }

    $create = Invoke-GhApi -Method POST -ApiPath "repos/$repo/git/refs" -Body @{ ref = "refs/heads/$branch"; sha = $baseSha }
    if (-not $create.Ok) { $result.Detail = "Cannot create branch ${branch}: $($create.Error)"; return $result }

    $put = @{
        message = 'docs: sync shared AGENTS.md from gh-misc-tools'
        content = [Convert]::ToBase64String($Utf8NoBom.GetBytes($proposed))
        branch  = $branch
    }
    if ($blobSha) { $put.sha = $blobSha }
    $write = Invoke-GhApi -Method PUT -ApiPath "repos/$repo/contents/$TargetPath" -Body $put
    if (-not $write.Ok) {
        $result.Detail = "Cannot commit to branch $branch (the branch was created; delete it if unused): $($write.Error)"
        return $result
    }

    $check = Invoke-GhApi -Method GET -ApiPath "repos/$repo/contents/$($TargetPath)?ref=$branch"
    $written = $null
    if ($check.Ok) {
        try { $written = ConvertFrom-GhContent -Data $check.Data -Where "$TargetPath on $branch" } catch { $written = $null }
    }
    if ($null -eq $written -or -not [string]::Equals($written, $proposed, [StringComparison]::Ordinal)) {
        $result.Detail = "The file on branch $branch does not match what was sent. No pull request was opened."
        return $result
    }

    $body = @"
Updates the root AGENTS.md from the shared copy in $SourceText.

- Shared sections and the text before the first ## heading come from the shared copy.
- Sections that exist only in this repository are kept where they were.

Review the diff before merging. Opened by Sync-SharedAgents.ps1.
"@
    $pr = Invoke-GhApi -Method POST -ApiPath "repos/$repo/pulls" -Body @{
        title = 'docs: sync shared AGENTS.md'
        head  = $branch
        base  = $defaultBranch
        body  = $body
    }
    $url = Get-Prop $pr.Data 'html_url'
    if (-not $pr.Ok -or -not $url) {
        $result.Detail = "Branch $branch is ready, but the pull request failed: $($pr.Error)"
        return $result
    }
    $result.Status = 'PR opened'
    $result.Detail = $url
    return $result
}

try {
    if ($Apply -and $DryRun) {
        Write-Failure '-Apply and -DryRun cannot be used together.'
        exit 2
    }
    if ($DryRun) { Write-Host 'Note: -DryRun is no longer needed. Showing differences is the default.' }

    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $sourcePath = Join-Path (Join-Path $scriptDir '_shared') 'AGENTS.md'
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        Write-Failure "Shared source not found: $sourcePath"
        exit 1
    }
    foreach ($tool in 'gh', 'git') {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            Write-Failure "$tool is required and was not found on PATH."
            exit 1
        }
    }
    try {
        $shared = ConvertTo-NormalizedText ([IO.File]::ReadAllText($sourcePath, $StrictUtf8))
        [void](Split-Section -Text $shared -Name 'The shared AGENTS.md')
    }
    catch {
        Write-Failure "Cannot use ${sourcePath}: $($_.Exception.Message)"
        exit 1
    }
    $sourceText = Get-SourceDescription -Directory $scriptDir
    $mode = if ($Apply) { 'opening pull requests' } else { 'showing differences only' }
    Write-Host "Shared source: $sourcePath ($sourceText)"
    Write-Host "Mode: $mode"

    $results = foreach ($name in $Repos) {
        try {
            Sync-Repository -Name $name -Shared $shared -SourceText $sourceText
        }
        catch {
            [pscustomobject]@{ Repo = $name; Status = 'Failed'; Detail = $_.Exception.Message }
        }
    }

    Write-Host ''
    Write-Host '--- Summary ---'
    foreach ($r in $results) { Write-Host ('{0,-24} {1,-11} {2}' -f $r.Repo, $r.Status, $r.Detail) }

    $bad = @($results | Where-Object { $_.Status -in 'Failed', 'Stopped' })
    if ($bad.Count -gt 0) {
        Write-Failure "$($bad.Count) repository(ies) failed or stopped. See the summary above."
        exit 1
    }
    exit 0
}
catch {
    Write-Failure $_.Exception.Message
    exit 1
}

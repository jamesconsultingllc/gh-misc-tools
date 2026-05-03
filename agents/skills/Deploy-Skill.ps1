<#
.SYNOPSIS
    Deploys an agent skill from misc-tools either globally (per-user) or into
    a specific repository.

.DESCRIPTION
    Pulls a skill (SKILL.md + references/) from jamesconsultingllc/misc-tools
    via the GitHub API and writes it where local agents (Copilot, Claude) can
    discover it.

    When -TargetRepoPath is omitted, the skill is installed globally under the
    user's home directory:
        ~/.copilot/skills/<SkillName>/
        ~/.claude/skills/<SkillName>/
        ~/.agents/skills/<SkillName>/

    When -TargetRepoPath is supplied, the skill is installed into that repo:
        <repo>/.github/skills/<SkillName>/   (copilot)
        <repo>/.claude/skills/<SkillName>/   (claude)
        <repo>/.agents/skills/<SkillName>/   (neutral)

    Skill files are upstream-owned tooling, so this overwrites by design.
    For AGENTS.md content (which has repo-specific customizations), use the
    apply-agent-instructions skill instead.

.PARAMETER TargetRepoPath
    Optional path to a target repository's working tree. May be absolute or
    relative (relative paths are resolved against the current directory).
    When omitted, the skill is installed globally under the user's home
    directory (see DESCRIPTION).

.PARAMETER SkillName
    Skill folder name under agents/skills/ in misc-tools (e.g. 'apply-agent-instructions').

.PARAMETER Agent
    Which agent convention(s) to deploy under. One of: copilot, claude, neutral, all.
    Defaults to 'all'.

.PARAMETER SourceOwner
    GitHub org/user hosting misc-tools. Defaults to 'jamesconsultingllc'.

.PARAMETER SourceRepo
    Repo name. Defaults to 'misc-tools'.

.PARAMETER Ref
    Git ref (branch/tag/sha). Defaults to 'main'.

.EXAMPLE
    ./Deploy-Skill.ps1 -SkillName iterate-pr-review
    # Global install: ~/.copilot/skills/iterate-pr-review, etc.

.EXAMPLE
    ./Deploy-Skill.ps1 -SkillName iterate-pr-review -Agent copilot
    # Global install, copilot only: ~/.copilot/skills/iterate-pr-review

.EXAMPLE
    ./Deploy-Skill.ps1 -TargetRepoPath E:\rajfinancial -SkillName apply-agent-instructions
    # Repo-local install under E:\rajfinancial\.github\skills\..., etc.
#>
[CmdletBinding()]
param(
    # SkillName is Position 0 so `./Deploy-Skill.ps1 iterate-pr-review` works
    # under the (now-default) global install path. TargetRepoPath is named-
    # only — passing it positionally would re-introduce the ambiguity that
    # made `./Deploy-Skill.ps1 <name>` previously bind to TargetRepoPath.
    [Parameter(Mandatory, Position = 0)]
    [string]$SkillName,

    [Parameter(Position = 1)]
    [string]$TargetRepoPath,

    [ValidateSet('copilot', 'claude', 'neutral', 'all')]
    [string]$Agent = 'all',

    [string]$SourceOwner = 'jamesconsultingllc',
    [string]$SourceRepo  = 'misc-tools',
    [string]$Ref         = 'main'
)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "GitHub CLI 'gh' is required. Install from https://cli.github.com/"
}

# Treat null/empty -TargetRepoPath as if it were not supplied, so callers
# splatting from environments where the value may be empty still get the
# expected global-install behavior.
$globalInstall = -not $PSBoundParameters.ContainsKey('TargetRepoPath') -or
                 [string]::IsNullOrWhiteSpace($TargetRepoPath)

if ($globalInstall) {
    $homeDir = $HOME
    if ([string]::IsNullOrWhiteSpace($homeDir)) {
        $homeDir = [Environment]::GetFolderPath('UserProfile')
    }
    if ([string]::IsNullOrWhiteSpace($homeDir)) {
        $homeDir = if ($env:HOME) { $env:HOME } else { $env:USERPROFILE }
    }
    if ([string]::IsNullOrWhiteSpace($homeDir)) {
        throw "Could not resolve user home directory."
    }
    $installBase = $homeDir
    $rootsByAgent = @{
        copilot = '.copilot/skills'
        claude  = '.claude/skills'
        neutral = '.agents/skills'
    }
    Write-Host "Installing globally under $installBase" -ForegroundColor Cyan
}
else {
    if (-not (Test-Path -LiteralPath $TargetRepoPath -PathType Container)) {
        throw "Target repo path is not an existing directory: $TargetRepoPath"
    }
    $installBase = (Resolve-Path -LiteralPath $TargetRepoPath).Path
    $rootsByAgent = @{
        copilot = '.github/skills'
        claude  = '.claude/skills'
        neutral = '.agents/skills'
    }
    Write-Host "Installing into repo $installBase" -ForegroundColor Cyan
}

$destRoots = switch ($Agent) {
    'copilot' { @($rootsByAgent.copilot) }
    'claude'  { @($rootsByAgent.claude) }
    'neutral' { @($rootsByAgent.neutral) }
    'all'     { @($rootsByAgent.copilot, $rootsByAgent.claude, $rootsByAgent.neutral) }
}

$skillSourcePath = "agents/skills/$SkillName"

function Get-SkillFiles {
    param([string]$ApiPath)

    $items = gh api "repos/$SourceOwner/$SourceRepo/contents/$ApiPath`?ref=$Ref" | ConvertFrom-Json
    foreach ($item in $items) {
        if ($item.type -eq 'file') {
            [pscustomobject]@{
                RelativePath = $item.path.Substring($skillSourcePath.Length).TrimStart('/')
                DownloadUrl  = $item.download_url
            }
        }
        elseif ($item.type -eq 'dir') {
            Get-SkillFiles -ApiPath $item.path
        }
    }
}

Write-Host "Fetching skill '$SkillName' from $SourceOwner/$SourceRepo@$Ref ..." -ForegroundColor Cyan
$files = @(Get-SkillFiles -ApiPath $skillSourcePath)

if ($files.Count -eq 0) {
    throw "No files found at $skillSourcePath in $SourceOwner/$SourceRepo@$Ref"
}

Write-Host "Found $($files.Count) file(s)." -ForegroundColor Green

foreach ($root in $destRoots) {
    $skillRoot = Join-Path $installBase (Join-Path $root $SkillName)
    Write-Host ""
    Write-Host "Deploying to $skillRoot" -ForegroundColor Cyan

    if (-not (Test-Path $skillRoot)) {
        New-Item -ItemType Directory -Path $skillRoot -Force | Out-Null
    }

    foreach ($file in $files) {
        $destPath = Join-Path $skillRoot $file.RelativePath
        $destDir  = Split-Path -Parent $destPath
        if (-not (Test-Path $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }

        Invoke-WebRequest -Uri $file.DownloadUrl -OutFile $destPath -UseBasicParsing | Out-Null
        Write-Host "  + $($file.RelativePath)" -ForegroundColor DarkGray
    }
}

Write-Host ""
Write-Host "Done. Skill '$SkillName' deployed." -ForegroundColor Green
if ($globalInstall) {
    Write-Host "Skill is now available to agents that load from your home directory." -ForegroundColor Yellow
}
else {
    Write-Host "Commit the new files in the target repo to make the skill available to agents." -ForegroundColor Yellow
}

<#
.SYNOPSIS
    Deploys an agent skill from misc-tools into a target repository.

.DESCRIPTION
    Pulls a skill (SKILL.md + references/) from jamesconsultingllc/misc-tools
    via the GitHub API and writes it into the target repo so local agents
    (Copilot, Claude) can discover it.

    Skill files are upstream-owned tooling, so this overwrites by design.
    For AGENTS.md content (which has repo-specific customizations), use the
    apply-agent-instructions skill instead.

.PARAMETER TargetRepoPath
    Absolute path to the target repository's working tree. Defaults to the
    current working directory when not specified.

.PARAMETER SkillName
    Skill folder name under agents/skills/ in misc-tools (e.g. 'apply-agent-instructions').

.PARAMETER Agent
    Which agent convention(s) to deploy under. One of: copilot, claude, neutral, all.
    Defaults to 'all' (writes to .github/skills/, .claude/skills/, and .agents/skills/).

.PARAMETER SourceOwner
    GitHub org/user hosting misc-tools. Defaults to 'jamesconsultingllc'.

.PARAMETER SourceRepo
    Repo name. Defaults to 'misc-tools'.

.PARAMETER Ref
    Git ref (branch/tag/sha). Defaults to 'main'.

.EXAMPLE
    ./Deploy-Skill.ps1 -SkillName iterate-pr-review
    # Installs into the current directory (PWD) under all three agent roots.

.EXAMPLE
    ./Deploy-Skill.ps1 -TargetRepoPath E:\rajfinancial -SkillName apply-agent-instructions

.EXAMPLE
    ./Deploy-Skill.ps1 -TargetRepoPath E:\rajfinancial -SkillName apply-agent-instructions -Agent copilot
#>
[CmdletBinding()]
param(
    [string]$TargetRepoPath = (Get-Location).Path,

    [Parameter(Mandatory)]
    [string]$SkillName,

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

if (-not (Test-Path $TargetRepoPath)) {
    throw "Target repo path not found: $TargetRepoPath"
}

# Resolve which destination roots to write to.
$destRoots = switch ($Agent) {
    'copilot' { @('.github/skills') }
    'claude'  { @('.claude/skills') }
    'neutral' { @('.agents/skills') }
    'all'     { @('.github/skills', '.claude/skills', '.agents/skills') }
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
    $skillRoot = Join-Path $TargetRepoPath (Join-Path $root $SkillName)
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
Write-Host "Commit the new files in the target repo to make the skill available to agents." -ForegroundColor Yellow

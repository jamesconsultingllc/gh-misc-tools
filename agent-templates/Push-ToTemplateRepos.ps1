<#
.SYNOPSIS
    Pushes updated template files from _shared + local copies to the 3 GitHub template repos.

.DESCRIPTION
    After editing _shared/AGENTS.md and running Sync-SharedAgents.ps1:
    1. Clones each template repo to a temp directory
    2. Replaces the AGENTS.md / src/AGENTS.md files with the local copies
    3. Commits and pushes if there are changes

    Requires: gh CLI authenticated, git configured.

.PARAMETER Org
    GitHub org or user. Defaults to jamesconsultingllc.

.PARAMETER DryRun
    Show what would change without pushing.

.EXAMPLE
    .\Push-ToTemplateRepos.ps1
    .\Push-ToTemplateRepos.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [string]$Org = "jamesconsultingllc",
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

$templates = @(
    @{ Repo = "template-client";  LocalDir = "client" }
    @{ Repo = "template-server";  LocalDir = "server" }
    @{ Repo = "template-library"; LocalDir = "library" }
)

# Resolve local source directories — support both flat (e:\templates\client)
# and misc-tools layout (agent-templates\client or just client\ alongside script)
function Resolve-LocalDir($name) {
    # Check sibling to script (misc-tools/agent-templates/client)
    $candidate = Join-Path $scriptDir $name
    if (Test-Path (Join-Path $candidate "src" "AGENTS.md")) { return $candidate }

    # Check e:\templates layout
    $candidate = "e:\templates\$name"
    if (Test-Path (Join-Path $candidate "src" "AGENTS.md")) { return $candidate }

    Write-Error "Cannot find local directory for template '$name'. Looked in $scriptDir\$name and e:\templates\$name"
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) "agent-template-push"
if (Test-Path $tmpRoot) { Remove-Item -Recurse -Force $tmpRoot }
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

$results = @()

foreach ($t in $templates) {
    $localDir = Resolve-LocalDir $t.LocalDir
    $repoUrl = "https://github.com/$Org/$($t.Repo).git"
    $cloneDir = Join-Path $tmpRoot $t.Repo

    Write-Host "`n--- $($t.Repo) ---" -ForegroundColor Yellow

    # Clone
    git clone --depth 1 $repoUrl $cloneDir 2>&1 | Out-Null
    Set-Location $cloneDir

    # Copy files
    Copy-Item (Join-Path $localDir "AGENTS.md") . -Force
    Copy-Item (Join-Path $localDir "CLAUDE.md") . -Force

    $srcDir = Join-Path . "src"
    if (-not (Test-Path $srcDir)) { New-Item -ItemType Directory -Path $srcDir -Force | Out-Null }
    Copy-Item (Join-Path $localDir "src" "AGENTS.md") $srcDir -Force

    $ghDir = Join-Path . ".github"
    if (-not (Test-Path $ghDir)) { New-Item -ItemType Directory -Path $ghDir -Force | Out-Null }
    Copy-Item (Join-Path $localDir ".github" "copilot-instructions.md") $ghDir -Force

    # Check for changes
    $changes = git diff --stat
    $untracked = git ls-files --others --exclude-standard

    if (-not $changes -and -not $untracked) {
        Write-Host "  No changes" -ForegroundColor DarkGray
        $results += [PSCustomObject]@{ Repo = $t.Repo; Status = "No changes" }
        continue
    }

    Write-Host "  Changes detected:" -ForegroundColor Green
    git diff --stat
    if ($untracked) { Write-Host "  New files: $untracked" }

    if ($DryRun) {
        Write-Host "  [DRY RUN] Would push" -ForegroundColor Cyan
        $results += [PSCustomObject]@{ Repo = $t.Repo; Status = "Would push (dry run)" }
    }
    else {
        git add -A
        git commit -m "Update agent instruction files"
        git push 2>&1
        Write-Host "  Pushed" -ForegroundColor Green
        $results += [PSCustomObject]@{ Repo = $t.Repo; Status = "Pushed" }
    }
}

Write-Host "`n--- Summary ---" -ForegroundColor Cyan
$results | Format-Table -AutoSize

# Cleanup
Set-Location $scriptDir
Remove-Item -Recurse -Force $tmpRoot -ErrorAction SilentlyContinue

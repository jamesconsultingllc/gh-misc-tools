<#
.SYNOPSIS
    Pushes _shared/AGENTS.md to the root AGENTS.md of all three template repos on GitHub.

.DESCRIPTION
    After editing _shared/AGENTS.md locally, run this script to push the updated shared
    rules directly to template-client, template-server, and template-library repos via
    the GitHub API (gh CLI). No local clones needed.

    Requires: gh CLI installed and authenticated with push access to the org.

.PARAMETER Org
    GitHub org or user. Defaults to jamesconsultingllc.

.PARAMETER DryRun
    Show what would change without pushing.

.EXAMPLE
    .\Sync-SharedAgents.ps1
    .\Sync-SharedAgents.ps1 -DryRun
    .\Sync-SharedAgents.ps1 -Org myorg
#>
[CmdletBinding()]
param(
    [string]$Org = "jamesconsultingllc",
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$source = Join-Path $scriptDir "_shared" "AGENTS.md"

if (-not (Test-Path $source)) {
    Write-Error "Source not found: $source"
    return
}

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Error "gh CLI is required. Install from https://cli.github.com/"
    return
}

$repos = @("template-client", "template-server", "template-library")
$localContent = Get-Content $source -Raw
$localBytes = [System.Text.Encoding]::UTF8.GetBytes($localContent)
$localBase64 = [Convert]::ToBase64String($localBytes)

$results = @()

foreach ($repo in $repos) {
    Write-Host "`n--- $repo ---" -ForegroundColor Yellow

    # Get the current file's SHA (required for updates)
    try {
        $existing = gh api "repos/$Org/$repo/contents/AGENTS.md" | ConvertFrom-Json
        $remoteSha = $existing.sha
        $remoteContent = [System.Text.Encoding]::UTF8.GetString(
            [Convert]::FromBase64String($existing.content.Replace("`n", ""))
        )
    }
    catch {
        $remoteSha = $null
        $remoteContent = $null
    }

    # Compare content
    if ($remoteContent -and ($remoteContent.TrimEnd() -eq $localContent.TrimEnd())) {
        Write-Host "  No changes" -ForegroundColor DarkGray
        $results += [PSCustomObject]@{ Repo = $repo; Status = "No changes" }
        continue
    }

    if ($DryRun) {
        if ($remoteSha) {
            Write-Host "  [DRY RUN] Would update AGENTS.md" -ForegroundColor Cyan
        }
        else {
            Write-Host "  [DRY RUN] Would create AGENTS.md" -ForegroundColor Cyan
        }
        $results += [PSCustomObject]@{ Repo = $repo; Status = "Would push (dry run)" }
        continue
    }

    # Build the request body
    $body = @{
        message = "Update shared AGENTS.md from gh-misc-tools"
        content = $localBase64
    }
    if ($remoteSha) {
        $body.sha = $remoteSha
    }

    $bodyJson = $body | ConvertTo-Json -Compress

    try {
        $bodyJson | gh api "repos/$Org/$repo/contents/AGENTS.md" -X PUT --input - | Out-Null
        Write-Host "  Pushed AGENTS.md" -ForegroundColor Green
        $results += [PSCustomObject]@{ Repo = $repo; Status = "Pushed" }
    }
    catch {
        Write-Host "  FAILED: $_" -ForegroundColor Red
        $results += [PSCustomObject]@{ Repo = $repo; Status = "Failed" }
    }
}

Write-Host "`n--- Summary ---" -ForegroundColor Cyan
$results | Format-Table -AutoSize

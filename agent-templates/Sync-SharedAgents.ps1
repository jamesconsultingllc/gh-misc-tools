<#
.SYNOPSIS
    Syncs _shared/AGENTS.md to all three template roots.

.DESCRIPTION
    After editing _shared/AGENTS.md, run this script to propagate
    the shared content to client/AGENTS.md, server/AGENTS.md, and library/AGENTS.md.
    This keeps the single-source-of-truth pattern intact.

.EXAMPLE
    .\Sync-SharedAgents.ps1
#>
$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$source = Join-Path $scriptDir "_shared" "AGENTS.md"

if (-not (Test-Path $source)) {
    Write-Error "Source not found: $source"
    return
}

$targets = @("client", "server", "library")

foreach ($t in $targets) {
    $dest = Join-Path $scriptDir $t "AGENTS.md"
    Copy-Item -Path $source -Destination $dest -Force
    Write-Host "  Synced: $t\AGENTS.md" -ForegroundColor Green
}

Write-Host ""
Write-Host "Shared AGENTS.md synced to all templates." -ForegroundColor Cyan

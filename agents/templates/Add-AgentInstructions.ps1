<#
.SYNOPSIS
    Adds AGENTS.md, CLAUDE.md, and .github/copilot-instructions.md to an existing repository.

.DESCRIPTION
    Copies the shared AGENTS.md (root-level rules) and the stack-specific src/AGENTS.md
    into a target repo, plus pointer files for Claude and Copilot Chat auto-discovery.
    Use this when a repo was NOT created from the GitHub template.

.PARAMETER TargetRepo
    Path to the target repository root.

.PARAMETER Template
    Which template to apply: client, server, or library.

.PARAMETER Force
    Overwrite existing files without prompting.

.EXAMPLE
    .\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client
    .\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-api -Template server -Force
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path $_ -PathType Container })]
    [string]$TargetRepo,

    [Parameter(Mandatory)]
    [ValidateSet("client", "server", "library")]
    [string]$Template,

    [switch]$Force
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$templateDir = Join-Path $scriptDir $Template
$sharedDir = Join-Path $scriptDir "_shared"

if (-not (Test-Path $templateDir)) {
    Write-Error "Template directory not found: $templateDir"
    return
}

# Files to copy: source -> destination (relative to repo root)
$filesToCopy = @(
    @{ Source = (Join-Path $sharedDir "AGENTS.md");                        Dest = "AGENTS.md" }
    @{ Source = (Join-Path $templateDir "src" "AGENTS.md");                Dest = (Join-Path "src" "AGENTS.md") }
    @{ Source = (Join-Path $templateDir "CLAUDE.md");                      Dest = "CLAUDE.md" }
    @{ Source = (Join-Path $templateDir ".github" "copilot-instructions.md"); Dest = (Join-Path ".github" "copilot-instructions.md") }
)

$copied = 0
$skipped = 0

foreach ($file in $filesToCopy) {
    $destPath = Join-Path $TargetRepo $file.Dest
    $destDir = Split-Path -Parent $destPath

    if (-not (Test-Path $destDir)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    if ((Test-Path $destPath) -and -not $Force) {
        Write-Warning "Exists (skipped): $($file.Dest) — use -Force to overwrite"
        $skipped++
        continue
    }

    Copy-Item -Path $file.Source -Destination $destPath -Force
    Write-Host "  Copied: $($file.Dest)" -ForegroundColor Green
    $copied++
}

Write-Host ""
Write-Host "Done! $copied file(s) copied, $skipped skipped." -ForegroundColor Cyan
Write-Host ""
Write-Host "Files added to '$TargetRepo':" -ForegroundColor Yellow
Write-Host "  AGENTS.md              — Shared rules (all AI tools auto-discover)"
Write-Host "  src/AGENTS.md          — $Template-specific rules"
Write-Host "  CLAUDE.md              — Pointer for Claude Code / Claude in VS Code"
Write-Host "  .github/copilot-instructions.md — Pointer for Copilot Chat"

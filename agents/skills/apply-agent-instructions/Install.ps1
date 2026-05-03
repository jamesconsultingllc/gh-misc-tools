<#
.SYNOPSIS
    Wrapper that installs the 'apply-agent-instructions' skill via Deploy-Skill.ps1.

.DESCRIPTION
    Forwards all bound parameters to ../Deploy-Skill.ps1 with -SkillName
    pre-filled. Omitting -TargetRepoPath installs globally under
    ~/.copilot/skills, ~/.claude/skills, ~/.agents/skills.

.EXAMPLE
    ./Install.ps1                              # global install
    ./Install.ps1 -Agent copilot               # global, copilot only
    ./Install.ps1 -TargetRepoPath E:\myrepo    # repo-local install
#>
[CmdletBinding()]
param(
    [string]$TargetRepoPath,
    [ValidateSet('copilot', 'claude', 'neutral', 'all')]
    [string]$Agent,
    [string]$SourceOwner,
    [string]$SourceRepo,
    [string]$Ref
)

$ErrorActionPreference = 'Stop'
$deploy = Join-Path $PSScriptRoot '..' 'Deploy-Skill.ps1'
if (-not (Test-Path -LiteralPath $deploy -PathType Leaf)) {
    throw "Deploy-Skill.ps1 not found at $deploy. This wrapper must be run from the misc-tools repo checkout (agents/skills/apply-agent-instructions/Install.ps1), not from a deployed skill location. To install from elsewhere, clone https://github.com/jamesconsultingllc/misc-tools and run agents/skills/Deploy-Skill.ps1 -SkillName apply-agent-instructions."
}
& $deploy -SkillName 'apply-agent-instructions' @PSBoundParameters

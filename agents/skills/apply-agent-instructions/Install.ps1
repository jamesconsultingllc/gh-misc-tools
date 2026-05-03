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
& $deploy -SkillName 'apply-agent-instructions' @PSBoundParameters

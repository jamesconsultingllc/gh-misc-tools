# Agent Templates & Skills

Scripts, shared content, and an AI agent skill for managing agent instruction templates.

## Repos

| Repo | Purpose | Template? |
|------|---------|-----------|
| [`gh-misc-tools`](https://github.com/jamesconsultingllc/gh-misc-tools) | This repo — gh CLI extension, scripts, shared master, skills | No |
| [`template-client`](https://github.com/jamesconsultingllc/template-client) | TypeScript / React / MSAL | Yes |
| [`template-server`](https://github.com/jamesconsultingllc/template-server) | C# / .NET / Azure Functions | Yes |
| [`template-library`](https://github.com/jamesconsultingllc/template-library) | C# / NuGet class library | Yes |

## File Structure (in each template repo)

```
AGENTS.md                          ← Shared rules (auto-discovered by Copilot agent, Codex, Jules, etc.)
CLAUDE.md                          ← Pointer → AGENTS.md (auto-discovered by Claude)
.github/copilot-instructions.md   ← Pointer → AGENTS.md (auto-discovered by Copilot Chat)
src/AGENTS.md                      ← Stack-specific rules (closest file wins)
```

## This Repo Structure

```
gh-misc-tools/
└── agents/
    ├── templates/
    │   ├── _shared/AGENTS.md          # Master shared instructions (single source of truth)
    │   ├── library-nuget/             # GH Actions workflows for .NET library publishing
    │   │   ├── .github/workflows/     #   ci.yml + publish.yml (NuGet Trusted Publishing + Trusted Signing OIDC)
    │   │   └── README.md              #   Setup guide for the workflows
    │   ├── Add-AgentInstructions.ps1  # Pull template from GitHub into a target repo
    │   ├── Sync-SharedAgents.ps1      # Push _shared/AGENTS.md to all 3 template repos
    │   └── README.md                  # This file
    └── skills/
        ├── Deploy-Skill.ps1           # Skill deployer (invoked by `gh misc-tools deploy-skill`)
        ├── apply-agent-instructions/  # Agent skill for intelligent merge
        │   ├── SKILL.md
        │   └── references/
        │       └── architecture.md
        └── iterate-pr-review/          # PR review iteration skill
            └── SKILL.md

Also at the repo root:
  gh-misc-tools                       # gh CLI extension entry point
                                       # (gh extension install jamesconsultingllc/gh-misc-tools)
```

## Creating a New Repo from a Template

### GitHub UI

Go to the template repo → **Use this template** → **Create a new repository**.

### CLI

```powershell
gh repo create jamesconsultingllc/my-new-app --template jamesconsultingllc/template-client --private --clone
gh repo create jamesconsultingllc/my-new-api --template jamesconsultingllc/template-server --private --clone
gh repo create jamesconsultingllc/my-new-lib --template jamesconsultingllc/template-library --private --clone
```

## Adding Instructions to an Existing Repo

### Option A: Agent Skill (recommended — intelligent merge)

Install the gh extension once, then deploy skills with one command:

> **Note:** the `gh misc-tools` dispatcher is a Bash script. On **Windows**,
> run it from **WSL** or **Git Bash**. For a Windows-native flow, clone
> this repo and run `pwsh -File agents/skills/Deploy-Skill.ps1 -SkillName <name>`
> directly.

```bash
gh extension install jamesconsultingllc/gh-misc-tools

# Global per-user install (default)
gh misc-tools deploy-skill apply-agent-instructions

# Repo-local install
gh misc-tools deploy-skill apply-agent-instructions -TargetRepoPath ~/repos/my-app

# Scope to one agent convention
gh misc-tools deploy-skill apply-agent-instructions -Agent copilot

# Update the extension when new skills land
gh extension upgrade gh-misc-tools
```

Writes to `.github/skills/`, `.claude/skills/`, and `.agents/skills/` by
default when `-TargetRepoPath` is supplied; otherwise installs globally
under `~/.copilot/skills/`, `~/.claude/skills/`, `~/.agents/skills/`.

Then in your agent chat:

> Apply agent instructions to this repo

The agent will auto-detect the stack, pull the latest template from GitHub,
compare section-by-section against any existing AGENTS.md, and show you a merge
plan before making changes. Repo-specific customizations are always preserved.

### Option B: PowerShell Script (fresh install / overwrite)

For repos with no existing AGENTS.md, or when you want a clean reset:

```powershell
cd agents\templates
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-api -Template server
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-lib -Template library

# Overwrite existing files
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client -Force
```

The script downloads files directly from the template repos on GitHub via `gh api`.
No local template copies needed — clone `jamesconsultingllc/gh-misc-tools` and run the script from `agents/templates/`. (The `gh misc-tools` extension exposes skill deployment commands, not these PowerShell template scripts, so cloning is the right path for this flow.)

## Updating Shared Rules

When you need to change the shared content that applies to all templates:

```powershell
cd agents\templates

# 1. Edit the master copy
notepad _shared\AGENTS.md

# 2. Push to all 3 GitHub template repos
.\Sync-SharedAgents.ps1

# Dry run first to see what would change
.\Sync-SharedAgents.ps1 -DryRun
```

## Updating Stack-Specific Rules

Edit the `src/AGENTS.md` in the corresponding template repo directly:

```powershell
gh repo clone jamesconsultingllc/template-client
cd template-client
notepad src\AGENTS.md
git add -A && git commit -m "Update client instructions" && git push
```

## Updating Repos Already Created from Templates

Template repos are snapshots — downstream repos don't auto-update.

- **With the skill** (preserves local changes): Ask the agent to "apply agent instructions"
- **With the script** (clean overwrite): `.\Add-AgentInstructions.ps1 -TargetRepo ... -Template ... -Force`

## Scripts & Skills

| Item | Purpose |
|------|---------|
| `Add-AgentInstructions.ps1` | Download template files from GitHub into a target repo |
| `Sync-SharedAgents.ps1` | Push `_shared/AGENTS.md` to all 3 template repos via GitHub API |
| `gh-misc-tools` | gh CLI extension entry point (`gh misc-tools deploy-skill <name>`) — install via `gh extension install jamesconsultingllc/gh-misc-tools` |
| `Deploy-Skill.ps1` | Underlying skill deployer (invoked by the gh extension; can also be run directly from a checkout) |
| `apply-agent-instructions` skill | Agent-driven intelligent merge (detects stack, compares sections, preserves custom content) |

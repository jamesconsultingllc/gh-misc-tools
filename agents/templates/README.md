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
    │   ├── Sync-SharedAgents.ps1      # Diff _shared/AGENTS.md against the 3 template repos; -Apply opens PRs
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

### Option B: PowerShell script (fresh install, or replace with backups)

For repos with no agent instruction files yet, or when you want the template
version of each file:

```powershell
cd agents\templates

# See the plan and any differences first. Nothing is written.
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client -WhatIf

.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-api -Template server
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-lib -Template library

# Pin the source to a commit you reviewed
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client -Ref <commit-sha>

# Replace files that differ. Each one is backed up first.
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client -Replace
```

What the script does:

1. Resolves one commit of `template-<Template>` (the default branch, or
   `-Ref`) and prints it.
2. Downloads four files from that commit with `gh api`: `AGENTS.md`,
   `src/AGENTS.md`, `CLAUDE.md` and `.github/copilot-instructions.md`.
   If any download fails, or a file is empty, it stops. Nothing is written.
3. Checks each destination. It refuses links, and folders where a file
   should be. It checks them again after you confirm, and again right before
   each folder it creates, each backup, each write and each rollback step, so
   a folder that is swapped for a link while it waits is never written
   through. You may start in a linked repository folder: the script works
   on the real folder it points to, and stops if that folder is later gone
   or replaced by a link.
4. Creates missing files and leaves matching files alone. If a file exists
   and differs, it shows the differences and stops without writing anything
   (exit code 2). Rerun with `-Replace` (alias `-Force`) to replace those
   files. Each one is first copied to `<name>.bak-<UTC time>`. A missing file
   that appears before the script writes it is left alone, and the run fails.
5. If a write fails, it undoes the files it already wrote (exit code 1). If
   it cannot undo something, such as a temporary file or a folder it created,
   it names it and does not report a full rollback.
6. Reports only what it actually created or replaced.

The script does not merge sections and does not copy `tests/` instruction
files. Use the skill (Option A) to merge.

Clone `jamesconsultingllc/gh-misc-tools` and run the script from
`agents/templates/`. The `gh misc-tools` extension only deploys skills. It
does not run these template scripts. The script needs the GitHub CLI (`gh`)
with read access to the template repository. Git is used to show
differences.

## Updating Shared Rules

When you need to change the shared content that applies to all templates:

```powershell
cd agents\templates

# 1. Edit the master copy, and get it reviewed and merged here first
notepad _shared\AGENTS.md

# 2. Show what would change in each template repo. Read-only.
.\Sync-SharedAgents.ps1

# 3. Open one pull request per template repo that needs a change
.\Sync-SharedAgents.ps1 -Apply
```

The sync never writes to a default branch. Without `-Apply` it only reads
and shows differences. With `-Apply`, for each repo that needs a change, it
creates a branch named `chore/sync-shared-agents-<hash>`, commits the new
`AGENTS.md` there, reads the file back to check it, and opens a pull request.
If a step after the branch is created fails, the summary names the branch.
Delete it, or open the pull request by hand, before you run again.
Review and merge each pull request through that repo's normal gates.

How it merges:

- Text before the first `##` heading, and every shared `##` section, are
  replaced with the text from `_shared/AGENTS.md`. This happens only when
  the target's text matches the current or a past committed version of the
  shared file.
- Any other text there is a local edit. The script stops for that repo,
  shows the edit and writes nothing. Move repo-only text into its own `##`
  section in that repo, or add it to the shared file, then run again.
- `##` sections that exist only in the target repo are kept, after the
  shared section they followed.
- A section that the shared file used to have, and that still matches a past
  version, is removed.
- It stops for a repo, without writing, when a heading repeats, when a
  heading matches a shared heading except for letter case, or when a code
  block is never closed.
- It stops before contacting GitHub when `_shared/AGENTS.md` is missing,
  empty or only whitespace, repeats a heading, or has a code block that is
  never closed.
- Content is compared exactly. A change in letter case only is a change.
  Line-ending differences (CRLF or LF) are not.
- A file that GitHub confirms is missing (the repo is readable, the file
  returns 404) is proposed as new. Any other read error is a failure.

Past versions come from the git history of `_shared/AGENTS.md`, so run the
script from a full clone. Without history, any shared text that differs
from the current copy counts as a local edit.

The script exits with code 1 if any repo fails or stops, and with code 2 if
`-Apply` and `-DryRun` are used together. `-DryRun` still works, but it is
no longer needed: showing differences is the default.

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
- **With the script** (replaces whole files, with backups): `.\Add-AgentInstructions.ps1 -TargetRepo ... -Template ... -Replace`. Run it with `-WhatIf` first to see the differences.

## Scripts & Skills

| Item | Purpose |
|------|---------|
| `Add-AgentInstructions.ps1` | Install the four agent instruction files from one commit of a template repo into a target repo |
| `Sync-SharedAgents.ps1` | Show how `_shared/AGENTS.md` differs from each template repo's root `AGENTS.md`; with `-Apply`, open a pull request per repo |
| `gh-misc-tools` | gh CLI extension entry point (`gh misc-tools deploy-skill <name>`) — install via `gh extension install jamesconsultingllc/gh-misc-tools` |
| `Deploy-Skill.ps1` | Underlying skill deployer (invoked by the gh extension; can also be run directly from a checkout) |
| `apply-agent-instructions` skill | Agent-driven intelligent merge (detects stack, compares sections, preserves custom content) |

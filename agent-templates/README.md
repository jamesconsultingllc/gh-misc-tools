# Agent Templates

Management scripts and shared content for the AI agent instruction templates.

## Repos

| Repo | Purpose | Template? |
|------|---------|-----------|
| [`misc-tools`](https://github.com/jamesconsultingllc/misc-tools) | This repo — scripts + shared master | No |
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

For repos not created from a template:

```powershell
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-api -Template server
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-lib -Template library

# Overwrite existing files
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\my-app -Template client -Force
```

## Updating Shared Rules

When you need to change the shared content that applies to all templates:

```powershell
# 1. Edit the master copy
notepad _shared\AGENTS.md

# 2. Sync to local template folders (updates client/, server/, library/ roots)
.\Sync-SharedAgents.ps1

# 3. Push changes to all 3 GitHub template repos
.\Push-ToTemplateRepos.ps1

# Dry run first to see what would change
.\Push-ToTemplateRepos.ps1 -DryRun
```

## Updating Stack-Specific Rules

To change only client/server/library-specific content, edit the `src/AGENTS.md` in the
corresponding template repo directly, or edit locally and push:

```powershell
# Edit directly in the template repo
gh repo clone jamesconsultingllc/template-client
cd template-client
notepad src\AGENTS.md
git add -A && git commit -m "Update client instructions" && git push
```

## Updating Repos Already Created from Templates

Template repos are snapshots — downstream repos don't auto-update. Re-apply with:

```powershell
.\Add-AgentInstructions.ps1 -TargetRepo C:\repos\existing-app -Template client -Force
```

## Scripts

| Script | Purpose |
|--------|---------|
| `Add-AgentInstructions.ps1` | Bootstrap an existing repo with agent instruction files |
| `Sync-SharedAgents.ps1` | Copy `_shared/AGENTS.md` → all 3 template root `AGENTS.md` |
| `Push-ToTemplateRepos.ps1` | Push local template files to the 3 GitHub template repos |

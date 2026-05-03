# gh-misc-tools

[gh CLI](https://cli.github.com/) extension for jamesconsultingllc utilities.

## Install

```bash
gh extension install jamesconsultingllc/gh-misc-tools
```

Requires [PowerShell 7+](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
on PATH (the underlying skill deployer is `pwsh`-based).

The `gh misc-tools` dispatcher itself is a Bash script, so on **Windows**
you'll need a Bash environment such as **WSL** or **Git Bash** for
`gh misc-tools ...` to run. macOS and Linux ship with Bash by default.

## Usage

```bash
# Show subcommands
gh misc-tools help

# List available skills
gh misc-tools list

# Install a specific skill globally
gh misc-tools deploy-skill iterate-pr-review
gh misc-tools deploy-skill apply-agent-instructions

# Install everything in one shot
gh misc-tools deploy-all
gh misc-tools deploy-all -Agent copilot

# Install into a specific repo (.github/skills, .claude/skills, .agents/skills)
gh misc-tools deploy-skill apply-agent-instructions -TargetRepoPath ~/repos/my-app

# Update when new skills land
gh extension upgrade gh-misc-tools
```

## Subcommands

| Subcommand | Purpose |
|------------|---------|
| `list` | Print available skill names |
| `deploy-skill <SkillName> [args...]` | Install one skill |
| `deploy-all [args...]` | Install every skill (forwards extra flags to each) |
| `help` | Show usage |

### `deploy-skill` / `deploy-all` flags

Forwarded through to `agents/skills/Deploy-Skill.ps1`:

| Flag | Purpose |
|------|---------|
| `-TargetRepoPath <path>` | Install into a specific repo instead of globally |
| `-Agent copilot\|claude\|neutral\|all` | Scope to one agent convention (default: `all`) |
| `-SourceOwner <owner>` | Override source GitHub owner (default: `jamesconsultingllc`) |
| `-SourceRepo <repo>` | Override source repo (default: `gh-misc-tools`) |
| `-Ref <branch\|tag\|sha>` | Pin to a specific git ref (default: `main`) |

## Available Skills

| Skill | Description |
|-------|-------------|
| `iterate-pr-review` | Drive a PR through the Copilot review loop until clean |
| `apply-agent-instructions` | Intelligent AGENTS.md merge that preserves repo-specific edits |

See [`agents/skills/`](agents/skills/) for SKILL.md sources and
[`agents/templates/README.md`](agents/templates/README.md) for the template
repo workflow that ties everything together.

## License

MIT

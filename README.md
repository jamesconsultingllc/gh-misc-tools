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
| `iterate-pr-review` | Drive a PR through the Copilot review loop until a review of the exact head is clean |
| `iterate-plan-review` | Drive a design plan through an independent review loop until it is ready to implement |
| `apply-agent-instructions` | Intelligent AGENTS.md merge that preserves repo-specific edits |

See [`agents/skills/`](agents/skills/) for SKILL.md sources and
[`agents/templates/README.md`](agents/templates/README.md) for the template
repo workflow that ties everything together.

## Tests

This repo is a CLI, so its Definition of Done needs integration and
end-to-end tests (see the shared `AGENTS.md`). CI runs the suites below on
every pull request ([`.github/workflows/tests.yml`](.github/workflows/tests.yml)).
They replace `gh`, `pwsh` and the network with stubs:

```bash
# PowerShell scripts (Pester 6)
pwsh -NoProfile -Command "Invoke-Pester -Path tests -Output Detailed"

# The gh misc-tools dispatcher, with pwsh replaced by a stub (needs Bash)
bash tests/gh-misc-tools.test.sh

# The version-file back-merge in the shared AGENTS.md, in throwaway
# repositories (needs Bash, git and jq)
bash tests/back-merge-version.test.sh

# The iterate-pr-review clearance check, with gh replaced by a stub
# (needs Bash and jq)
bash tests/iterate-pr-review.test.sh

# The commit and push steps of the same skill
bash tests/iterate-pr-review-push.test.sh

# Template files are read only at a known commit
bash tests/apply-agent-instructions.test.sh
```

These are integration tests. An end-to-end run (install the extension, then
deploy a skill from GitHub into a scratch folder) is not automated yet; run
it by hand and record the result until it is. Work is Done only when the
needed suites pass on the final commit. A skipped, cancelled or missing run
is not a pass.

## License

MIT. See [LICENSE](LICENSE).

# gh-misc-tools

[gh CLI](https://cli.github.com/) extension for jamesconsultingllc utilities.

## Install

```bash
gh extension install jamesconsultingllc/gh-misc-tools
```

Requires [PowerShell 7.2 or later](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
on PATH as `pwsh` (the underlying skill deployer is PowerShell-based). On an
older version the deployer stops with a message and exit code `1`.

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
| `-TargetRepoPath <path>` | Install into a specific repo instead of per user. A blank value is an error; leave the flag out for a per-user install |
| `-Agent copilot\|claude\|neutral\|all` | Scope to one agent convention (default: `all`) |
| `-SourceOwner <owner>` | Override source GitHub owner (default: `jamesconsultingllc`) |
| `-SourceRepo <repo>` | Override source repo (default: `gh-misc-tools`) |
| `-Ref <branch\|tag\|sha>` | Pin to a specific git ref (default: `main`) |

### How an install works

1. `-Ref` is resolved to one commit. Every file comes from that commit.
2. The skill's file list is read in one call. Any unsafe path, link or
   submodule stops the install.
3. Every file is downloaded and checked against its size and git hash.
4. The complete skill is written next to each install folder, then swapped
   in. Files that were removed upstream are removed. On macOS and Linux,
   files git records as executable get the executable bit, and a changed
   bit counts as a change. An install folder that appears, or whose files
   change, after the plan was made is left alone, and so is one that
   replaces this install's copy before a rollback. If any step fails,
   every folder is put back as it was, and anything that cannot be put
   back is named in the error.

A repository install refuses to write through links. You may pass a linked
repository folder: the install uses the real folder it points to.
Per-user folders may be links; two that are one folder through a link (such
as `~/.claude/skills` linked to `~/.agents/skills`) get one install. Right
before it writes, swaps, rolls back or removes a previous copy, the install
checks that each install folder still leads where it did when the plan was
made, and stops if a folder on that path is gone, has become a link, or is
a link that now points elsewhere. PowerShell cannot hold a folder open, so
a folder swapped for a link or replaced between a check and the write
right after it is not caught.

Exit codes: `0` installed or already up to date, `1` failed (nothing
changed, unless the error names something it could not put back), `2`
invalid arguments, with nothing read or written. A parameter given with no
value is rejected by PowerShell before the install starts, and exits with
`1`. `deploy-all` stops at the first skill that fails.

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

# Agent Instructions

> **Universal directives for all AI agents working in this repository.**
> Stack-specific rules live in [src/AGENTS.md](src/AGENTS.md) — closest file wins per the [AGENTS.md spec](https://agents.md/).

## Variables

| Variable | Description | Example (Windows) | Example (macOS/Linux) |
|----------|-------------|--------------------|-----------------------|
| `${REPOS_ROOT}` | Root directory where tools/repos are cloned | `E:\tools` | `~/tools` |

> **Setup**: Set the `REPOS_ROOT` environment variable on your machine, or mentally substitute the correct path when reading these instructions.

---

## Organization Identity (jamesconsultingllc)

Constants used by every repo in this org. Reference these directly — never re-discover them.

| Identifier | Value |
|-----------|-------|
| **Entra (Azure AD) Tenant ID** | `a2bc6fb5-fba9-40b4-9ecc-2acf61cae876` |
| **Azure DevOps organization** | `jamesconsulting` (`https://dev.azure.com/jamesconsulting`) |
| **GitHub organization** | `jamesconsultingllc` |
| **SonarCloud organization** | `james-consulting-llc` |

The tenant ID is the same for ADO, Azure subscriptions, and federated credentials.
Use it for `az login --tenant`, `azure/login@v2` `tenant-id`, ADO REST `?api-version=...&tenant-id=...`, etc.

---

## GitHub Copilot Reviewer — Quick Reference

To request a Copilot review (or request it again after pushing fixes), use the GitHub CLI:

```bash
gh pr edit <PR> --add-reviewer @copilot
```

- `@copilot` is the name the GitHub CLI accepts for this request (see `gh pr edit --help`). It
  needs a recent `gh` and does not work on GitHub Enterprise Server.
- Reviews come back under a different login: `copilot-pull-request-reviewer` in GraphQL and
  `copilot-pull-request-reviewer[bot]` in REST. Filter on that login when you read reviews.
- Do **not** use REST `POST /pulls/N/requested_reviewers` — returns 422 "not a collaborator".
- Do **not** use the GraphQL `requestReviews` mutation with `copilotReview: true` — argument is not in the public schema.
- Requesting again after a push asks for a review of the new head commit.

Whether the hosted Copilot review is the gate depends on the repo's visibility. See
[Pull Request Review Workflow](#pull-request-review-workflow).

Full workflow lives in the [`iterate-pr-review`](https://github.com/jamesconsultingllc/gh-misc-tools/blob/main/agents/skills/iterate-pr-review/SKILL.md) skill.

---

## Vertical Slice Implementation

**Implement features as vertical slices — from the outermost interface to the datastore — not horizontal layers.**

When building a feature, complete the full stack for that feature before starting the next. The
outermost interface depends on the project: a UI for an app, an endpoint for an API, a command for
a CLI, or the public API of a library. A slice covers only the layers the project has:

```
UI Component → API Client / Hook → API Endpoint → Service Layer → Data Access → Database Schema
```

### Rules

1. **One feature at a time** — Finish the entire vertical before moving on
2. **Start from the outside in** — Define the user-facing contract (UI, API, CLI or library API shape) first, then work inward
3. **Tests at every layer** — Each slice includes tests for every layer it touches
4. **Commit per slice** — Each vertical slice ends in a deployable commit. Package updates go in their own commit before the feature's commits (see [Dependency Updates](#dependency-updates))
5. **No partial layers** — Never build "all the API endpoints" then "all the UI" — that's horizontal

### Workflow

```
1. Define the user story / acceptance criteria
2. Write BDD feature file (.feature) for the slice
3. Build the outermost interface (UI, endpoint, command or public API) against stubs
4. Build the service layer
5. Build data access + schema migration, if the project has them
6. Wire everything together
7. Run the suites the Definition of Done requires for this project type
8. Commit
```

---

## Workflow: Plan Before Coding

**STOP and PLAN before writing any code.**

1. **Understand the task** — Read the task/issue thoroughly
2. **Check the work item** — If the project tracks work in Azure DevOps or another tracker, read the work item description and acceptance criteria
3. **Check dependencies** — At the start of each feature, follow [Dependency Updates](#dependency-updates)
4. **Review existing code** — Understand the current implementation and patterns
5. **Plan the approach** — Outline what files need changes and why. Name the plan's security and accessibility impact
6. **Only then implement** — One vertical slice at a time

---

## Dependency Updates

**Every feature starts with the compatible package updates for the project it touches.**

1. **Check** for outdated packages and security advisories, including transitive dependencies.
   Examples: `dotnet list package --outdated`, `dotnet list package --vulnerable --include-transitive`,
   `npm outdated` and `npm audit` (or the `pnpm`/`yarn` equivalents).
2. **Update what is compatible.** Compatible means the new stable version supports the project's
   target frameworks, and the build and the full test suite pass without code changes. Do not move
   to a prerelease unless the project already uses one for that package.
3. **Review** the source, license and release notes of each update.
4. **Commit the updates on their own, first**, before the feature's commits, so they can be reviewed
   or reverted alone. Update the central version file and lock files together, and keep related
   packages on matching versions.
5. **Keep documented pins.** A version pinned for a documented reason stays pinned.
6. **Hold back** an update that needs code changes or fails the tests. Track it as its own work item.
7. **Report** in the pull request what was updated, and what was held back and why.

A security fix does not wait for a feature: apply it straight away.

---

## Session Management

These steps apply when the project keeps a session file. Skip them if it does not.

### Maintain a `session.md` File

If the project uses one, `session.md` (or `docs/session.md`) tracks:
- **Last completed task** — Work item ID, title, commit hash
- **Current task** — What's in progress
- **Next tasks** — What's queued up
- **Blockers** — Any issues preventing progress
- **Notes** — Important decisions or context

### When Starting Work

1. **Read `session.md`** to understand where we left off
2. **Read the work item** (if the project uses a tracker) for full context
3. **Update status** as you progress

### When Finishing a Task

1. **Update `session.md`** — Mark the task Done only when the [Definition of Done](#definition-of-done) is met. Record the commit hash and the test evidence. If a needed suite has not passed yet (for example, E2E that runs after merge), mark the task pending, not Done
2. **Say what comes next** — Report what finished, what is pending and what the next task is
3. **Keep going when asked to** — If the user asked you to work through a list or a backlog, continue with the next task without waiting. Stop only at an approval gate (publishing, merging, visual checks, or a decision that is the owner's) or when you are blocked
4. **Never silently finish** — The user should always know what comes next

---

## Development Methodology: BDD/TDD First

**NO CODE WITHOUT TESTS FIRST.** This is non-negotiable.

### Implementation Order

```
Write failing test → Write minimum code to pass → Refactor
```

1. **BDD**: Write Gherkin `.feature` files defining expected behavior BEFORE implementation
2. **TDD**: Write unit tests that fail BEFORE writing production code
3. **Red-Green-Refactor**: Fail first, pass minimally, then clean up
4. **No exceptions**: Even "simple" changes get tests first

### Test Coverage

- **90% minimum** code coverage for all new code
- Unit tests for ALL business logic
- Integration tests for ALL API endpoints, commands and service boundaries
- Security tests for EVERY endpoint
- Accessibility tests for EVERY UI component
- E2E tests for every user flow (at least the happy path per vertical slice)
- Which suites are required depends on the project type: see [Definition of Done](#definition-of-done)

---

## Definition of Done

Work is **Done** only when every test suite its project type needs ran on the final code and
passed. The final code is the exact commit that is merged or released. If the code changes after
a run, run the suites again.

| Project type | Integration tests | End-to-end (E2E) tests |
|---|---|---|
| Application or service with a user interface | Required | Required |
| Service or API without a user interface | Required | Required for each user flow it serves (a sequence of calls a client makes to finish a task) |
| Command-line tool (CLI) | Required | Required: run the real commands the way a user does |
| Library | Not required | Not required |
| Library that ships an API or a CLI | Required for that API or CLI | Required where that API or CLI has a user flow |

Unit tests are always required (see [Development Methodology](#development-methodology-bddtdd-first)).

### Evidence

For each required suite, record in the pull request or the work item:

- the exact command that ran it,
- the commit SHA it ran on, and
- the result (passed, failed and skipped counts, or a link to the CI run).

### What is not a pass

- A skipped, cancelled, failed or missing run.
- A run on an older commit than the final code.
- A suite that exists but was excluded (for example, `dotnet test` when E2E runs separately).

If a required suite cannot run yet (for example, E2E needs a deployed environment that exists only
after merge), the work stays **pending**. It becomes Done when that run passes on the merged
commit. Say so plainly; do not report it as Done.

---

## Security Requirements (OWASP)

All code must follow **OWASP WSTG v4.2** and address **OWASP Top 10:2025**. Also:

- Use the **OWASP Application Security Verification Standard (ASVS)** (5.0 at the time of writing)
  as the checklist of security requirements. Choose the verification level that fits the risk,
  and record it.
- APIs also address the **OWASP API Security Top 10**.
- Features that use LLMs or AI agents also address the **OWASP Top 10 for LLM Applications** and
  the **OWASP Top 10 for Agentic Applications**.

**References:**
- [OWASP Web Security Testing Guide v4.2](https://owasp.org/www-project-web-security-testing-guide/v42/)
- [OWASP Top 10:2025](https://owasp.org/Top10/2025/)
- [OWASP Application Security Verification Standard (ASVS)](https://asvs.owasp.org/)
- [OWASP API Security Top 10](https://owasp.org/API-Security/)
- [OWASP GenAI Security Project](https://genai.owasp.org/) (LLM and Agentic Top 10 lists)
- **OWASP Cheat Sheet Series** (local): `${REPOS_ROOT}/owasp-cheatsheets/cheatsheets/`
- **OWASP Cheat Sheet Series** (web): [cheatsheetseries.owasp.org](https://cheatsheetseries.owasp.org/)

### Least Privilege

Design for the least privilege from the start, for the software and for the people and agents
that build it:

- Code, services, tokens, CI jobs, containers and cloud identities get only the access they need,
  scoped as narrowly and for as short a time as possible.
- Prefer short-lived credentials (for example OIDC federation) over stored secrets. Keep secrets
  out of code, logs and generated script text.
- CI workflows declare `permissions:` and start read-only. Grant write access only in the job that
  needs it.
- AI agents get only the tools, paths and network access their task needs: read-only for analysis,
  write access only to their own worktree. No push, publish or secret access unless the task
  needs it.
- Fail closed: when a check cannot run, or its result is unknown, treat it as failed.

### OWASP Cheat Sheets (Consult Before Implementation)

**Local copies are available at `${REPOS_ROOT}/owasp-cheatsheets/cheatsheets/`** — use these for faster, offline access.

| Feature Area | Local Cheat Sheet File |
|--------------|------------------------|
| **Authentication** | `Authentication_Cheat_Sheet.md`, `Password_Storage_Cheat_Sheet.md`, `Session_Management_Cheat_Sheet.md`, `Multifactor_Authentication_Cheat_Sheet.md` |
| **Authorization** | `Authorization_Cheat_Sheet.md`, `Access_Control_Cheat_Sheet.md`, `Insecure_Direct_Object_Reference_Prevention_Cheat_Sheet.md` |
| **Input Validation** | `Input_Validation_Cheat_Sheet.md`, `Injection_Prevention_Cheat_Sheet.md` |
| **SQL/Database** | `SQL_Injection_Prevention_Cheat_Sheet.md`, `Query_Parameterization_Cheat_Sheet.md`, `Database_Security_Cheat_Sheet.md` |
| **XSS Prevention** | `Cross_Site_Scripting_Prevention_Cheat_Sheet.md`, `DOM_based_XSS_Prevention_Cheat_Sheet.md`, `DOM_Clobbering_Prevention_Cheat_Sheet.md` |
| **CSRF Protection** | `Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.md` |
| **API Security** | `REST_Security_Cheat_Sheet.md`, `GraphQL_Cheat_Sheet.md`, `Web_Service_Security_Cheat_Sheet.md` |
| **Cryptography** | `Cryptographic_Storage_Cheat_Sheet.md`, `Key_Management_Cheat_Sheet.md`, `Transport_Layer_Security_Cheat_Sheet.md` |
| **File Handling** | `File_Upload_Cheat_Sheet.md` |
| **Error Handling** | `Error_Handling_Cheat_Sheet.md` |
| **Logging** | `Logging_Cheat_Sheet.md`, `Logging_Vocabulary_Cheat_Sheet.md` |
| **HTTP Security** | `HTTP_Headers_Cheat_Sheet.md`, `HTTP_Strict_Transport_Security_Cheat_Sheet.md`, `Content_Security_Policy_Cheat_Sheet.md` |
| **Multi-Tenancy** | `Multi_Tenant_Security_Cheat_Sheet.md` |
| **Secrets** | `Secrets_Management_Cheat_Sheet.md` |
| **Microservices** | `Microservices_Security_Cheat_Sheet.md`, `Docker_Security_Cheat_Sheet.md`, `Kubernetes_Security_Cheat_Sheet.md` |
| **AI/LLM** | `AI_Agent_Security_Cheat_Sheet.md`, `LLM_Prompt_Injection_Prevention_Cheat_Sheet.md`, `Secure_AI_Model_Ops_Cheat_Sheet.md` |
| **CI/CD** | `CI_CD_Security_Cheat_Sheet.md`, `Software_Supply_Chain_Security_Cheat_Sheet.md` |
| **Cloud/IaC** | `Secure_Cloud_Architecture_Cheat_Sheet.md`, `Infrastructure_as_Code_Security_Cheat_Sheet.md`, `Serverless_FaaS_Security_Cheat_Sheet.md` |
| **Threat Modeling** | `Threat_Modeling_Cheat_Sheet.md`, `Attack_Surface_Analysis_Cheat_Sheet.md`, `Abuse_Case_Cheat_Sheet.md` |

### OWASP Top 10:2025 Compliance

| Rank | Vulnerability | Key Mitigations |
|------|---------------|-----------------|
| **A01** | Broken Access Control | Deny by default, verify ownership, log failures |
| **A02** | Security Misconfiguration | Security headers, remove unused features |
| **A03** | Software Supply Chain Failures | Verify packages, use lockfiles, audit deps |
| **A04** | Cryptographic Failures | AES-256, Argon2id, TLS 1.2+, no hardcoded secrets |
| **A05** | Injection | Parameterized queries, input validation |
| **A06** | Insecure Design | Threat modeling, secure design patterns |
| **A07** | Authentication Failures | MFA, rate limiting, secure sessions |
| **A08** | Software/Data Integrity | Verify signatures, validate serialized data |
| **A09** | Logging & Alerting Failures | Log security events, protect logs |
| **A10** | Mishandling Exceptions | No stack traces leaked, fail securely |

### Security Checklist (Pre-Merge)

- [ ] All endpoints verify resource ownership (no IDOR)
- [ ] Security headers configured, no debug info in prod
- [ ] Dependencies checked and updated per [Dependency Updates](#dependency-updates), lockfiles used
- [ ] Strong encryption, no hardcoded secrets
- [ ] Parameterized queries, no XSS
- [ ] Threat model reviewed for new features
- [ ] Auth has rate limiting, secure session config
- [ ] Serialized data validated, signatures verified
- [ ] Security events logged (auth failures, access denied)
- [ ] Exceptions handled securely, no stack traces leaked
- [ ] Least privilege: new tokens, identities, CI jobs and agents have only the access they need
- [ ] ASVS requirements for the chosen level checked; API and LLM/agentic Top 10 lists checked where they apply

---

## Accessibility Requirements

Every user interface meets **WCAG 2.2 level AA** at minimum. That covers web pages, desktop and
mobile apps, documents, images, logos and generated content.

### Automated Scan (Web Pages)

- Run Deque's axe-core, for example `@axe-core/playwright` in the E2E suite, with the tags
  `wcag2a`, `wcag2aa`, `wcag21a`, `wcag21aa` and `wcag22aa`.
- Any violation fails the check, whatever its impact level. Fix it, or record an approved
  exception with the reason.
- Report each violation with its rule ID, the element and the fix.
- A clean scan is not a pass on its own: automated tools find only part of the problems. The
  manual checks below are always required.

### Manual Checks (Every UI Change)

| Check | WCAG 2.2 |
|-------|----------|
| Everything works with the keyboard alone, in a logical focus order | 2.1.1, 2.4.3 |
| Focus is always visible and never hidden behind other content | 2.4.7, 2.4.11 |
| Controls have accessible names, roles and states; images have text alternatives | 4.1.2, 1.1.1 |
| Text contrast is at least 4.5:1, or 3:1 for large text | 1.4.3 |
| Controls, focus indicators and meaningful graphics have at least 3:1 contrast | 1.4.11 |
| Color is never the only way information is shown | 1.4.1 |
| Moving content can be paused, and animation respects the reduced-motion setting | 2.2.2, 2.3.3 |
| Content works at 200% zoom and reflows at 320 CSS px wide without scrolling in two directions | 1.4.4, 1.4.10 |
| Pointer targets are at least 24 by 24 CSS px, or have enough space around them | 2.5.8 |
| Anything done by dragging can also be done with a single pointer action | 2.5.7 |
| Help appears in the same place on every page | 3.2.6 |
| Users are not asked for the same information twice in one process | 3.3.7 |
| Sign-in needs no cognitive test (such as remembering or transcribing), or offers another way | 3.3.8 |

Reduced motion (2.3.3) is level AAA in WCAG. These rules require it anyway.

### Desktop and Mobile Apps

axe does not apply. Check by hand: accessible names (for example `AutomationProperties.Name` in
XAML frameworks, or accessibility labels on mobile), keyboard navigation and visible focus, and
contrast. Use the platform's inspector where one exists (for example Accessibility Insights for
Windows, or the accessibility inspectors in Xcode and Android Studio).

### Reporting

For every UI change, report which checks were automated, which were done by hand, and which could
not be done and why.

---

## Observability: Telemetry, Metrics & Logging

**Every application must be observable.** If you can't measure it, you can't fix it.

### Guiding Principles

1. **Instrument from day one** — Don't bolt on observability after launch
2. **Use OpenTelemetry (OTel)** — Prefer the vendor-neutral standard for traces, metrics, and logs
3. **Correlate everything** — Every log, metric, and trace must share a correlation/trace ID
4. **Structured over unstructured** — Always emit structured (key-value) logs, never free-text strings
5. **Low-cardinality metrics** — Labels must be bounded. Never use user IDs, request IDs, or URLs as metric labels

### Log Levels

| Level | When to use |
|-------|-------------|
| `Trace` | Ultra-verbose diagnostics — off in production |
| `Debug` | Developer-useful detail (cache hit/miss) — off in production by default |
| `Information` | Normal operations worth recording (request completed, job ran) |
| `Warning` | Unexpected but recoverable (retry, fallback, deprecated usage) |
| `Error` | Failure affecting the current operation but not the process |
| `Critical/Fatal` | Process-level failure, crash, unrecoverable state |

### What to Log

- Request start/end with duration
- Authentication and authorization outcomes (success and failure)
- External dependency calls (database, HTTP, queue) with duration and status
- Background job start/complete/fail
- Configuration changes at startup
- Feature flag evaluations

### What NEVER to Log

- Passwords, tokens, API keys, secrets
- Full credit card or SSN numbers
- PII unless explicitly consented and pseudonymized
- Request/response bodies in production (unless redacted)
- Health-check noise at `Information` level

### Distributed Tracing Rules

- Propagate trace context (`traceparent` / W3C Trace Context) across all service boundaries
- Create spans for every meaningful unit of work
- Add span attributes for domain-relevant data
- Record errors on spans — set status to `Error` and attach exception details
- Name spans clearly — `POST /api/orders`, `sql SELECT orders`

### Metrics Rules

- Use OTel instruments: Counter, Histogram, UpDownCounter, Gauge
- Name with dots following OTel semantic conventions
- Keep labels low-cardinality
- Capture **RED** metrics for services: Rate, Errors, Duration
- Capture **USE** metrics for resources: Utilization, Saturation, Errors

### Standard Metrics (Every Service)

| Metric | Type | Labels | Purpose |
|--------|------|--------|---------|
| `http.server.request.duration` | Histogram | `method`, `route`, `status_code` | Request latency |
| `http.server.active_requests` | UpDownCounter | `method`, `route` | Concurrency |
| `app.errors.total` | Counter | `type`, `operation` | Error rate |
| `db.client.operation.duration` | Histogram | `operation`, `collection` | DB latency |
| `app.queue.depth` | Gauge | `queue_name` | Queue backlog |
| `app.cache.hit_ratio` | Gauge | `cache_name` | Cache effectiveness |

### Health Checks

- Expose `/health` and `/ready` endpoints
- `/health` — Is the process alive?
- `/ready` — Can it serve traffic?
- Do not log health-check requests at `Information` level

### Alerting

| Severity | Meaning | Response |
|----------|---------|----------|
| **P1 / Critical** | Service down, data loss risk | Immediate page |
| **P2 / High** | Degraded for many users | Respond within 30 min |
| **P3 / Medium** | Degraded for some users | Respond within business hours |
| **P4 / Low** | Cosmetic or informational | Next sprint |

### Observability Checklist (Pre-Merge)

- [ ] Structured logging with correlation IDs on all new code paths
- [ ] No sensitive data in logs, traces, or metric labels
- [ ] Distributed tracing spans for external calls
- [ ] RED metrics for new endpoints/operations
- [ ] Health-check endpoints implemented and tested
- [ ] Log levels used correctly
- [ ] Alerts defined for critical failure paths with runbook links

---

## Code Documentation

- All public methods/classes: purpose, parameters, return values, exceptions
- Complex logic: inline comments for non-obvious algorithms
- Public APIs: request/response examples
- Configuration: all environment variables documented

---

## GitFlow Branching

**Start every branch from the latest remote integration branch.** Fetch first, then branch from
the remote tip (`origin/develop`), never from a stale local copy.

The integration branch is `develop` when the repo has one. A repo without `develop` uses its
default branch (often `main`) as the integration branch: branch from `origin/main`, open pull
requests back to it, and skip the back-merge steps below.

| Branch Type | Create From | Merge To (through a pull request) | Pattern |
|-------------|-------------|-----------------------------------|---------|
| `feature/*` | `origin/develop` | `develop` | `feature/descriptive-name` |
| `bugfix/*` | `origin/develop` | `develop` | `bugfix/descriptive-name` |
| `release/*` | `origin/develop` | `main`/`master` **+** `develop` | `release/x.y.z` |
| `hotfix/*` | `origin/main` or `origin/master` | `main`/`master` **+** `develop` | `hotfix/x.y.z` |

> `release/*` and `hotfix/*` **must** be merged back into **both** the stable branch and `develop`. Skipping the back-merge silently loses fixes from the next development cycle.

### Start a Branch in Its Own Worktree

Give each task its own worktree, so parallel work (yours or an agent's) never shares a working
copy:

```bash
git fetch origin
git worktree add -b feature/descriptive-name ../myrepo-descriptive-name origin/develop
cd ../myrepo-descriptive-name || exit 1
# No develop branch? Use the default branch instead, for example origin/main.
```

Remove the worktree after the branch merges: `git worktree remove ../myrepo-descriptive-name`.

### Protected Branches

The stable branch (`main`/`master`) and `develop` are protected. Changes reach them only through
pull requests that pass the [review gates](#pull-request-review-workflow). Never push to them
directly.

Merging a release, creating a release tag and publishing are authorized steps. An agent may
prepare them; a maintainer with permission approves and runs them.

### Reference Docs

- [Atlassian GitFlow Workflow](https://www.atlassian.com/git/tutorials/comparing-workflows/gitflow-workflow) — canonical model description
- [git-flow-next CLI](https://git-flow.sh/docs/commands/) — the helper we standardize on (installed as `git-flow` on `$PATH`)
- [Original GitFlow blog post (Vincent Driessen)](https://nvie.com/posts/a-successful-git-branching-model/)

### Tooling: `git-flow-next`

Use `git-flow-next` to set up the model and name branches. Do not use `git flow release finish` or
`git flow hotfix finish` on protected branches: they merge locally and push straight to `main` and
`develop`, which branch protection rejects. Finish through pull requests instead, as below.

```bash
# one-time per repo
git flow init --preset=classic --main=main --develop=develop --tag=v --defaults
# (use --main=master if the stable branch is named "master")
git flow config list   # verify
```

### Release Workflow (protected branches)

In a private repository, get the independent review of each branch's final head before each
`git push` below (see [Review Gates by Visibility](#review-gates-by-visibility)). Each branch push
sends the commit saved in `head` by its id (`"${head}:refs/heads/<branch>"`): the commit you tested
and, in a private repository, had reviewed. A commit made after that check is never pushed. Then
the branch tracks its own remote branch, as `git push -u` would. Save, check and push in the same
shell: if `head` is empty, the push stops, because an empty id would delete the remote branch.

```bash
# The repo's own AGENTS.md names its version file. Set it first, for example
# src/version.json in the library template. Leave it empty if there is none.
VERSION_FILE=version.json

# 1. Cut the release branch from the fetched develop tip, in its own worktree.
git fetch origin
git worktree add -b release/2.0.0 ../myrepo-release-2.0.0 origin/develop
cd ../myrepo-release-2.0.0 || exit 1
#    If the project has a version file, set the release-candidate version and
#    commit it on its own (for NBGV: "version": "2.0.0-rc.{height}").
git add -- "$VERSION_FILE"
git commit -m "chore: set version 2.0.0-rc"
head=$(git rev-parse HEAD)   # test this commit; in a private repository, get its review
git push origin "${head:?save the tested commit in head first}:refs/heads/release/2.0.0" &&
  git branch --set-upstream-to=origin/release/2.0.0
# -> CI may publish release candidates (for example 2.0.0-rc.N) from this branch

# 2. Open the release pull request into the stable branch. When every gate
#    passes, merge it with a merge commit (not squash).
gh pr create --base main --head release/2.0.0 --title "Release 2.0.0" \
  --body "Release 2.0.0 from develop. Merge with a merge commit, not squash."

# 3. Bump the version file to the stable version in its OWN commit, and merge
#    it into the stable branch BEFORE tagging. If CI rejects a stable version
#    on release/* (the library template does), make this commit on a short
#    branch from the fetched stable tip after step 2 merges:
git fetch origin
git worktree add -b chore/version-2.0.0 ../myrepo-version-2.0.0 origin/main
cd ../myrepo-version-2.0.0 || exit 1
#    set "version": "2.0.0" in the version file, then:
git add -- "$VERSION_FILE"
git commit -m "chore: bump version to 2.0.0"
head=$(git rev-parse HEAD)   # test this commit; in a private repository, get its review
git push origin "${head:?save the tested commit in head first}:refs/heads/chore/version-2.0.0" &&
  git branch --set-upstream-to=origin/chore/version-2.0.0
gh pr create --base main --head chore/version-2.0.0 --title "chore: bump version to 2.0.0" \
  --body "Sets the stable version 2.0.0 before the v2.0.0 tag."

# 4. Authorized maintainer only: tag the merged bump commit on the stable
#    branch. Check first that origin/main is that commit, then tag that id. The
#    push stops if the tag already exists or points anywhere else.
git fetch origin
head=$(git rev-parse 'origin/main^{commit}')
git log -1 --oneline "$head"
git tag -a v2.0.0 -m "v2.0.0" "$head" &&
  tag=$(git rev-parse refs/tags/v2.0.0) &&
  [ "$(git rev-parse "${tag}^{commit}")" = "$head" ] &&
  git push origin "${tag}:refs/tags/v2.0.0"
# -> the tag push triggers the stable-publish job

# 5. Back-merge the stable branch into develop through a pull request. Make the
#    merge on a short branch from the fetched develop tip, so develop keeps its
#    own version value and nothing is written to main.
git fetch origin
git worktree add -b merge/2.0.0-into-develop ../myrepo-merge-2.0.0 origin/develop
cd ../myrepo-merge-2.0.0 || exit 1
git merge --no-ff --no-commit origin/main
#    In the version file, keep only develop's version value and merge every
#    other field normally: merge the file again with the version line of
#    main and of the merge base set to develop's. This needs jq and a JSON
#    file with a top-level "version" on its own line, such as version.json
#    or package.json. For another format, or if it stops, do the same by hand.
if [ -n "$VERSION_FILE" ]; then
  t=$(mktemp -d) && b=$(git merge-base origin/develop origin/main) &&
    git show "origin/develop:$VERSION_FILE" > "$t/develop" &&
    git show "$b:$VERSION_FILE" > "$t/base" &&
    git show "origin/main:$VERSION_FILE" > "$t/main" &&
    v=$(jq -er .version "$t/develop") &&
    L=$(grep -m1 '"version"[[:space:]]*:' "$t/develop") || exit 1
  for s in base main; do
    L=$L awk '!d && /"version"[[:space:]]*:/ { print ENVIRON["L"]; d = 1; next } 1' "$t/$s" > "$t/$s.v" &&
      [ "$(jq -c 'del(.version)' "$t/$s.v")" = "$(jq -c 'del(.version)' "$t/$s")" ] || exit 1
  done
  git merge-file -p "$t/develop" "$t/base.v" "$t/main.v" > "$VERSION_FILE" &&
    [ "$(jq -r .version "$VERSION_FILE")" = "$v" ] && git add -- "$VERSION_FILE" || exit 1
  rm -rf -- "$t"
fi
#    Resolve any other conflicts, then commit the merge:
git commit -m "Merge 2.0.0 from main into develop"
head=$(git rev-parse HEAD)   # test this commit; in a private repository, get its review
git push origin "${head:?save the tested commit in head first}:refs/heads/merge/2.0.0-into-develop" &&
  git branch --set-upstream-to=origin/merge/2.0.0-into-develop
gh pr create --base develop --head merge/2.0.0-into-develop --title "Back-merge 2.0.0 into develop" \
  --body "Merges main into develop after 2.0.0. develop keeps its own version value."
#    Merge this pull request with a merge commit, not squash.
```

### Hotfix Workflow

```bash
git fetch origin
git worktree add -b hotfix/2.0.1 ../myrepo-hotfix-2.0.1 origin/main
cd ../myrepo-hotfix-2.0.1 || exit 1
# Fix with tests, commit, then bump the version file ($VERSION_FILE, as in the
# release steps) to 2.0.1 in its own commit. Then, in this shell, save the final head:
head=$(git rev-parse HEAD)
# Test $head. In a private repository, also get its independent review (see
# Review Gates by Visibility). Then push exactly that commit:
git push origin "${head:?save the tested commit in head first}:refs/heads/hotfix/2.0.1" &&
  git branch --set-upstream-to=origin/hotfix/2.0.1
gh pr create --base main --head hotfix/2.0.1 --title "Hotfix 2.0.1" \
  --body "Hotfix 2.0.1. After it merges: tag it, then back-merge main into develop."
# After it merges: an authorized maintainer tags the merged commit (as in
# release step 4). Then back-merge main into develop on a short branch from
# origin/develop, as in release step 5.
```

### Rules

1. **Never tag from `develop`.** Tags live on `master`/`main` only — they represent shipped versions.
2. **Never skip the back-merge to `develop`.** Open the back-merge pull request as soon as the release or hotfix merges.
3. **Bump the version file explicitly, in its own commit, before tagging** when the project uses a file-driven versioning tool (NBGV, semantic-release, semver in package.json, etc.). The tag must point at a commit on the stable branch that already holds the stable version. Do not count on `git flow release finish` to do it; these templates supply no hook that edits version files. The repo's own `AGENTS.md` documents exactly which file and what the bump rule is.
4. **One release branch at a time.** Don't open `release/2.0.0` and `release/2.1.0` in parallel — finish or abandon the first.
5. **No squash merges on `release/*` → `master`/`develop`, or on back-merges.** GitFlow relies on real merge commits to find the merge bases for the next back-merge.
6. **Never push to a protected branch.** Every change to `main`/`master` or `develop` goes through a pull request.

---

## Pull Request Review Workflow

**Every change reaches a protected branch through a pull request that passes review.** Which
review is the gate depends on whether the repository is public or private.

### Review Gates by Visibility

**Public repositories**

1. Build and run the needed test suites locally (see [Definition of Done](#definition-of-done)).
2. Push the branch and open the pull request.
3. Request the hosted Copilot review, and request it again after **every** push.
4. Run [The Loop](#the-loop) until a completed review of the exact head is clean.

**Private repositories**

1. Before you push or open a pull request, get an **independent review of the final head**: a
   reviewer that did not write the change. Give it the diff, the work item and the repo rules,
   but not the author's own conclusions.
2. If your team has a local review tool, run it on the exact base-to-head range and require a
   clean result for that head.
3. Send every finding back to whoever wrote the change. Fix, then review again until nothing
   blocks. Then push and open the pull request.
4. If the hosted Copilot review is available for the repo, also run [The Loop](#the-loop). If it
   is not (for example, the plan's review allowance is used up), the independent review is the
   gate: record each review round in a "Review" section of the pull request body.

**Both**

- Self-review does not count. A reviewer that was given the author's conclusions is not
  independent.
- A dismissed review, a timeout or silence never counts as a pass.
- Changes that need a visual check (UI, images, logos, layout, rendered pages) wait for the
  owner's approval before they are published. An agent's own look does not count.

### Commits

- Commit as the configured Git user. Do not add `Co-authored-by` trailers.
- Stage only the paths you changed and reviewed: `git add -- <path>...`. Do not use `git add -A`
  or `git add .`, which can pick up unreviewed or generated files.

### The Loop

1. **Open the PR** — Push the branch, open the pull request, and **immediately request a Copilot review** on it using the GitHub CLI:

   ```bash
   gh pr edit <PR#> --add-reviewer @copilot
   ```

2. **Watch for comments** — Monitor the PR for Copilot review comments as they arrive.
3. **Address every comment** — For each comment, either:
   - **Fix it** — Make the code change, run the tests, push, and **resolve the conversation**. In a private repository, push only after an independent review of the new commit is clean (see [Review Gates by Visibility](#review-gates-by-visibility)), or
   - **Justify it** — Reply with a clear, specific reason the comment does not apply (link to existing analyzer rules, architecture tests, OWASP guidance, or the relevant section of `AGENTS.md` / `src/AGENTS.md` when applicable), then **resolve the conversation**.
4. **Re-request Copilot review** — After pushing fixes (or justifying-and-resolving), **re-request a Copilot review** on the PR (run the same `gh pr edit <PR#> --add-reviewer @copilot` command again).
5. **Iterate** — Repeat steps 2–4 until a **completed** Copilot review of the PR's **current head commit** returns **zero new comments**, its summary says it is clean ("Approval recommended", or "generated no comments" in an older summary without a verdict; a review that failed to run does not count), and no review thread is unresolved. That clean review of the exact head is the review gate.

A review counts only if it is completed (not pending or dismissed) and its reviewed commit equals the current head. After every push, the earlier review no longer counts. No review, a review of an older commit, a timeout or a failed check is **not** clearance. Report the PR as blocked and wait or re-request.

### Rules

- **Do not merge with unresolved review comments.** Every conversation must be resolved (fixed or justified) before merge.
- **Do not dismiss reviews to bypass the loop.** Dismissing a Copilot review to skip iteration is a process violation.
- **Silence is not approval.** Waiting without a review, then counting zero open threads, never clears a PR.
- **Review clearance is one gate, not all of them.** CI, required approvals, merge conflicts and the owner's approval of visual changes are separate gates. Each must pass on the same head commit.
- **Human reviewers are additive, not a substitute.** A human approval does not replace the review gate, and a clean review does not replace required human approvals. Both must be satisfied per branch protection rules.
- **Prefer linking over re-explaining.** When a comment is already addressed by an existing analyzer rule, architecture test, or `AGENTS.md` directive, link to it in your justification rather than restating the rationale.
- **Treat false positives as signal.** If Copilot repeatedly flags the same non-issue, consider tightening the analyzer rule, architecture test, or `AGENTS.md` guidance so future PRs avoid the noise.

### Merge Gate Checklist

- [ ] The review gate for the repo's visibility is met for the exact current head commit:
  - Public: a completed hosted Copilot review of that head returned zero new comments, its
    summary says it is clean, and a review was requested after the most recent push
  - Private: an independent review of that head is clean (plus a clean local review where the
    team has one, and the hosted loop where it is available), with the rounds recorded in the
    pull request body when it is the only gate
- [ ] All review comments addressed (fixed or justified) and conversations resolved
- [ ] Every review thread resolved (all pages checked)
- [ ] Required human reviewer approvals obtained
- [ ] All required CI checks (build, tests, analyzers, arch tests) passed on the head commit; skipped, cancelled or missing checks are not passes
- [ ] [Definition of Done](#definition-of-done) evidence recorded: every suite the project type needs passed on the head commit, or the work is marked pending with the reason
- [ ] No merge conflicts with the base branch
- [ ] The owner approved any change that needs a visual check

---

## CI Runners

- **Public repositories** run CI on GitHub-hosted runners.
- **Private repositories** run CI on self-hosted runners where that is safe, because hosted
  minutes are billed for private repositories. Keep a GitHub-hosted runner only where a
  self-hosted one cannot run the job safely or at all, and say why in a comment next to
  `runs-on`.
- Never run untrusted code (for example, pull requests from forks, or manual runs of untrusted
  refs) on a self-hosted runner.
- The workflow templates are written for public repositories. Do not copy them into a private
  repository unchanged: review every job's `runs-on`, including publish jobs.
- Check `runs-on` for every job before pushing a workflow change.

---

## Working With AI Agents

These rules apply when AI agents write, review or coordinate work in the repo.

- **Isolate writers.** Every writer, person or agent, works on its own branch in its own worktree.
- **Choose models on purpose.** Pick the model and reasoning level each task needs, and say which
  you chose and why. Do not rely on a tool's default.
- **Check capacity first.** Before you hand out work, check each assistant's remaining usage
  limits. Spread the work so no run stops at a limit, and keep large runs (full test suites, big
  reviews) for when there is room.
- **Grant least privilege.** See [Least Privilege](#least-privilege). Read-only for analysis; write
  access only to the agent's own worktree.
- **Use code intelligence.** Where an IDE index or language server is available, use it to find
  symbols, usages and to refactor. Check every refactor with a build and the affected tests.
- **Get several views of a new design.** For a new design or architecture, get independent views
  from different assistants or model families, reconcile them into one design against the actual
  code, and review the final design against the code before implementation starts.
- **Review every result independently.** A reviewer that did not do the work reviews each diff and
  its tests. Send the findings back to the agent that did the work, so it fixes them. A self-review
  or a dismissed finding is not a clean review.
- **Keep decisions with the owner.** Delegated agents never merge, publish, tag, dispatch release
  workflows or change infrastructure. They prepare the work; an authorized person decides.
- **Report coverage.** In every result, say which specialist agent, tool or reviewer handled each
  part, and name any part done without one or any specialist that failed.
- **Ask before restarting.** If a run stops early (a timeout, a limit, unfinished work), first ask
  it what it was doing, what is done and what blocks it. A long run that is still making progress
  is not a failure.

---

## Azure DevOps Integration

These steps apply when the project tracks work in Azure DevOps. With another tracker, follow its
equivalent. With none, skip them.

### Before Starting a Task

1. **Assign the work item** to the person doing the work
2. **Move to In Progress**
3. **Read the work item description** and acceptance criteria

### Task Workflow

1. Read the work item before starting implementation
2. Reference work item IDs in commits and PRs
3. Update work item status as you progress
4. Link commits/PRs to work items

---

## Core Principles (Priority Order)

1. **Vertical Slices** — Implement features from the outermost interface inward, not layer-by-layer
2. **BDD/TDD** — Tests first, always
3. **Security First** — Designed into every feature from the start
4. **Accessibility** — WCAG 2.2 AA minimum, semantic HTML (see [Accessibility Requirements](#accessibility-requirements))
5. **Localization** — All user-facing text localizable
6. **Mobile Responsiveness** — Mobile-first CSS approach
7. **Documentation** — Document all public APIs
8. **Observability** — Structured logging, metrics, telemetry
9. **SOLID Principles** — Clean architecture, dependency inversion
10. **DRY** — Extract reusable components, services, and utilities

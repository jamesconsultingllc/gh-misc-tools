# server-aspnet (staging)

Staging area for the future `template-server-aspnet` GitHub repo.

This directory holds best-practice agent instruction templates for **ASP.NET Core Web API**
projects, sibling to the existing Azure Functions `template-server`. Once promoted, this
content moves into a new repo:

| Today (staged here) | Tomorrow (promoted) |
|---|---|
| `agents/templates/server-aspnet/src/AGENTS.md` | `template-server-aspnet/src/AGENTS.md` |
| `agents/templates/server-aspnet/tests/AGENTS.md` | `template-server-aspnet/tests/AGENTS.md` |
| `agents/templates/server-aspnet/tests/Api.Tests/AGENTS.md` | `template-server-aspnet/tests/Api.Tests/AGENTS.md` |
| `agents/templates/server-aspnet/tests/IntegrationTests/AGENTS.md` | `template-server-aspnet/tests/IntegrationTests/AGENTS.md` |
| `agents/templates/server-aspnet/tests/Architecture.Tests/AGENTS.md` | `template-server-aspnet/tests/Architecture.Tests/AGENTS.md` |
| `agents/templates/server-aspnet/tests/e2e/AGENTS.md` | `template-server-aspnet/tests/e2e/AGENTS.md` |

## Status

- **Staged: `src/AGENTS.md`.** ASP.NET Core stack rules. Adapted from `template-server`'s
  hybrid file by replacing the Functions-specific testing strategy with `WebApplicationFactory<Program>`,
  swapping `[Function]`/`HttpRequestData` for `[ApiController]`/Minimal APIs + `ControllerBase`,
  `FunctionContext.Items` → `HttpContext.Items`, and adding sections on named authorization policies,
  `IExceptionHandler` + `ProblemDetails` (RFC 7807), `ICurrentUser` scoped service, and split
  `/health/live` vs `/health/ready` endpoints. Cloudflare Workers content removed (will live in a
  future `template-server-cloudflare`).
- **Staged: test layer AGENTS.md (5 files).** Drafted from patterns in an earlier production
  API, adapted for ASP.NET Core (`WebApplicationFactory<Program>`, controllers / Minimal APIs,
  `[ApiController]`, `ProblemDetails`).
- **Not staged yet: projects, CI and the integration README.** There are no `.csproj` or
  `package.json` files, no CI workflow and no coverage gate here. Package tables and project
  names in these files are examples until a template repo supplies them.

Decisions the files share: NSubstitute is the only mocking library; the default integration
suite runs in-process on SQLite, and container tests are optional; OWASP labels follow
Top 10:2025, as in the shared `AGENTS.md`; the target is a supported .NET release (.NET 10 LTS
baseline).

## Promotion plan (when ready)

1. Create `jamesconsultingllc/template-server-aspnet` from `template-server` as a base.
2. Replace `src/AGENTS.md` with the ASP.NET Core variant.
3. Add `tests/` with the five AGENTS.md files staged here.
4. Update `apply-agent-instructions` skill detection table to choose `server-aspnet` when
   `*.csproj` references `Microsoft.NET.Sdk.Web` (and not `Microsoft.Azure.Functions.Worker`).
5. Optionally rename `template-server` → `template-server-functions` for symmetry.

## Why staging here

These files are useful as a reference even before the new template repo exists — any
ASP.NET Core API repo can copy `tests/<Layer>/AGENTS.md` directly today.

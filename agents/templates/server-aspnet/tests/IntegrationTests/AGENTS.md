# IntegrationTests Agent Instructions (BDD API Integration)

> **Project:** `IntegrationTests` — Reqnroll BDD tests against the ASP.NET Core API booted
> in-process via `WebApplicationFactory<Program>`.
> The repo-wide rules at the [repo root AGENTS.md](../../AGENTS.md), the API rules at
> [`src/AGENTS.md`](../../src/AGENTS.md), and the test umbrella at
> [`tests/AGENTS.md`](../AGENTS.md) apply.
> **Test Layer:** API Integration BDD (umbrella).
> **Operational README:** add a `README.md` here (config, LivingDoc, CI artifacts) when you
> create the project. This staging folder does not include one.

---

## Purpose

End-to-end **HTTP-level** verification of the API: full ASP.NET Core pipeline (routing,
model binding, authorization, exception filters, CORS, anti-forgery), real DI graph, real
database. The host is booted **in-process** by `WebApplicationFactory<Program>` — no
external `dotnet run` is needed and no port is bound. Tests share a single `IHost` per
test class via `IClassFixture<ApiFactory>`.

Every endpoint in `src/<api>/Controllers/` (or every Minimal API `Map*` call) MUST have a
corresponding `@api`-tagged feature.

This is the **OWASP coverage gate** — A01 Broken Access Control (IDOR), A07 Authentication
Failures, A05 Injection (input validation), A09 Logging & Alerting Failures — all live as
Gherkin scenarios here (OWASP Top 10:2025 labels).

---

## Why WebApplicationFactory and not a separate `dotnet run`?

| Property | `WebApplicationFactory<Program>` | External `dotnet run` host |
|----------|----------------------------------|----------------------------|
| Boot time | ~1 s | 5–15 s |
| Port collisions | None (no port bound) | Frequent in CI |
| Test parallelism | Per-class fixture isolation | Single shared port |
| Service replacement | `WithWebHostBuilder` + `ConfigureTestServices` | Out-of-band only |
| Database per test | Trivial (replace `DbContext` registration) | Requires test-scoped schema |
| CI complexity | `dotnet test` and done | Compose, healthcheck, teardown |

Use the external host **only** if you must exercise behavior that the test server can't
reproduce: Kestrel-specific limits, real TLS, real port-bound load balancing, IIS-hosted
modules. None of those apply to typical CRUD APIs.

---

## Required Packages (example `IntegrationTests.csproj`; this staging folder has no project yet)

| Package | Purpose |
|---------|---------|
| `Microsoft.AspNetCore.Mvc.Testing` | `WebApplicationFactory<TEntryPoint>` + `TestServer` |
| `Reqnroll` + `Reqnroll.xUnit` | Gherkin runner on top of xUnit |
| `Expressium.LivingDoc.ReqnrollPlugin` | Generates `LivingDoc.html` artifact for CI |
| `Microsoft.EntityFrameworkCore.Sqlite` | Per-test SQLite in-memory `DbContext` replacement |
| `FluentAssertions` | Assertion DSL — **always use this** |
| `System.IdentityModel.Tokens.Jwt` | Local unsigned JWT issuance for the test handler |
| `Microsoft.AspNetCore.Authentication.JwtBearer` | Test-scheme handler that accepts the unsigned JWTs |

Do **not** add: NetArchTest, a mocking library (NSubstitute belongs in `Api.Tests`), real
`Microsoft.Identity.Client`, or Testcontainers. Real Entra ID interaction belongs in `e2e`.
Optional container tests (see `src/AGENTS.md`) go in a separate project or test category,
because they need Docker; this suite stays in-process.

---

## Layout

```
tests/IntegrationTests/
├── Features/                      # Gherkin .feature files (organized by domain)
│   ├── Customers/
│   ├── Orders/
│   ├── Auth/
│   └── ...
├── StepDefinitions/               # C# step definition classes (one per feature family)
├── Support/
│   ├── ApiFactory.cs              # WebApplicationFactory<Program>: replaces DbContext +
│   │                              # auth scheme; one fixture per scenario family
│   ├── TestAuthHandler.cs         # AuthenticationHandler<T> that injects test claims
│   ├── TestAuthScheme.cs          # Constants for the test scheme name
│   ├── TestUsers.cs               # Static seed identities (advisor, client, admin, ...)
│   └── (test data builders)
├── appsettings.Test.json          # Test-only config (DB conn string, auth scheme override)
├── reqnroll.json                  # Reqnroll config + LivingDoc plugin
└── xunit.runner.json
```

`Features/` mirrors `src/<api>/Controllers/` (or the route groupings of Minimal APIs). One
`.feature` file per resource family, one StepDefinitions class per `.feature` (or one shared
class per family).

---

## Conventions

1. **BDD-first** (root §Implementation Order step 1). No new endpoint ships without a
   `.feature` file written *before* implementation. Step definitions stub first, then go red,
   then green when the implementation lands.

2. **Tag every scenario.** Standard tags:
   - `@api` — required on every scenario in this project.
   - `@{feature}` — `@customers`, `@orders`, `@auth`, etc.
   - `@security @A0X` — OWASP Top 10 mapping (`@A01` for IDOR, `@A07` for auth, etc.).
   - `@smoke` — happy-path subset that runs as a fast first gate in CI.

3. **`ApiFactory` is the only host.** It does these things — and only these things — that
   differ from production:
   ```csharp
   builder.ConfigureTestServices(services =>
   {
       // 1. Replace DbContext with per-test SQLite in-memory
       services.RemoveAll<DbContextOptions<AppDbContext>>();
       services.AddDbContext<AppDbContext>(o => o.UseSqlite("DataSource=:memory:"));

       // 2. Replace JWT bearer with the local TestAuthHandler that trusts unsigned JWTs
       services.AddAuthentication(TestAuthScheme.Name)
               .AddScheme<AuthenticationSchemeOptions, TestAuthHandler>(
                   TestAuthScheme.Name, _ => { });
   });
   ```
   Anything else (DI, options, middleware order, validators, handlers) is identical to
   production. Tests must FAIL when the production wiring is wrong — that's the point.

4. **Background sets host invariant only.** `Given the API is running` — no per-scenario
   data seeding belongs in the Background; use Scenario `Given` steps for state.

5. **Every endpoint tests these scenarios** (root §Security Checklist):
   - 401 when no token / invalid token.
   - 403 when token lacks the required role.
   - 404 (not 403) when scoping a resource to a different user (IDOR via `RESOURCE_NOT_FOUND`).
   - 400 with a `VALIDATION_FAILED` code on each invalid field (one scenario per field is
     fine; or `Scenario Outline` over a table of inputs).
   - 200/201/204 on the happy path.

6. **Step definitions live in C#.** Use FluentAssertions in step bodies. Do not put
   assertions in `[Then]` step text — the Gherkin describes intent, the C# enforces it.

7. **Test data is per-scenario.** Prefer creating state via the API (a previous `Given`
   step that POSTs the resource), so the test exercises the same mutation path real users
   take. Direct DB seeding is allowed for arrange-only fixtures (e.g., a pre-existing
   org), via the test factory's `IServiceScopeFactory`. Reset is automatic — each scenario
   gets a fresh in-memory SQLite connection.

8. **No shared mutable state across scenarios.** Reqnroll's `[BeforeFeature]` is allowed
   for read-only setup (e.g. acquiring a token); anything mutable goes in `[BeforeScenario]`.

9. **Localized error messages are not asserted.** API returns `ProblemDetails` with a
   `code` extension (`AUTH_FORBIDDEN`, `RESOURCE_NOT_FOUND`, `VALIDATION_FAILED`). Scenarios
   assert on `code`, never the human-readable `title`/`detail`. Title text is localized
   client-side and may change; codes are the contract.

10. **Tokens come from `TestAuthHandler`.** Scenarios pass a user identity by tag or step
    (e.g. `Given the caller is the advisor "alice"`); the handler synthesizes the
    `ClaimsPrincipal` from `TestUsers`. Never paste a real bearer token into a feature file
    or step. There is no ROPC, no client-credentials, no real Entra ID round-trip in this
    project — that is `e2e`'s job.

11. **`ProblemDetails` is the error contract.** Assertions hit
    `application/problem+json` payloads via:
    ```csharp
    var problem = await response.Content.ReadFromJsonAsync<ProblemDetails>();
    problem!.Extensions["code"]!.GetString().Should().Be("RESOURCE_NOT_FOUND");
    ```
    Custom error shapes are forbidden — use `ProblemDetails` with a `code` extension.

12. **Concurrency is real.** When testing optimistic concurrency / ETag handling, two
    `HttpClient` instances created from the same factory share the in-memory DB. Use that
    to exercise conflicts without race conditions in the test itself.

---

## Running

```bash
# All scenarios
dotnet test tests/IntegrationTests/IntegrationTests.csproj

# Single domain
dotnet test tests/IntegrationTests --filter "Tag=customers"

# OWASP scenarios only
dotnet test tests/IntegrationTests --filter "Tag=security"

# Smoke pass (fast)
dotnet test tests/IntegrationTests --filter "Tag=smoke"
```

These tests need **no external host, no Docker, no port**. Just `dotnet test`. Run them in CI
on every PR (add the job when you create the project; this staging folder ships no CI).

After every run, `LivingDoc.html` lands in
`tests/IntegrationTests/bin/{Configuration}/net{X.Y}/` — open it in a browser to view results.

---

## What does NOT belong here

| Concern | Goes here |
|---------|-----------|
| Service-layer logic in isolation | `tests/Api.Tests/` |
| Layering / dependency rules | `tests/Architecture.Tests/` |
| Browser navigation / a11y | `tests/e2e/` |
| React component tests | `<client>/src/**/__tests__/` (Vitest) |
| Real Entra ID auth round-trip | `tests/e2e/` (or a dedicated, tagged smoke project) |
| Real Kestrel / TLS / port-bound behavior | Out of scope for this project — separate harness |
| Performance / load | Separate (k6 / NBomber); not yet established |

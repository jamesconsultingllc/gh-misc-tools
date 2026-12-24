# Api.Tests Agent Instructions (Unit Tests)

> **Project:** `Api.Tests` — xUnit unit tests for the ASP.NET Core API project.
> The repo-wide rules at the [repo root AGENTS.md](../../AGENTS.md), the API rules at
> [`src/AGENTS.md`](../../src/AGENTS.md), and the test umbrella at
> [`tests/AGENTS.md`](../AGENTS.md) apply.
> **Test Layer:** Unit (see umbrella). **No Gherkin here** — see `tests/IntegrationTests/`
> for BDD.

---

## Purpose

Fast, in-process tests for service logic, validators, mappers, handlers, options binders,
and middleware components. Isolated from HTTP, real auth, and the ASP.NET Core pipeline.
**No `.feature` files in this project.**

- Service unit tests use **EF Core SQLite in-memory** for `DbContext` fakes when relational
  semantics matter (FK cascades, unique constraints), and the **InMemory provider** for
  trivial CRUD-shape tests only.
- HTTP-shape, controller routing, model binding, and authorization-policy enforcement live
  in `tests/IntegrationTests/` — those need a `WebApplicationFactory<Program>`.
- Cross-layer architecture rules live in `tests/Architecture.Tests/`.

---

## Required Packages (example `Api.Tests.csproj`; this staging folder has no project yet)

| Package | Purpose |
|---------|---------|
| `xunit` + `xunit.runner.visualstudio` | Test runner |
| `FluentAssertions` | Assertion DSL — **always use this**, not `Assert.*` |
| `NSubstitute` | Mocking framework, the same one `src/AGENTS.md` requires (do not add Moq) |
| `Microsoft.EntityFrameworkCore.Sqlite` | In-memory relational fake for `DbContext` |
| `Microsoft.EntityFrameworkCore.InMemory` | Lightweight CRUD-shape fakes |
| `Microsoft.Extensions.Options` | `Options.Create<T>(...)` for `IOptions<T>` test doubles |
| `Microsoft.Extensions.Logging.Abstractions` | `NullLogger<T>` for non-asserted logging |
| `coverlet.collector` | Coverage on `dotnet test --collect:"XPlat Code Coverage"` |

Do **not** add to this project: `Microsoft.AspNetCore.Mvc.Testing`, `Testcontainers`,
`Reqnroll`, `Playwright`. Those belong in `IntegrationTests` or `e2e`.

---

## Layout

```
tests/Api.Tests/
├── Controllers/        # Light tests for controllers that have non-trivial logic
│                       # (most controller behavior lives in IntegrationTests)
├── Services/           # Per-service unit tests (mirror src/<api>/Services/ structure)
├── Validators/         # FluentValidation rules — one test per RuleFor branch
├── Handlers/           # MediatR / dispatch handlers (if present)
├── Middleware/         # Custom IMiddleware / RequestDelegate components
├── Authorization/      # IAuthorizationHandler<TRequirement, TResource> implementations
├── Mappers/            # AutoMapper profiles / hand-rolled mappers
└── Serialization/      # System.Text.Json contracts, MemoryPack round-trips
```

Mirror the source tree: a service at `src/<api>/Services/Foo/FooService.cs` gets tests at
`tests/Api.Tests/Services/Foo/FooServiceTests.cs`.

---

## Conventions

1. **One class per SUT.** `XxxTests` in a namespace mirroring the SUT.
2. **AAA layout** with blank lines between Arrange / Act / Assert. No comments naming the
   sections.
3. **FluentAssertions** for every assertion:
   ```csharp
   result.Should().NotBeNull();
   result.Items.Should().HaveCount(3).And.BeInAscendingOrder(x => x.Name);
   await act.Should().ThrowAsync<UnauthorizedException>();
   ```
4. **Test names** describe the behavior, not the method:
   `GetCustomersAsync_returns_403_when_caller_lacks_advisor_role` — not `Test1` /
   `Should_return_403`.
5. **OWASP coverage at the unit level** (root §Security Requirements):
   - Every service method that takes a user identity gets at least one **A01 IDOR test** —
     a different user attempting the same operation must be denied (404 or 403, never silent
     pass). End-to-end IDOR proof lives in `IntegrationTests/`; unit-level just verifies the
     service's claims-based filter.
   - Auth-bearing services get a **missing-claim** test.
   - Validators get tests for each `RuleFor` (positive + negative + boundary).
6. **Authorization handler tests** (`IAuthorizationHandler<TRequirement, TResource>`):
   construct an `AuthorizationHandlerContext` with a `ClaimsPrincipal`, the requirement, and
   the resource; assert `context.HasSucceeded` / `context.HasFailed`. Do not exercise the
   handler through a real HTTP pipeline here — that's `IntegrationTests/`.
7. **Logging is observable, not asserted by string match.** Inject `ILogger<T>` via
   `NullLogger<T>`. EventIds and structured fields are validated by integration tests /
   production telemetry, not unit tests. The exception is **source-generated `LoggerMessage`
   methods** — write a single test that confirms the partial method exists and is callable;
   do not assert formatted output.
8. **No real I/O** — no HTTP, no real DB, no `Thread.Sleep`, no `await Task.Delay` outside
   of explicit cancellation tests.
9. **DbContext fakes:** use SQLite in-memory (`Microsoft.EntityFrameworkCore.Sqlite` with
   `:memory:`) when relational behavior matters; use the InMemory provider only for trivial
   CRUD shape tests — its semantics differ from SQL Server.
10. **Async tests** return `Task` (never `async void`). No `.Result` / `.Wait()`.
11. **Do not** test private methods directly — exercise them through public seams.
12. **Do not** boot a `WebApplicationFactory` in this project. Any test that needs the
    middleware pipeline (auth, model binding, exception filter, anti-forgery, CORS) belongs
    in `tests/IntegrationTests/`.

---

## TDD Sequence (root §Implementation Order)

For new service / handler code, write the unit test first:

```
1. Write failing security test (A01 IDOR / role check)         → red
2. Write failing happy-path test                                → red
3. Implement minimum code to pass                               → green
4. Add edge-case tests (boundary, null, empty, concurrent)      → red → green
5. Refactor                                                     → still green
```

Coverage target: **90% of new code** (root §Test Coverage).

---

## Running

```bash
# All unit tests
dotnet test tests/Api.Tests/Api.Tests.csproj

# One service
dotnet test tests/Api.Tests --filter "FullyQualifiedName~CustomerService"

# One test
dotnet test tests/Api.Tests --filter "FullyQualifiedName~CustomerServiceTests.GetCustomersAsync_returns_403_when_caller_lacks_advisor_role"

# Coverage
dotnet test tests/Api.Tests --collect:"XPlat Code Coverage"
```

Tests must run **without** the API host, **without** a SQL Server, **without** network.
A failure to satisfy any of those is a defect in the test.

---

## What does NOT belong here

| Concern | Goes here |
|---------|-----------|
| HTTP request/response shape, status codes, content negotiation | `tests/IntegrationTests/` (BDD with `WebApplicationFactory`) |
| `[Authorize]` / policy enforcement at the route level | `tests/IntegrationTests/` |
| Architecture / layering invariants ("Controllers don't reference DbContext") | `tests/Architecture.Tests/` |
| Real database, real auth tokens, real ASP.NET Core pipeline | `tests/IntegrationTests/` |
| Browser, navigation, a11y of UI | `tests/e2e/` |
| React component behavior | `<client>/src/**/__tests__/` (Vitest) |

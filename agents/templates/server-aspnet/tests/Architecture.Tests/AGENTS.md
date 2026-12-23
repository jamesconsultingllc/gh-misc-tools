# Architecture.Tests Agent Instructions (Layering Invariants)

> **Project:** `Architecture.Tests` — `NetArchTest.Rules`-driven invariant tests for the
> ASP.NET Core API.
> The repo-wide rules at the [repo root AGENTS.md](../../AGENTS.md) and the test umbrella
> at [`tests/AGENTS.md`](../AGENTS.md) apply.
> **Test Layer:** Architecture (executable rules, not behavioral tests).

---

## Purpose

Encode architectural rules as **executable invariants** so violations fail CI instead of
relying on reviewer vigilance. These tests fail fast and produce a list of offending types
in the assertion message.

Examples to enforce in an ASP.NET Core API:

- **Controllers / Minimal API endpoint groups must not depend on `DbContext`** — they go
  through services / handlers / mediator. (Equivalent of "thin controllers, thick services".)
- **Services must not reference `Microsoft.AspNetCore.*` types** — services are
  framework-agnostic; HTTP concerns live in controllers.
- **DTOs / Contracts must not reference entity types** — protects the public API from being
  coupled to the persistence model.
- **Mappers must be stateless** — no service or `DbContext` dependencies.
- **Authorization handlers (`IAuthorizationHandler`) must live in `src/<api>/Authorization/`** —
  not scattered across the codebase.
- **Every controller method has `[Authorize]` (or its parent class does), or is explicitly
  `[AllowAnonymous]`** — no implicit anonymous endpoints.
- **`[ApiController]` is on every controller** — guarantees `ProblemDetails` for validation
  failures and automatic model-state checks.

---

## Required Packages (example `Architecture.Tests.csproj`; this staging folder has no project yet)

| Package | Purpose |
|---------|---------|
| `NetArchTest.Rules` | Fluent rule API over reflected types |
| `xunit` | Test runner |
| `FluentAssertions` | Assertion DSL — **always use this**, not `Assert.*` |

The csproj references the API project (and any shared library) so rules can target either
assembly's types.

---

## Layout

Files are flat under the project root, one per invariant family:

```
tests/Architecture.Tests/
├── ControllerInvariantsTests.cs    # Thin controllers, [Authorize], [ApiController], no DbContext
├── ServiceInvariantsTests.cs       # No ASP.NET Core refs, no controller refs, no HTTP types
├── DtoInvariantsTests.cs           # Contracts/DTOs: no entity refs, immutable shape
├── MapperInvariantsTests.cs        # Mappers: stateless, no service/DbContext deps
├── AuthorizationInvariantsTests.cs # Handlers in correct namespace, requirements separated
├── ObservabilityDomainsTests.cs    # Unique ActivitySource/Meter names per domain
└── GlobalUsings.cs                 # Xunit, FluentAssertions, NetArchTest.Rules
```

Add a new file when introducing a new rule family. Don't bloat existing files past ~10
related rules.

---

## Conventions

1. **One `[Fact]` per rule.** Each rule has a single, narrow assertion.
2. **Failure message names offenders.** Always append the failing types to the assertion
   message so `dotnet test` output is actionable:
   ```csharp
   result.IsSuccessful.Should().BeTrue(
       "Controllers must not reference DbContext directly. Offenders: "
       + string.Join(", ", result.FailingTypeNames ?? Array.Empty<string>()));
   ```
3. **Cite the source.** Every test's leading comment block identifies which AGENTS.md /
   ADR section the rule comes from. Future contributors must be able to find the prose
   rationale.
4. **Use `Types.InAssembly(typeof(KnownType).Assembly)`** — never `Assembly.LoadFrom`
   strings. The project's `ProjectReference`s pull the assemblies in directly.
5. **Pin to namespace prefixes**, not exact namespaces:
   `ResideInNamespaceStartingWith("MyApp.Controllers")` survives sub-namespace
   restructures.
6. **No I/O, no async.** These tests run reflection on already-loaded assemblies and must be
   deterministic and instantaneous.
7. **Do not duplicate behavioral tests.** If a rule can only be enforced by running code,
   it belongs in `Api.Tests` or `IntegrationTests`, not here. NetArchTest can prove
   "Controller class doesn't have a `DbContext` ctor parameter"; it cannot prove "Controller
   actually returns 403 for unauthorized callers" — that's `IntegrationTests`.

---

## ASP.NET Core-specific rules to consider

These are template-level suggestions; adopt or skip based on project needs.

```csharp
// Controllers must inherit ControllerBase (not Controller) — no view rendering in an API
Types.InAssembly(typeof(Program).Assembly)
     .That().HaveNameEndingWith("Controller")
     .Should().Inherit(typeof(ControllerBase))
     .GetResult();

// Controllers must have [ApiController] (turns on automatic ProblemDetails)
Types.InAssembly(typeof(Program).Assembly)
     .That().HaveNameEndingWith("Controller")
     .Should().HaveCustomAttribute(typeof(ApiControllerAttribute))
     .GetResult();

// Services must not reference Microsoft.AspNetCore.*
Types.InAssembly(typeof(IService).Assembly)
     .That().ResideInNamespaceStartingWith("MyApp.Services")
     .ShouldNot().HaveDependencyOnAny("Microsoft.AspNetCore")
     .GetResult();
```

Minimal API endpoints don't have a class-name suffix to pin on. Enforce them by:
- Convention: every `Map*` call lives in a static `*EndpointGroup` class under
  `src/<api>/Endpoints/`.
- Test: `Types.InAssembly(...).That().HaveNameEndingWith("EndpointGroup")` — verify they
  reside in the expected namespace and don't inject `DbContext`.

---

## When to add a rule here vs. relying on review

Add an architecture test when **all** of the following hold:

- The rule is **structural** (depends-on, namespace, naming, attribute presence).
- The rule has been violated more than once already, or is plausible to violate by accident.
- The rule has a clear narrow definition (no judgment calls).

Don't add architecture tests for stylistic preferences, performance heuristics, or rules
that require understanding the *meaning* of code. Use code review or analyzers for those.

---

## Running

```bash
dotnet test tests/Architecture.Tests/Architecture.Tests.csproj
```

These run as part of the standard `dotnet test` sweep and **must stay green on `develop`**.
A red architecture test means the codebase has drifted from a documented invariant — fix
the code, not the test, unless the invariant itself has been formally retired (PR + ADR
update).

---

## What does NOT belong here

| Concern | Goes here |
|---------|-----------|
| Service / business logic correctness | `tests/Api.Tests/` |
| HTTP behavior | `tests/IntegrationTests/` |
| Browser / a11y | `tests/e2e/` |
| Performance / load | (separate; not yet established) |
| OWASP scenario coverage | BDD features in `tests/IntegrationTests/Features/` |

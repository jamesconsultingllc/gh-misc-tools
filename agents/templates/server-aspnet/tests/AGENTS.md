# Tests Agent Instructions (Umbrella)

> **Project family:** ASP.NET Core Web API.
> The repo-wide rules at the [repo root AGENTS.md](../AGENTS.md) and the API rules at
> [`src/AGENTS.md`](../src/AGENTS.md) apply to every test project below.

This directory hosts the **four test layers** that every ASP.NET Core Web API ships with.
Each subfolder has its own narrow `AGENTS.md` that defines what does and does not belong in
that layer; this file is just a router and a statement of the layer model.

---

## Layer Model

| Layer | Project | Framework | Gherkin? | When to write |
|-------|---------|-----------|----------|---------------|
| **Unit** | [`Api.Tests/`](Api.Tests/AGENTS.md) | xUnit + FluentAssertions + NSubstitute | No | Every service / validator / mapper / handler change |
| **Architecture invariants** | [`Architecture.Tests/`](Architecture.Tests/AGENTS.md) | NetArchTest.Rules + xUnit | No | Add a rule when the same violation has happened more than once |
| **API integration BDD** | [`IntegrationTests/`](IntegrationTests/AGENTS.md) | Reqnroll + `WebApplicationFactory<Program>` | Yes | Every endpoint, BEFORE implementation (root §Implementation Order) |
| **E2E acceptance BDD** | [`e2e/`](e2e/AGENTS.md) | Cucumber.js + Playwright (TypeScript) | Yes | Every user-visible flow, every a11y / mobile gate |

---

## Routing Rule (one-line summary)

| You're testing... | It goes in... |
|-------------------|---------------|
| A service method's logic in isolation | `Api.Tests/` |
| A controller / endpoint's HTTP shape, status, content negotiation, auth | `IntegrationTests/` |
| "X must not depend on Y" / namespace / naming | `Architecture.Tests/` |
| A real browser, a real user flow, a11y, mobile | `e2e/` |
| A React component | `<client>/src/**/__tests__/` (Vitest) — not in this folder |

If a single concern fits in two layers, **pick the cheapest one that proves the claim** and
delete the duplicate. The pyramid (many unit, fewer integration, fewest e2e) is enforced by
review, not by quotas.

---

## Cross-Layer Rules

These apply to every project below; layer-specific files refine but do not contradict them.

1. **FluentAssertions everywhere** in C# tests. No `Assert.Equal` / `Assert.True`. The DSL
   produces better failure messages and is the convention across all repos.
2. **AAA layout**, blank lines between sections, no `// Arrange` / `// Act` / `// Assert`
   comments — the spacing IS the structure.
3. **Test names describe behavior**, not method names:
   `GetCustomers_returns_403_when_caller_lacks_advisor_role` — not `Test1`, `Should_return_403`.
4. **OWASP coverage is mandatory** at the layer where it can actually be proven. Labels follow
   OWASP Top 10:2025, as in the root AGENTS.md:
   - A01 Broken Access Control (IDOR), A05 Injection, A07 Authentication Failures —
     *primarily* `IntegrationTests/` (real auth pipeline + DB).
   - A04 Cryptographic Failures / A02 Security Misconfiguration — `Api.Tests/` for option
     validators, `IntegrationTests/` for end-to-end behavior.
   - A09 Logging & Alerting Failures — production telemetry + `IntegrationTests/` smoke for a
     single critical event.
5. **Error contract = error code, not message text.** Assertions hit machine-readable codes
   (`AUTH_FORBIDDEN`, `VALIDATION_FAILED`, `RESOURCE_NOT_FOUND`); message text is localized
   client-side and is not a contract.
6. **No real I/O in unit tests.** No HTTP, no real DB, no `Thread.Sleep`. SQLite in-memory
   is allowed for relational fakes; `WebApplicationFactory` lives in `IntegrationTests/` only.
7. **One `[Fact]` (or scenario) per behavior.** Multi-assertion tests obscure failures.
8. **Test data is per-test or per-scenario.** No shared mutable state between cases.
9. **Tests must run without** an external host, real cloud auth, or network — except for
   `IntegrationTests/` (in-process WebApplicationFactory only) and `e2e/` (deployed surface).

---

## Running Everything

```bash
# Unit + architecture + integration. This does NOT run e2e.
dotnet test

# E2E (separate runtime)
cd tests/e2e && npm test
```

CI runs unit + architecture + integration on every PR; e2e runs against the deployed dev
environment after merge to the integration branch and as a release gate to the stable branch.

A passing `dotnet test` alone is not Done for anything a user can see or use. Under the root
§Definition of Done, a story with a user flow is Done only when the e2e run on the merged commit
passes. Until then it is pending. Record the e2e command, the commit SHA and the result.

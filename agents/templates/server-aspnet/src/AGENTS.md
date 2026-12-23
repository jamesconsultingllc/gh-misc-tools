# Server-Side Agent Instructions (ASP.NET Core)

> **Backend-specific directives for ASP.NET Core Web APIs.** The shared rules at the [repo root AGENTS.md](../AGENTS.md) also apply.
>
> **Primary language: C# on a supported .NET release.** Use .NET 10 (LTS) as the baseline; .NET 11 (STS) is also supported. .NET 8 and .NET 9 reached end of support on 10 November 2026. Check the [.NET support policy](https://dotnet.microsoft.com/platform/support/policy/dotnet-core) before you choose a target.
> **Hosting model: ASP.NET Core (Kestrel, IIS, Linux containers, Azure App Service / Container Apps)**
>
> For Azure Functions, use the [`template-server`](https://github.com/jamesconsultingllc/template-server) template instead.
>
> **Staging note:** this folder holds instruction files only. It has no projects, no CI and no coverage gate yet. Package tables and project names below are examples of what a project made from it should contain.

---

## Required Packages — C# (.NET)

Install these when scaffolding a new ASP.NET Core backend project.

### Core Runtime

| Package | Purpose |
|---------|---------|
| `Microsoft.AspNetCore.OpenApi` | OpenAPI / Swagger doc generation |
| `Swashbuckle.AspNetCore` | Swagger UI + Swagger JSON (alternative / supplement to built-in OpenAPI) |
| `FluentValidation.AspNetCore` | Request validation pipeline |
| `MemoryPack` | High-performance binary serialization (cache, queues, inter-service) |
| `Mapster` or `AutoMapper` | DTO mapping |
| `Polly` | Resilience / retry / circuit breaker |
| `Microsoft.Extensions.Http.Resilience` | HttpClient resilience (wraps Polly) |
| `MediatR` (optional) | In-process pipeline / handler dispatching |

### BDD / TDD / Unit Testing

| Package | Purpose |
|---------|---------|
| `xUnit` | Unit test framework |
| `xUnit.runner.visualstudio` | VS Test Explorer integration |
| `FluentAssertions` | Readable assertion syntax |
| `NSubstitute` | Mocking framework, the only one for every test project (do not add Moq) |
| `Bogus` | Realistic test data generation |
| `Reqnroll` | BDD / Gherkin `.feature` file runner (SpecFlow successor) |
| `Reqnroll.xUnit` | Reqnroll + xUnit integration |
| `Verify.Xunit` | Snapshot testing for complex outputs |

### Architecture Testing

| Package | Purpose |
|---------|---------|
| `NetArchTest.Rules` | Enforce layer boundaries and naming conventions at test time |

### Integration Testing

The default integration suite runs **in-process** with SQLite in memory. It needs no Docker and
no network, and CI runs it on every pull request.

| Package | Purpose |
|---------|---------|
| `Microsoft.AspNetCore.Mvc.Testing` | `WebApplicationFactory<Program>` for in-process API tests |
| `Microsoft.EntityFrameworkCore.Sqlite` | In-memory SQLite test database (the default) |
| `WireMock.Net` | Mock external HTTP dependencies |

**Optional container tests.** Add these only when SQLite cannot prove a behavior (for example
SQL Server-specific SQL or a Cosmos DB query). Keep them in a separate project or test category,
because they need Docker. They supplement the in-process suite; they never replace it.

| Package | Purpose |
|---------|---------|
| `Testcontainers` | Run a real database, cache or queue in Docker |
| `Testcontainers.MsSql` | SQL Server test container |
| `Testcontainers.CosmosDb` | Cosmos DB emulator container |
| `Respawn` | Fast database reset between container tests |

### Security

| Package | Purpose |
|---------|---------|
| `Microsoft.AspNetCore.Authentication.JwtBearer` | JWT Bearer authentication |
| `Microsoft.Identity.Web` | Microsoft Entra ID / Azure AD auth (optional) |
| `NetEscapades.AspNetCore.SecurityHeaders` | Security header middleware (CSP, X-Frame-Options, etc.) |
| Built-in `Microsoft.AspNetCore.RateLimiting` | Rate limiting middleware (.NET 7+) |

### Logging & Telemetry

| Package | Purpose |
|---------|---------|
| `Serilog.AspNetCore` | Structured logging provider |
| `Serilog.Sinks.Console` | Console sink (dev) |
| `Serilog.Sinks.Seq` | Seq sink (structured log viewer) |
| `Serilog.Sinks.OpenTelemetry` | Export logs via OTel protocol |
| `OpenTelemetry.Extensions.Hosting` | OTel host integration |
| `OpenTelemetry.Instrumentation.AspNetCore` | Auto-instrument HTTP requests |
| `OpenTelemetry.Instrumentation.Http` | Auto-instrument outbound HttpClient |
| `OpenTelemetry.Instrumentation.SqlClient` | Auto-instrument SQL queries |
| `OpenTelemetry.Instrumentation.EntityFrameworkCore` | Auto-instrument EF Core |
| `OpenTelemetry.Exporter.OpenTelemetryProtocol` | OTLP exporter (traces + metrics) |
| `Azure.Monitor.OpenTelemetry.AspNetCore` | One-line Application Insights integration |

### Data Access

| Package | Purpose |
|---------|---------|
| `Microsoft.EntityFrameworkCore` | ORM |
| `Microsoft.EntityFrameworkCore.SqlServer` | SQL Server provider |
| `Microsoft.Azure.Cosmos` | Cosmos DB SDK |
| `Dapper` | Micro-ORM for performance-critical queries |

### Health Checks

| Package | Purpose |
|---------|---------|
| `AspNetCore.HealthChecks.SqlServer` | SQL Server health check |
| `AspNetCore.HealthChecks.CosmosDb` | Cosmos DB health check |
| `AspNetCore.HealthChecks.Redis` | Redis health check |
| `AspNetCore.HealthChecks.UI.Client` | Health check UI response writer |

---

## API Style: Controllers vs Minimal APIs

Both styles are first-class. **Pick one per project and stay consistent** — don't mix in the same feature folder.

| | Controllers (`[ApiController]`) | Minimal APIs (`Map*`) |
|---|---|---|
| Best for | Larger surface, complex routing, OData, model binding edge cases | Small/medium APIs, microservices, infrastructure-light services |
| `[Authorize]` | Attribute on action or controller | `.RequireAuthorization()` chained on the endpoint |
| Filters | `IActionFilter`, `IAsyncActionFilter` | `IEndpointFilter`, `AddEndpointFilter` |
| Model binding | Rich (`[FromBody]`, `[FromQuery]`, `[FromForm]`, `[FromRoute]`) | Lambda parameters, source-generator inferred |
| OpenAPI metadata | `[ProducesResponseType]`, XML docs | `.Produces<T>()`, `.WithName()`, `.WithSummary()` |
| Test surface | `WebApplicationFactory<Program>` (same) | `WebApplicationFactory<Program>` (same) |

The remainder of this document uses controller examples by default. Equivalent minimal-API patterns are shown where they materially differ.

---

## Project Structure — C# (Vertical Slices)

Organize by **feature**, not by layer:

```
src/
├── MyApp.Api/
│   ├── Features/
│   │   ├── Orders/                    # One vertical slice
│   │   │   ├── OrdersController.cs    # OR Endpoints/OrdersEndpoints.cs (Minimal API)
│   │   │   ├── OrderService.cs        # Business logic
│   │   │   ├── OrderRepository.cs     # Data access
│   │   │   ├── OrderDto.cs            # DTOs
│   │   │   └── OrderValidator.cs      # FluentValidation rules
│   │   └── Auth/
│   │       └── ...
│   ├── Shared/                        # Cross-cutting only
│   │   ├── Middleware/                # Custom IMiddleware classes
│   │   ├── Extensions/                # IServiceCollection, WebApplication extensions
│   │   ├── Filters/                   # Action filters / endpoint filters
│   │   └── Authorization/             # Policies, requirements, handlers
│   └── Program.cs                     # Composition root + pipeline
├── MyApp.Domain/                      # If needed: entities, value objects
├── MyApp.Infrastructure/              # If needed: EF DbContext, external integrations
tests/
├── MyApp.Api.Tests/                   # xUnit unit tests
├── MyApp.IntegrationTests/            # Reqnroll + WebApplicationFactory<Program>
├── MyApp.Architecture.Tests/          # NetArchTest layer/naming invariants
└── MyApp.E2eTests/                    # Cucumber.js + Playwright (or .NET Playwright)
```

See [`tests/AGENTS.md`](../tests/AGENTS.md) for the detailed test layer routing rules.

---

## ASP.NET Core Testing Strategy

ASP.NET Core supports **`WebApplicationFactory<Program>`** for in-process integration tests. Always prefer it over launching an external `dotnet run` host — it's faster, deterministic, and exercises the real `Program.cs` composition root.

### Pattern: Thin Controllers/Endpoints + Thick Services

```csharp
// ✅ Thin controller — just plumbing, no logic
[ApiController]
[Route("api/orders")]
[Authorize]
public class OrdersController(IOrderService orderService) : ControllerBase
{
    [HttpPost]
    [ProducesResponseType(typeof(OrderDto), StatusCodes.Status201Created)]
    [ProducesResponseType(typeof(ProblemDetails), StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<OrderDto>> Create(CreateOrderRequest request, CancellationToken ct)
    {
        var result = await orderService.CreateAsync(request, ct);
        return CreatedAtAction(nameof(GetById), new { id = result.Id }, result);
    }
}

// ✅ All logic here — fully testable without a web host
public class OrderService(IOrderRepository repo, IValidator<CreateOrderRequest> validator) : IOrderService
{
    public async Task<OrderDto> CreateAsync(CreateOrderRequest request, CancellationToken ct)
    {
        await validator.ValidateAndThrowAsync(request, ct);
        // business rules, persistence — all unit-testable
    }
}
```

### Minimal API equivalent

```csharp
public static class OrdersEndpoints
{
    public static IEndpointRouteBuilder MapOrders(this IEndpointRouteBuilder routes)
    {
        var group = routes.MapGroup("api/orders").RequireAuthorization().WithTags("Orders");

        group.MapPost("", async (CreateOrderRequest req, IOrderService svc, CancellationToken ct) =>
        {
            var result = await svc.CreateAsync(req, ct);
            return Results.CreatedAtRoute("GetOrderById", new { id = result.Id }, result);
        })
        .Produces<OrderDto>(StatusCodes.Status201Created)
        .ProducesProblem(StatusCodes.Status400BadRequest);

        return routes;
    }
}
```

### What to test where

| What | How | Web host needed? |
|------|-----|------------------|
| Business logic + rules | xUnit → `IOrderService` with an NSubstitute repo | No |
| Validation rules | xUnit → `IValidator<T>` directly | No |
| Data access | xUnit → repository + SQLite in memory (optional container tests: separate category, needs Docker) | No |
| HTTP wiring / routing / auth / model binding / `ProblemDetails` | Reqnroll → `WebApplicationFactory<Program>` | Yes (in-process) |
| Architecture invariants | xUnit + NetArchTest | No |
| Full E2E smoke test | Playwright (Cucumber.js or .NET) against deployed env | Yes (deployed) |

See:
- [`tests/Api.Tests/AGENTS.md`](../tests/Api.Tests/AGENTS.md) — unit tests
- [`tests/IntegrationTests/AGENTS.md`](../tests/IntegrationTests/AGENTS.md) — `WebApplicationFactory<Program>` BDD
- [`tests/Architecture.Tests/AGENTS.md`](../tests/Architecture.Tests/AGENTS.md) — NetArchTest invariants
- [`tests/e2e/AGENTS.md`](../tests/e2e/AGENTS.md) — deployed E2E

---

## Authorization

1. **Authentication first** — JWT Bearer (Entra ID / Auth0 / Cognito / unsigned local for dev) configured in `Program.cs`
2. **Authorization policies** — declarative, named, registered once at startup; no inline role lists scattered across controllers
3. **Tenant Isolation** — every query scoped to the authenticated tenant via a request-scoped service
4. **Deny by Default** — `RequireAuthorization()` on `MapGroup`, `[Authorize]` at controller level, opt-in `[AllowAnonymous]`
5. **Audit Logging** — log every authorization failure and every mutation with correlation IDs

### Pattern: Named Policies

```csharp
// Program.cs — register once
builder.Services.AddAuthorization(options =>
{
    options.AddPolicy("RequireAdminRole", p => p.RequireRole("Admin"));
    options.AddPolicy("RequireOrderRead", p => p.RequireClaim("scope", "orders:read"));
    options.AddPolicy("RequireOrderWrite", p => p.RequireClaim("scope", "orders:write"));
});

// Use by name everywhere
[Authorize(Policy = "RequireAdminRole")]
[HttpDelete("{id:guid}")]
public async Task<IActionResult> DeleteOrder(Guid id, CancellationToken ct)
{
    var tenantId = User.GetTenantId();
    var order = await _orderService.GetByIdAsync(id, tenantId, ct);
    if (order is null)
        return NotFound(); // global ProblemDetails middleware fills the body

    await _orderService.DeleteAsync(id, tenantId, ct);

    OrderLogs.OrderDeleted(_logger, id, User.GetUserId(), tenantId);
    return NoContent();
}
```

### Pattern: Tenant-Scoped Service

```csharp
// Per-request scoped service — never read tenant from a parameter
public interface ICurrentUser
{
    string UserId { get; }
    string TenantId { get; }
    bool IsAuthenticated { get; }
    bool IsInRole(string role);
}

public class CurrentUser(IHttpContextAccessor accessor) : ICurrentUser
{
    private ClaimsPrincipal User => accessor.HttpContext?.User
        ?? throw new InvalidOperationException("No HttpContext");

    public string UserId => User.FindFirstValue(ClaimTypes.NameIdentifier)
        ?? throw new UnauthorizedException();
    public string TenantId => User.FindFirstValue("tenant_id")
        ?? throw new UnauthorizedException();
    public bool IsAuthenticated => User.Identity?.IsAuthenticated ?? false;
    public bool IsInRole(string role) => User.IsInRole(role);
}

// Registration
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<ICurrentUser, CurrentUser>();
```

---

## Error Handling

Use **RFC 7807 `ProblemDetails`** as the error contract. Add a `code` extension for client-side localization. Never expose stack traces to clients.

### Pattern: Global Exception Handler

```csharp
// Program.cs
builder.Services.AddProblemDetails(options =>
{
    options.CustomizeProblemDetails = ctx =>
    {
        ctx.ProblemDetails.Extensions["traceId"] = Activity.Current?.Id ?? ctx.HttpContext.TraceIdentifier;
    };
});
builder.Services.AddExceptionHandler<DomainExceptionHandler>();

var app = builder.Build();
app.UseExceptionHandler();
app.UseStatusCodePages(); // ensures 4xx without bodies still produce ProblemDetails

// DomainExceptionHandler.cs
public class DomainExceptionHandler(IProblemDetailsService problemDetails) : IExceptionHandler
{
    public async ValueTask<bool> TryHandleAsync(
        HttpContext ctx, Exception ex, CancellationToken ct)
    {
        var (status, code) = ex switch
        {
            ValidationException        => (400, "VALIDATION_FAILED"),
            UnauthorizedException      => (401, "AUTH_REQUIRED"),
            ForbiddenException         => (403, "AUTH_FORBIDDEN"),
            NotFoundException nf       => (404, nf.Code),
            ConflictException c        => (409, c.Code),
            BusinessRuleException b    => (422, b.Code),
            DbUpdateConcurrencyException => (409, "DB_CONCURRENCY_CONFLICT"),
            _                          => (500, "INTERNAL_ERROR"),
        };

        ctx.Response.StatusCode = status;
        return await problemDetails.TryWriteAsync(new ProblemDetailsContext
        {
            HttpContext = ctx,
            Exception   = ex,
            ProblemDetails = new ProblemDetails
            {
                Status = status,
                Title  = "An error occurred",
                Type   = $"https://errors.myapp.dev/{code}",
                Extensions = { ["code"] = code }
            }
        });
    }
}
```

### Standard error codes

```
AUTH_REQUIRED, AUTH_FORBIDDEN, RESOURCE_NOT_FOUND,
VALIDATION_FAILED, RATE_LIMITED, DB_CONCURRENCY_CONFLICT,
INTERNAL_ERROR
```

Tests assert against `extensions.code` only — never `title`, `detail`, or human-readable text.

---

## Logging & Telemetry

### Structured Logging via Source Generator

**Always use `[LoggerMessage]`.** Zero-alloc, compile-time checked, unique EventIds, structured by default:

```csharp
public static partial class OrderLogs
{
    [LoggerMessage(EventId = 1001, Level = LogLevel.Information,
        Message = "Order {OrderId} created by {UserId} in tenant {TenantId}")]
    public static partial void OrderCreated(ILogger logger, Guid orderId, string userId, string tenantId);

    [LoggerMessage(EventId = 1002, Level = LogLevel.Warning,
        Message = "Order {OrderId} creation failed: {Reason}")]
    public static partial void OrderCreationFailed(ILogger logger, Guid orderId, string reason);

    [LoggerMessage(EventId = 1003, Level = LogLevel.Information,
        Message = "Order {OrderId} deleted by {UserId} in tenant {TenantId}")]
    public static partial void OrderDeleted(ILogger logger, Guid orderId, string userId, string tenantId);
}

// ✅ Usage
OrderLogs.OrderCreated(_logger, order.Id, userId, tenantId);

// ❌ Forbidden — string interpolation breaks structured logging
_logger.LogInformation($"Order {order.Id} created");
```

### Distributed Tracing

```csharp
private static readonly ActivitySource s_activitySource = new("MyApp.Orders");

public async Task<Order> PlaceOrderAsync(OrderRequest request, CancellationToken ct)
{
    using var activity = s_activitySource.StartActivity("PlaceOrder");
    activity?.SetTag("order.tenant_id", request.TenantId);
    activity?.SetTag("order.item_count", request.Items.Count);

    try
    {
        var order = await _repository.CreateAsync(request, ct);
        activity?.SetTag("order.id", order.Id.ToString());
        return order;
    }
    catch (Exception ex)
    {
        activity?.SetStatus(ActivityStatusCode.Error, ex.Message);
        activity?.RecordException(ex);
        throw;
    }
}
```

### Metrics

```csharp
private static readonly Meter s_meter = new("MyApp.Orders");
private static readonly Counter<long> s_ordersPlaced = s_meter.CreateCounter<long>(
    "app.orders.placed", "orders", "Total orders placed");
private static readonly Histogram<double> s_orderDuration = s_meter.CreateHistogram<double>(
    "app.orders.processing_duration", "ms", "Order processing time");
```

ASP.NET Core also auto-emits standard `http.server.*` metrics via `OpenTelemetry.Instrumentation.AspNetCore` — do not duplicate them.

---

## Architecture Tests

**Enforce layer boundaries at test time, not code-review time.** Use `NetArchTest`.

```csharp
/// <summary>
/// Controllers must never access DbContext directly.
/// They delegate to service classes only.
/// </summary>
[Fact]
public void Controllers_ShouldNot_DependOn_DataLayer()
{
    Types.InAssembly(typeof(Program).Assembly)
        .That().HaveNameEndingWith("Controller")
        .ShouldNot()
        .HaveDependencyOnAny("MyApp.Infrastructure.Data", "Microsoft.EntityFrameworkCore")
        .GetResult().IsSuccessful.Should().BeTrue();
}

/// <summary>
/// All public controllers must be decorated with [ApiController].
/// </summary>
[Fact]
public void Controllers_Must_Have_ApiControllerAttribute()
{
    Types.InAssembly(typeof(Program).Assembly)
        .That().Inherit(typeof(ControllerBase))
        .And().ArePublic()
        .Should().HaveCustomAttribute(typeof(ApiControllerAttribute))
        .GetResult().IsSuccessful.Should().BeTrue();
}

/// <summary>
/// Services must never depend on HTTP types — they are transport-agnostic.
/// </summary>
[Fact]
public void Services_ShouldNot_DependOn_HttpTypes()
{
    Types.InAssembly(typeof(IOrderService).Assembly)
        .That().ResideInNamespaceMatching(@".+\.Services$")
        .ShouldNot()
        .HaveDependencyOnAny(
            "Microsoft.AspNetCore.Mvc",
            "Microsoft.AspNetCore.Http",
            "Microsoft.AspNetCore.Authorization")
        .GetResult().IsSuccessful.Should().BeTrue();
}
```

### What to enforce

| Rule | Why |
|------|-----|
| Controllers/Endpoints → Services only (no DbContext) | Thin transport, thick services |
| Services → no HTTP types | Transport-agnostic business logic |
| Public controllers carry `[ApiController]` | Automatic model validation + `ProblemDetails` |
| Public mutating endpoints carry `[Authorize]` (or explicit `[AllowAnonymous]`) | Deny-by-default |
| Shared/Domain → no Api dependency | Contracts must be standalone |
| All domain telemetry sources registered | Prevent silent instrumentation gaps |

See [`tests/Architecture.Tests/AGENTS.md`](../tests/Architecture.Tests/AGENTS.md) for the full rule catalog.

---

## Domain Telemetry Architecture

**Register domain-specific `ActivitySource` and `Meter` instances, not one catch-all.**

```csharp
public static class ObservabilityDomains
{
    public const string Auth = "MyApp.Auth";
    public const string Orders = "MyApp.Orders";
    public const string Payments = "MyApp.Payments";
    public const string Middleware = "MyApp.Middleware";

    /// <summary>All domains — used by OTel registration to ensure nothing is missed.</summary>
    public static readonly IReadOnlyList<string> All = [Auth, Orders, Payments, Middleware];
}

// Program.cs — register every domain at once
builder.Services.AddOpenTelemetry()
    .ConfigureResource(r => r.AddService("MyApp.Api"))
    .WithTracing(b => b
        .AddSource(ObservabilityDomains.All.ToArray())
        .AddAspNetCoreInstrumentation()
        .AddHttpClientInstrumentation()
        .AddEntityFrameworkCoreInstrumentation()
        .AddOtlpExporter())
    .WithMetrics(b => b
        .AddMeter(ObservabilityDomains.All.ToArray())
        .AddAspNetCoreInstrumentation()
        .AddHttpClientInstrumentation()
        .AddOtlpExporter());
```

Architecture tests verify every domain in `ObservabilityDomains.All` is also registered with both pipelines.

### Pattern: Source-Generated `LoggerMessage` Per Domain

One `partial class` per feature: `OrderLogs`, `AuthLogs`, `PaymentLogs`. Architecture tests verify every feature folder has a `*Logs.cs` and every method has a unique `EventId`.

### Pattern: HttpContext.Items Constants (No Magic Strings)

```csharp
public static class HttpContextKeys
{
    public const string CorrelationId = nameof(CorrelationId);
    public const string TenantId = nameof(TenantId);
    public const string RequestBody = nameof(RequestBody);
}
```

Used by middleware to share request-scoped data. Architecture tests forbid string-literal indexing into `HttpContext.Items`.

### Pattern: BusinessEventsInterceptor

Emit domain counters from EF Core `SaveChanges` — impossible to forget instrumentation:

```csharp
public class BusinessEventsInterceptor : SaveChangesInterceptor
{
    public override ValueTask<int> SavedChangesAsync(
        SaveChangesCompletedEventData eventData, int result, CancellationToken ct)
    {
        if (eventData.Context is not null)
        {
            foreach (var entry in eventData.Context.ChangeTracker.Entries())
            {
                if (entry.State == EntityState.Added)
                    TelemetryMeters.EntityCreated(entry.Entity.GetType().Name);
            }
        }
        return base.SavedChangesAsync(eventData, result, ct);
    }
}
```

---

## Typed Exception Hierarchy

**Services throw typed domain exceptions; the `IExceptionHandler` translates to HTTP responses.** Never throw raw `Exception` or return status codes from services.

```csharp
public class NotFoundException(string code) : Exception { public string Code { get; } = code; }
public class ValidationException(IDictionary<string, string[]> errors) : Exception
{
    public IDictionary<string, string[]> Errors { get; } = errors;
}
public class UnauthorizedException : Exception;
public class ForbiddenException : Exception;
public class ConflictException(string code) : Exception { public string Code { get; } = code; }
public class BusinessRuleException(string code) : Exception { public string Code { get; } = code; }
```

| Exception | HTTP | Error Code |
|-----------|------|------------|
| `NotFoundException` | 404 | Per-instance |
| `ValidationException` | 400 | `VALIDATION_FAILED` |
| `UnauthorizedException` | 401 | `AUTH_REQUIRED` |
| `ForbiddenException` | 403 | `AUTH_FORBIDDEN` |
| `ConflictException` | 409 | Per-instance |
| `BusinessRuleException` | 422 | Per-instance |
| `DbUpdateConcurrencyException` | 409 | `DB_CONCURRENCY_CONFLICT` |
| Unhandled | 500 | `INTERNAL_ERROR` |

The error response itself is `ProblemDetails` (RFC 7807) with `extensions.code` set — see the Error Handling section above.

---

## Health Checks

**Health checks should validate configuration, not just connectivity.** Catch misconfigured deployments at startup.

```csharp
// Program.cs
builder.Services.AddHealthChecks()
    .AddCheck<AuthConfigHealthCheck>("auth-config")
    .AddSqlServer(connectionString, name: "sql", tags: ["ready"])
    .AddCheck("self", () => HealthCheckResult.Healthy(), tags: ["live"]);

var app = builder.Build();
app.MapHealthChecks("/health/live",  new HealthCheckOptions { Predicate = r => r.Tags.Contains("live") });
app.MapHealthChecks("/health/ready", new HealthCheckOptions { Predicate = r => r.Tags.Contains("ready") });

// AuthConfigHealthCheck.cs
public class AuthConfigHealthCheck(IJwtBearerValidator validator, IWebHostEnvironment env) : IHealthCheck
{
    public Task<HealthCheckResult> CheckHealthAsync(HealthCheckContext context, CancellationToken ct)
    {
        var validatorType = validator.GetType().Name;

        if (env.IsProduction() && validatorType.Contains("Unsigned"))
            return Task.FromResult(HealthCheckResult.Unhealthy(
                "CRITICAL: Unsigned JWT validator active in production"));

        return Task.FromResult(HealthCheckResult.Healthy());
    }
}
```

Liveness (`/health/live`) and readiness (`/health/ready`) are separate endpoints by design — Kubernetes uses different probes, and a startup-validation failure should NOT cause pod restarts.

---

## Serialization

Use **MemoryPack** for internal communication; **`System.Text.Json`** for external APIs (configured via `AddJsonOptions`).

```csharp
using MemoryPack;

[MemoryPackable(GenerateType.VersionTolerant)]
public partial class CachedOrder
{
    [MemoryPackOrder(0)] public Guid Id { get; set; }
    [MemoryPackOrder(1)] public string TenantId { get; set; } = string.Empty;
    [MemoryPackOrder(2)] public decimal Total { get; set; }
    [MemoryPackOrder(3)] public List<OrderItem> Items { get; set; } = [];
}

byte[] bytes = MemoryPackSerializer.Serialize(order);
CachedOrder? result = MemoryPackSerializer.Deserialize<CachedOrder>(bytes);
```

### MemoryPack + TypeScript Generation

`[GenerateTypeScript]` keeps client contracts in sync automatically:

```csharp
[MemoryPackable(SerializeLayout.Explicit)]
[GenerateTypeScript]
public partial class OrderDto
{
    [MemoryPackOrder(0)] public Guid Id { get; set; }
    [MemoryPackOrder(1)] public string Name { get; set; } = string.Empty;
    [MemoryPackOrder(2)] public decimal Total { get; set; }
}
// Output: Client/src/generated/memorypack/OrderDto.ts
```

### JSON pipeline configuration

```csharp
builder.Services.ConfigureHttpJsonOptions(o =>
{
    o.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.CamelCase;
    o.SerializerOptions.DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull;
    o.SerializerOptions.Converters.Add(new JsonStringEnumConverter());
});

// Controllers use AddControllers().AddJsonOptions(...) with the same config
```

| Use Case | Format | Reason |
|----------|--------|--------|
| Redis / Cache | MemoryPack | Speed + compact size |
| Message Queues | MemoryPack | High throughput |
| Inter-service RPC | MemoryPack | Low latency |
| Public REST APIs | JSON (`System.Text.Json`) | Browser compatibility |
| Config files | JSON / YAML | Human readable |

---

## Documentation

### XML Documentation + OpenAPI

```csharp
/// <summary>
/// Retrieves all orders for the authenticated tenant.
/// </summary>
/// <remarks>
/// Results are paginated and sorted by CreatedAt descending.
/// Requires <c>orders:read</c> permission.
/// </remarks>
/// <param name="page">Page number (1-indexed).</param>
/// <param name="pageSize">Items per page (max 100).</param>
/// <returns>Paginated list of orders.</returns>
/// <response code="200">Returns the order list.</response>
/// <response code="403">Insufficient permissions.</response>
[HttpGet]
[Authorize(Policy = "RequireOrderRead")]
[ProducesResponseType(typeof(PagedResult<OrderDto>), StatusCodes.Status200OK)]
[ProducesResponseType(typeof(ProblemDetails), StatusCodes.Status403Forbidden)]
public async Task<IActionResult> GetOrders(int page = 1, int pageSize = 20, CancellationToken ct = default)
    => Ok(await _orderService.GetAllAsync(page, pageSize, ct));
```

Enable XML doc generation in the `.csproj`:

```xml
<PropertyGroup>
  <GenerateDocumentationFile>true</GenerateDocumentationFile>
  <NoWarn>$(NoWarn);1591</NoWarn>
</PropertyGroup>
```

---

## OWASP Cheat Sheets (Server-Specific)

In addition to the shared OWASP table, always consult these for backend work:

| Area | Cheat Sheet |
|------|------------|
| **.NET Specific** | `DotNet_Security_Cheat_Sheet.md` |
| **REST APIs** | `REST_Security_Cheat_Sheet.md` |
| **JWT** | `JSON_Web_Token_for_Java_Cheat_Sheet.md` (concepts apply across runtimes) |
| **Authentication** | `Authentication_Cheat_Sheet.md`, `Authorization_Cheat_Sheet.md` |
| **SQL/Database** | `SQL_Injection_Prevention_Cheat_Sheet.md`, `Query_Parameterization_Cheat_Sheet.md` |
| **Microservices** | `Microservices_Security_Cheat_Sheet.md`, `Docker_Security_Cheat_Sheet.md`, `Kubernetes_Security_Cheat_Sheet.md` |
| **Secrets** | `Secrets_Management_Cheat_Sheet.md` |

---

## Server-Side Checklist (Pre-Merge)

- [ ] All endpoints enforce tenant isolation and named-policy authorization (no inline role lists)
- [ ] `[ApiController]` on all controllers; `[Authorize]` (or explicit `[AllowAnonymous]`) on every public endpoint
- [ ] `ProblemDetails` (RFC 7807) error responses with `extensions.code` — no raw exceptions to clients
- [ ] Typed exception hierarchy — services throw domain exceptions, `IExceptionHandler` maps to HTTP
- [ ] Structured logging via `[LoggerMessage]` source generator — no string interpolation
- [ ] OTel tracing spans on all external calls (DB, HTTP, queue) — verify auto-instrumentation isn't disabled
- [ ] RED metrics (rate, errors, duration) for new endpoints
- [ ] Domain-specific `ActivitySource` + `Meter` registered in `ObservabilityDomains` AND in OTel tracer/meter providers
- [ ] Health-check endpoints (`/health/live`, `/health/ready`) tested — including config validation
- [ ] Input validation via FluentValidation with `.WithErrorCode()` on every rule
- [ ] Parameterized queries — no SQL concatenation, no string-built EF Core `FromSqlRaw`
- [ ] No secrets in code, logs, or config files (use User Secrets locally, Key Vault in deployed envs)
- [ ] BDD `.feature` files written before implementation (red → green → refactor)
- [ ] Integration tests run via `WebApplicationFactory<Program>` — no external host required
- [ ] Architecture tests pass (layer boundaries, `[ApiController]` invariants, `[Authorize]` coverage)
- [ ] 90%+ test coverage on new code (enforce it in the project's CI; this staging folder ships no CI)
- [ ] Security headers configured (CSP, X-Content-Type-Options, X-Frame-Options, Strict-Transport-Security)
- [ ] Rate limiting configured for public endpoints (`AddRateLimiter` with named policies)
- [ ] MemoryPack for internal serialization, `System.Text.Json` for public APIs
- [ ] No magic strings — use constants classes (`HttpContextKeys`, `ObservabilityDomains`, error codes)
- [ ] OpenAPI / Swagger generates without warnings; `[ProducesResponseType]` annotations match actual responses

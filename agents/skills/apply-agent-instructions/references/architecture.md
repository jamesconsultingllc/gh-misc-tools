# Template Architecture Reference

## GitHub Org & Repos

| Repo | Purpose | URL |
|------|---------|-----|
| `jamesconsultingllc/template-client` | TypeScript / React / MSAL template | `https://github.com/jamesconsultingllc/template-client` |
| `jamesconsultingllc/template-server` | C# / .NET / Azure Functions template | `https://github.com/jamesconsultingllc/template-server` |
| `jamesconsultingllc/template-library` | C# / NuGet class library template | `https://github.com/jamesconsultingllc/template-library` |
| `jamesconsultingllc/gh-misc-tools` | This repo — scripts, shared master, skills | `https://github.com/jamesconsultingllc/gh-misc-tools` |

## File Layout in Each Template Repo

| Path | What it holds |
|------|---------------|
| `AGENTS.md` | Shared rules. The source is `agents/templates/_shared/AGENTS.md` in gh-misc-tools. `Sync-SharedAgents.ps1` proposes it to each template repo through a pull request, so a template repo can lag behind until that pull request merges. |
| `CLAUDE.md` | Pointer to `AGENTS.md`, for Claude auto-discovery |
| `.github/copilot-instructions.md` | Pointer to `AGENTS.md`, for Copilot Chat auto-discovery |
| `src/AGENTS.md` | Stack-specific rules, different in each template |

## File Purposes

### `AGENTS.md` (root)

Universal shared rules that apply to ALL repos regardless of stack. Topics
include organization identity, the Copilot reviewer reference, vertical
slices, BDD/TDD, session management, security, observability, branching,
pull request review and work tracking. The exact list of sections changes
over time. Always read it from the file itself (see
[Section Headings for Merge Comparison](#section-headings-for-merge-comparison)).

### `src/AGENTS.md` (stack-specific)

Rules unique to the stack type:

**Client** (18KB): React/TS packages, MSAL auth, vertical slice component structure,
MemoryPack DTO generation, accessibility (a11y), localization (i18n), mobile-first
CSS, React Query error boundaries, auth test mocks, pre-merge checklist.

**Server** (27KB): C#/.NET + TypeScript/Cloudflare packages, project structure,
Azure Functions thin-trigger pattern, authorization, error handling, typed exceptions,
structured logging via `[LoggerMessage]`, distributed tracing, architecture tests,
domain telemetry, MemoryPack serialization, health checks, pre-merge checklist.

**Library** (19KB): NuGet golden rule (zero config required to function), IOptions
pattern, multi-targeting, `[LoggerMessage]` source generator, named ActivitySource/Meter,
error codes as constants, FluentValidation with error codes, architecture tests,
NuGet packaging, SemVer, PublicApiAnalyzers, pre-merge checklist.

### `CLAUDE.md` (pointer)

Single line: `Read and follow AGENTS.md at the repository root.`

### `.github/copilot-instructions.md` (pointer)

Single line: `Read and follow AGENTS.md at the repository root.`

## Stack Detection Signals

### Client

| Signal | Weight |
|--------|--------|
| `package.json` has `react`, `next`, `vue`, `angular`, `svelte` | Strong |
| `package.json` has `vite`, `webpack`, `tailwindcss` | Medium |
| `tsconfig.json` exists with `jsx` compiler option | Medium |
| `src/` contains `.tsx` or `.jsx` files | Medium |

### Server

| Signal | Weight |
|--------|--------|
| `*.csproj` references `Microsoft.NET.Sdk.Web` | Strong |
| `*.csproj` references `Microsoft.Azure.Functions.Worker` | Strong |
| `host.json` exists (Azure Functions) | Strong |
| `wrangler.toml` exists (Cloudflare Workers) | Strong |
| `package.json` has `hono`, `@cloudflare/workers-types` | Strong |
| `*.csproj` references ASP.NET Core packages | Medium |

### Library

| Signal | Weight |
|--------|--------|
| `*.csproj` with `Microsoft.NET.Sdk` (no Web/Functions) | Strong |
| `*.csproj` has `<PackageId>` or `<IsPackable>true</IsPackable>` | Strong |
| `*.csproj` has `<GeneratePackageOnBuild>true</GeneratePackageOnBuild>` | Strong |
| `package.json` has `main`/`exports` but no framework deps | Medium |
| Project produces a `.nupkg` or npm package | Medium |

## Section Headings for Merge Comparison

Use `## ` (h2) headings as section boundaries. Do not use a fixed list of
headings: the shared file gains and renames sections over time, and an
outdated list would call shared sections custom.

1. Take the template file you pulled for this run (the selected template
   repo's root `AGENTS.md`, or its `src/AGENTS.md` for stack rules).
2. List every line that starts with `## ` outside fenced code blocks. These
   are the template's sections.
3. Compare the target file's `## ` headings with that list, exactly. A
   heading that matches only when letter case is ignored is not a match: ask
   the user which one to keep.

A heading in the target that is not in the template's list is custom
content and must be preserved.

# Library NuGet Template — GitHub Actions

Reusable GitHub Actions workflows for **.NET class libraries** that publish to **nuget.org** using:

- **NuGet Trusted Publishing** (OIDC) — no long-lived API keys
- **Azure Trusted Signing** (OIDC) — no long-lived signing secrets
- **GitFlow** branching — RC builds from `release/**`, stable builds from version tags on `main`

> Pairs with [`template-library`](https://github.com/jamesconsultingllc/template-library) (the C# / NuGet class library template).

---

## Files

```
.github/workflows/
├── ci.yml        # Build, test, sonar, archive nupkg on every push/PR. No publish.
└── publish.yml   # RC publish on release/**. Stable publish on tag v*.
```

---

## Trigger model (GitFlow)

| Trigger | Version | Publishes? |
|---------|---------|-----------|
| Push/PR to `develop`, `feature/**` | n/a | No — CI only (artifact uploaded) |
| Push to `release/**` | `${VersionPrefix}-rc.${run_number}` | **Yes — RC** to nuget.org |
| Tag `v${VersionPrefix}` on `main` | `${VersionPrefix}` (stable; tag must match project version) | **Yes — stable** to nuget.org |
| `hotfix/*` → merge to `main` → tag `v${VersionPrefix}` | `${VersionPrefix}` (stable; tag must match project version) | Yes — same as tag flow |

> A single `publish.yml` covers both flows. NuGet Trusted Publishing matches the **exact filename**, so one policy is enough.

---

## One-time setup

### 1. Project file

`publish.yml` reads `<VersionPrefix>` from the package `.csproj`. For stable publishes, the `vX.Y.Z` tag must match that project version. Either:

```xml
<PropertyGroup>
  <VersionPrefix>2.0.0</VersionPrefix>
</PropertyGroup>
```

…or use `<Version>` directly. Bump this for every release, tag stable releases as `v<VersionPrefix>`, and let release branches append the RC suffix automatically.

### 2. NuGet Trusted Publishing policy

Go to **[nuget.org/account/trustedpublishing](https://www.nuget.org/account/trustedpublishing)** → **Add policy**:

| Field | Value |
|-------|-------|
| Repository owner | _(your GitHub org/user)_ |
| Repository | _(your repo name)_ |
| Workflow file | `publish.yml` |
| Environment | `release` |

> **Private repos:** the policy is "temporarily active" for 7 days — becomes permanent after the first successful publish. Publish within 7 days.

### 3. GitHub repo: environment + secrets/variables

**Settings → Environments → New environment → `release`**

Recommended: enable **Required reviewers** to gate publishes.

> ⚠️ Required reviewers on the `release` environment gate **every** publish that uses this workflow — both RC publishes (push to `release/**`) and stable publishes (tag `v*`). If you only want to gate stable publishes, either:
>
> - split the publish job into two environments (e.g. `release-rc` without reviewers and `release-stable` with reviewers — note this requires two NuGet Trusted Publishing policies, since the policy matches on environment name), **or**
> - skip the environment gate and rely on branch protection / tag-protection rules to control who can push `release/**` and `v*` refs.

#### Environment **secret**

| Name | Value |
|------|-------|
| `NUGET_USER` | Your nuget.org **profile name** (NOT email) |

#### Repo **variables** (Settings → Secrets and variables → Actions → Variables)

| Name | Description |
|------|-------------|
| `AZURE_CLIENT_ID` | Client ID of the user-assigned managed identity used for signing |
| `AZURE_TENANT_ID` | Entra tenant ID |
| `AZURE_SUBSCRIPTION_ID` | Subscription containing the Trusted Signing account |
| `TRUSTED_SIGNING_ACCOUNT` | e.g. `jc-ts-account` |
| `TRUSTED_SIGNING_PROFILE` | e.g. `Code-Signing` |
| `TRUSTED_SIGNING_ENDPOINT` | Region endpoint, e.g. `https://wcus.codesigning.azure.net/` |
| `SIGN_TOOL_VERSION` | _(optional)_ Override the pinned `dotnet sign` version |

> **Region note:** The `TRUSTED_SIGNING_ENDPOINT` host must match the region of the Trusted Signing account
> (e.g. `eus`, `wus2`, `wcus`). Wrong region → `403 Forbidden` from the signing endpoint.

#### Optional Sonar variables (CI only)

| Name | Description |
|------|-------------|
| `SONAR_PROJECT_KEY` _(repo var)_ | If set, CI runs SonarCloud analysis |
| `SONAR_ORG` _(repo var)_ | SonarCloud org slug |
| `SONAR_TOKEN` _(repo secret)_ | SonarCloud token |

### 4. Azure: federated credential on the signing managed identity

On the user-assigned managed identity (e.g. `jc-azure-signing-mi`):

| Field | Value |
|-------|-------|
| Issuer | `https://token.actions.githubusercontent.com` |
| Subject | `repo:<OWNER>/<REPO>:environment:release` |
| Audience | `api://AzureADTokenExchange` |

The MI must have the **Artifact Signing Certificate Profile Signer** role scoped to the Trusted Signing **certificate profile** (least privilege), not the whole account.
(Older subscriptions may show this as `Trusted Signing Certificate Profile Signer` — same role, pre-rebrand name.)

> Full signing infrastructure walkthrough (account, profile, RBAC, region selection)
> lives in [`docs/azure-artifact-signing-setup.md`](../../../docs/azure-artifact-signing-setup.md) at the repo root.

---

## Deploying the template

Copy both workflow files into your repo:

```sh
mkdir -p .github/workflows
cp <gh-misc-tools>/agents/templates/library-nuget/.github/workflows/*.yml .github/workflows/
```

Then customize:

1. `ci.yml` — adjust `dotnet-version` to match your `<TargetFrameworks>`.
2. `publish.yml` — set `PACKAGE_PROJECT` to your packable library `.csproj` if your repo has multiple projects.

---

## Verification checklist

- [ ] Push a commit to `develop` — CI green, nupkg artifact attached
- [ ] Open a PR — CI runs against the merge ref
- [ ] Push `release/X.Y.Z` branch — RC published, signed
  - `nuget.exe verify -Signatures` shows valid Author signature with timestamp
  - `https://www.nuget.org/packages/<id>` lists `X.Y.Z-rc.N`
- [ ] Tag `vX.Y.Z` on `main` — stable published, signed, GitHub Release created

---

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `NuGet/login` returns 403 | `id-token: write` missing | Already in template — don't remove |
| "no matching policy" | Workflow filename mismatch | Filename on nuget.org must be exactly `publish.yml` |
| `azure/login` fails | Federated credential subject doesn't match | Subject must be `repo:OWNER/REPO:environment:release` (case-sensitive) |
| `sign` step fails with `Forbidden` | MI missing role on the Trusted Signing certificate profile | Assign `Artifact Signing Certificate Profile Signer` scoped to the certificate profile (older subscriptions may still expose the legacy alias `Trusted Signing Certificate Profile Signer`) |
| Push fails with `409 Conflict` | Re-running same version | `--skip-duplicate` is already set; bump `VersionPrefix` |
| Policy stuck "temporarily active" | Private repo, no successful publish yet | Publish within 7 days of policy creation |

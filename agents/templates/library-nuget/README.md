# Library NuGet Template — GitHub Actions

A single consolidated GitHub Actions workflow for **.NET class libraries** that publish to **nuget.org** using:

- **NuGet Trusted Publishing** (OIDC) — no long-lived API keys
- **Azure Trusted Signing** (OIDC) — no long-lived signing secrets, automatic cert rotation
- **GitFlow** branching — RC builds from `release/**`, stable builds from `v*` tags
- **Nerdbank.GitVersioning** (NBGV) — single source of truth for version numbers
- **Leaf signing-cert artifact** — per-run `.cer` artifact for quick nuget.org re-registration when the cert rotates

> Pairs with [`template-library`](https://github.com/jamesconsultingllc/template-library) (the C# / NuGet class library template).

---

## Files

```
.github/workflows/
└── ci.yml        # Build/test on every push/PR + RC publish on release/** + stable publish on tag v*
```

NuGet Trusted Publishing matches the **exact workflow filename**, so one file owns build, RC publish, and stable publish.

---

## Trigger model (GitFlow Pattern B)

| Trigger | Published version | Job(s) that run |
|---------|-------------------|-----------------|
| Push/PR to `develop`, `main`/`master`, `feature/**`, `hotfix/**` | Nothing is published. `build-test` uploads an inspection package (see below) | `build-test` only |
| Push to `release/**` | NBGV → `<major>.<minor>.<patch>-rc.<height>` | `build-test` + `publish-rc` |
| Tag `v<MAJOR>.<MINOR>.<PATCH>` | git tag (must equal NBGV-computed version) | `build-test` + `publish-stable` |
| `hotfix/*` → merge → tag `v*` | Same as tag flow | Same as tag flow |

Only `publish-rc` and `publish-stable` read the version from NBGV (`dotnet nbgv get-version`)
and stamp it with `-p:Version` and `-p:PackageVersion`. Only their packages are signed and
published.

Every `build-test` run also uploads an unsigned inspection package, the `nupkg-<run_number>`
artifact. It passes only `-p:VersionSuffix=ci.<run_number>`. The .NET SDK uses that suffix only
to build its default version, so anything that sets the version replaces it: the
Nerdbank.GitVersioning MSBuild package does (for example a `PackageReference` in
`Directory.Build.props`; the `nbgv` tool alone does not), and so does a `<Version>` or
`<PackageVersion>` in the project. The inspection package gets:

| `build-test` builds | Project without the NBGV package | Project with the NBGV package |
|---------------------|----------------------------------|-------------------------------|
| A ref that `publicReleaseRefSpec` does not list (with the `version.json` below: `develop`, `feature/**`, a pull request) | `<VersionPrefix>-ci.<run_number>`, for example `1.0.0-ci.42` | NBGV's version with the commit id and no `-ci` suffix, for example `1.1.0-alpha.3.g664215c3f2` |
| A ref that it lists (`main`/`master`, `release/**`, `hotfix/**`, a `v*` tag) | `<VersionPrefix>-ci.<run_number>`, for example `1.0.0-ci.42` | The release version of that commit, with no commit id: for example `1.0.0-rc.3` on `release/1.0.0`, the version `publish-rc` publishes, and `1.0.0` on `main` or tag `v1.0.0`, the version `publish-stable` publishes |

So with the NBGV package, an inspection package from a listed ref has a release version, and only
its missing signature shows that it was not published. Take packages from nuget.org or from a
publish job's `published-<version>` artifact, never from `nupkg-<run_number>`.

**Validation guards** the stable job enforces:

- Tag matches `^v\d+\.\d+\.\d+$` (no `-rc`, no metadata)
- `dotnet nbgv get-version` on the checked-out tag commit equals the tag version exactly (no `-g<sha>` suffix)
- Tag commit is reachable from `$STABLE_BRANCH` (so a stray tag on a feature branch cannot ship)

For NBGV to compute a tag-equal version, **`version.json` must list tags in `publicReleaseRefSpec`**:

```jsonc
{
  "publicReleaseRefSpec": [
    "^refs/heads/main$",         // or master
    "^refs/heads/release/.*$",
    "^refs/heads/hotfix/.*$",
    "^refs/tags/v\\d+\\.\\d+\\.\\d+$"
  ]
}
```

---

## One-time setup

### 1. Versioning: NBGV

Install Nerdbank.GitVersioning as a **local** tool (so CI uses the same version):

```sh
dotnet new tool-manifest        # if .config/dotnet-tools.json doesn't exist yet
dotnet tool install nbgv
```

Commit `.config/dotnet-tools.json`. Then create `version.json` **alongside your `Directory.Build.props`** — typically `src/version.json` in this template's layout, or at the repo root if you ship a single-project library without a `src/` folder. The location must match `NBGV_PROJECT_PATH` in `ci.yml` (default: `src`). The `$schema` below is the raw form of the upstream [version.schema.json](https://github.com/dotnet/Nerdbank.GitVersioning/blob/main/src/NerdBank.GitVersioning/version.schema.json).

```jsonc
{
  "$schema": "https://raw.githubusercontent.com/dotnet/Nerdbank.GitVersioning/main/src/NerdBank.GitVersioning/version.schema.json",
  "version": "1.0.0-rc.{height}",
  "publicReleaseRefSpec": [
    "^refs/heads/main$",
    "^refs/heads/release/.*$",
    "^refs/heads/hotfix/.*$",
    "^refs/tags/v\\d+\\.\\d+\\.\\d+$"
  ],
  "nugetPackageVersion": { "semVer": 2 }
}
```

**Version-bump cadence** (matters for the stable-tag check):

| Branch | `version.json` "version" |
|--------|--------------------------|
| `develop` | `<next-minor>.0-alpha.{height}` |
| `release/<X.Y.Z>` | `<X>.<Y>.<Z>-rc.{height}` |
| `master`/`main` (bump pull request after the release merges) | `<X>.<Y>.<Z>` |
| `hotfix/<X.Y.Z+1>` | `<X>.<Y>.<Z+1>-rc.{height}` |

Nothing bumps the version for you. `git flow release finish` does not edit
`version.json`, and this template ships no hook that does. Bump it yourself
in its own commit before tagging:

1. Merge the `release/<X.Y.Z>` pull request into `main`.
2. Set `"version": "<X>.<Y>.<Z>"` on a short branch from the fetched
   `origin/main`, commit only `version.json`, and merge it through a pull
   request. Do not push this change to `release/**`: `publish-rc` fails on a
   version without `-rc`.
3. Tag the merged bump commit `v<X>.<Y>.<Z>` (an authorized maintainer). NBGV
   reads `version.json` from the tagged commit, and `publish-stable` checks
   that the tag equals that version.
4. Back-merge `main` into `develop` through a pull request. Make the merge on
   a short branch from the fetched `origin/develop` (never on `main`). In
   `version.json`, keep only `develop`'s own `"version"` value and merge the
   other fields normally; release step 5 in the shared `AGENTS.md` shows
   how. Merge the pull request with a merge commit.

The shared `AGENTS.md` (GitFlow Branching) has the full release steps.

### 2. NuGet Trusted Publishing policy

Go to **[nuget.org/account/trustedpublishing](https://www.nuget.org/account/trustedpublishing)** → **Add policy**:

| Field | Value |
|-------|-------|
| Repository owner | _(your GitHub org/user)_ |
| Repository | _(your repo name)_ |
| Workflow file | `ci.yml` |
| Environment | `release` |

> **Private repos:** the policy is "temporarily active" for 7 days — becomes permanent after the first successful publish.

### 3. GitHub repo: environment + secrets/variables

**Settings → Environments → New environment → `release`**

#### Deployment branch policies

Add three policies (Settings → Environments → release → Deployment branches):

| Type | Pattern | Why |
|------|---------|-----|
| `branch` | `master` (or `main`) | Stable tag run does a `merge-base --is-ancestor` against this |
| `branch` | `release/*` | RC publish runs from these |
| `tag` | `v*` | **Often forgotten.** Without this, the tag-triggered run dies with `Tag v… is not allowed to deploy to release` before the approval prompt ever appears |

Recommended: also enable **Required reviewers** to gate publishes (applies to both RC and stable; see split-env note below).

> ⚠️ Required reviewers on the `release` environment gate **every** publish. If you only want to gate stable publishes, either:
>
> - split into `release-rc` (no reviewers) and `release-stable` (reviewers) — each needs its own NuGet Trusted Publishing policy, and you'll need to set per-job `environment:` accordingly, **or**
> - skip the reviewer gate and rely on branch / tag protection rules to control who can push `release/**` and `v*` refs.

#### Environment **secret**

| Name | Value |
|------|-------|
| `NUGET_USER` | Your nuget.org **profile name** (NOT email) of the trust-policy creator |

#### Environment / repo **secrets** (Azure OIDC)

| Name | Description |
|------|-------------|
| `AZURE_CLIENT_ID` | Client ID of the user-assigned managed identity used for signing |
| `AZURE_TENANT_ID` | Entra tenant ID |
| `AZURE_SUBSCRIPTION_ID` | Subscription containing the Trusted Signing account |

#### Repo **variables** (Settings → Secrets and variables → Actions → Variables)

| Name | Description |
|------|-------------|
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

Copy the workflow file into your repo:

```sh
mkdir -p .github/workflows
cp <gh-misc-tools>/agents/templates/library-nuget/.github/workflows/ci.yml .github/workflows/
```

Then customize the `env:` block at the top of `ci.yml`:

```yaml
env:
  PACKAGE_PROJECT: src/MyLibrary/MyLibrary.csproj      # your packable .csproj
  SOLUTION:        src/MyLibrary.sln                   # your solution
  STABLE_BRANCH:   main                                # main or master
  NBGV_PROJECT_PATH: src                               # dir containing version.json (often '.' or 'src')
```

Also adjust the `dotnet-version:` lists (three places — once per job) to match your `<TargetFrameworks>`.

---

## Signing-cert artifact (cert rotation lifeline)

Azure Trusted Signing rotates the leaf certificate every ~3 days. When it rotates, nuget.org will refuse to validate the next publish until you register the new leaf's SHA-256 fingerprint on your nuget.org account.

Each publish job uploads these artifacts:

| Artifact name | Contents | When it is uploaded | Retention |
|---------------|----------|---------------------|-----------|
| `signing-cert-<version>` | Leaf `.cer` (DER) | After signing, **before** the push. The job fails if the file is missing. A re-run replaces it with the certificate that attempt used. | 90 days |
| `published-<version>` | Signed `.nupkg` | After a successful push | 90 days |

Before the push, the job also runs `dotnet nuget verify --all` on every package. A package that fails this check is never pushed.

The cert is also attached to the GitHub Release on stable publishes, and the job summary prints subject / issuer / SHA-256 / validity.

There are two different failures. Check which one you have.

**1. The push step fails (nuget.org rejects the upload).** The job turns red at **Push to nuget.org**. nuget.org checks at upload time that the package is signed with a certificate registered to an owner, so an unregistered certificate fails here. Nothing was published for that package. The job summary explains the next steps:

1. Download `signing-cert-<version>` from this run's artifacts. It was uploaded before the push, so it is there even though the job failed.
2. Go to <https://www.nuget.org/account/Certificates> and register the `.cer` file.
3. Re-run the failed job. `--skip-duplicate` skips any package that nuget.org already accepted. The re-run signs again and replaces the `signing-cert` artifact with the certificate it used. If that certificate is newer, register it too.

The job summary of the push lists which packages nuget.org accepted and which it already had. A package it already had was not pushed again: the copy this run signed is not the file nuget.org serves. On a stable tag, the GitHub Release is created only when the run pushed every package itself. Otherwise the summary says so; create the release by hand if it is missing.

**2. The push succeeds, then nuget.org validation fails later.** The workflow is green. nuget.org validates and indexes packages after upload, which usually takes under 15 minutes. Check the package status under **Manage packages** on nuget.org. If validation fails, follow the error shown there. If the package is not published within an hour, use **Contact support** on the package page. The run's `signing-cert` artifact is available here too.

No more unzipping `.nupkg`s and parsing `.signature.p7s` by hand.

---

## Verification checklist

- [ ] Merge a pull request into `develop` (or push a `feature/**` branch) — CI green, `nupkg-<run>` and `test-results-<run>` artifacts attached
- [ ] Open a PR — CI runs against the merge ref
- [ ] Push `release/X.Y.Z` branch — RC published, signed, `signing-cert-X.Y.Z-rc.N` artifact present
  - `dotnet nuget verify *.nupkg` shows valid Author signature with timestamp
  - <https://www.nuget.org/packages/{id}> lists `X.Y.Z-rc.N`
- [ ] Tag `vX.Y.Z` on `$STABLE_BRANCH` — stable published, signed, GitHub Release created with `.nupkg` + `.cer` attached

---

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `Tag v… is not allowed to deploy to release` | Release env missing `tag: v*` deployment branch policy | Add tag policy (see step 3 above) |
| `Tag v<X.Y.Z> does not match nbgv-computed version` | `version.json` on `$STABLE_BRANCH` not bumped to `X.Y.Z` before tagging, **or** tags not in `publicReleaseRefSpec` | Bump `version.json` to the bare version (`X.Y.Z`) **and** ensure `publicReleaseRefSpec` includes `^refs/tags/v\\d+\\.\\d+\\.\\d+$`. Re-tag if necessary. |
| `Expected RC version on release/* branch` | `version.json` on `release/*` doesn't end in `-rc` | Set `"version": "X.Y.Z-rc.{height}"` on release branches |
| `NuGet/login` returns 403 | `id-token: write` missing | Already in template — don't remove |
| `no matching policy` on push | Workflow filename mismatch | Filename on nuget.org must be exactly `ci.yml` |
| `azure/login` fails | Federated credential subject doesn't match | Subject must be `repo:OWNER/REPO:environment:release` (case-sensitive) |
| `sign` step fails with `Forbidden` | MI missing role on the Trusted Signing certificate profile | Assign `Artifact Signing Certificate Profile Signer` scoped to the certificate profile (older subscriptions may still expose the legacy alias `Trusted Signing Certificate Profile Signer`) |
| **Push to nuget.org** fails: package signed with a certificate that is not registered | Trusted Signing leaf rotated | Download this run's `signing-cert-<version>` artifact (uploaded before the push), register it at <https://www.nuget.org/account/Certificates>, then re-run the failed job |
| Push succeeded, but nuget.org later shows the package as failed validation | Problem found during nuget.org's validation after upload | Follow the error under **Manage packages** on nuget.org; use **Contact support** on the package page if it is unclear |
| **Verify package signatures** fails | Package unsigned, or signature or timestamp invalid | Check the **Sign nupkg(s)** step output; nothing was pushed |
| Push fails with `409 Conflict` | Re-running same version | `--skip-duplicate` is already set; bump `version.json` and retag |
| Policy stuck "temporarily active" | Private repo, no successful publish yet | Publish within 7 days of policy creation |
| `Node.js 20 actions are deprecated` warning | Old runner default | Already mitigated via `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24` env var; will become redundant once all referenced actions are Node24-native |

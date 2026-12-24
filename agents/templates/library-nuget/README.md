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

### Permissions and secrets

Every job starts read-only. No checkout keeps the token in `.git/config` (`persist-credentials: false`). Values reach scripts through quoted environment variables, never pasted into the script text.

| Job | Runs when | Permissions | Secrets it can use |
|-----|-----------|-------------|--------------------|
| `build-test` | Every push, pull request and manual run | `contents: read` | `SONAR_TOKEN`, only on pushes to this repo's branches, only in the two Sonar steps |
| `publish-rc` | Push to `release/**` | `contents: read`, `id-token: write`, in the `release` environment | Azure IDs and `NUGET_USER`. The short-lived NuGet key from OIDC goes to the push step as an environment variable |
| `publish-stable` | Tag `v*` | Same as `publish-rc` | Same as `publish-rc` |
| `github-release` | After `publish-stable` succeeds | `contents: write` only. It checks out nothing and runs no repository code | None. It downloads the signed package and certificate artifacts |

### Runners

| Repository | Where jobs run |
|------------|----------------|
| Public | GitHub-hosted runners, the defaults in `ci.yml` (`ubuntu-latest` and `windows-latest`). They are free for public repositories and start clean for every job. |
| Private | Self-hosted runners where it is safe, because hosted minutes are billed. Set the repository variable `LINUX_RUNNER` (for `build-test`) or `WINDOWS_RUNNER` (for the publish jobs) to a JSON runner label, for example `["self-hosted","linux"]`. |

`ci.yml` cannot keep a self-hosted runner safe by itself. A pull request runs the workflow file from its own branch, so a pull request from a fork can rewrite `runs-on` and reach any runner the repository may use. GitHub's settings are what protect the runners:

- Give no public repository a self-hosted runner. Limit each organization runner group to selected repositories (and, where your plan offers it, to selected workflows at a protected ref). Runner groups are closed to public repositories by default; keep them so.
- In a private repository, leave **Run workflows from fork pull requests** off, or turn on **Require approval for fork pull request workflows** and approve a run only after reading its changes, `.github/workflows` included. In a public repository, require approval for all outside contributors.

Within those settings, whatever the variables say:

- `build-test` sends a pull request whose branch is not in this repository to a GitHub-hosted runner. That covers forks, and a pull request whose source repository was deleted. It is a convenience for approved runs, not a guard: the pull request can edit the condition.
- `github-release` always runs on a GitHub-hosted runner. It holds the only token that can write releases, and a shared self-hosted runner may have run pull request code in `build-test` first.
- `build-test` on a self-hosted runner still runs code from every branch and same-repository pull request, including dependency updates. Store no other secrets on that runner: the only one the job gets is `SONAR_TOKEN`, on pushes. Do not share the runner with the publish jobs.
- `publish-rc` and `publish-stable` get a token that can sign and publish. Point `WINDOWS_RUNNER` at a self-hosted runner only if it is dedicated to trusted release jobs (ephemeral, or running nothing else). Otherwise leave it unset, and say why in a comment next to `runs-on`.

### Tool versions

`ci.yml` pins its tools. Each version was read from its official source before it was pinned: the
.NET release index for the SDK, and nuget.org for the tools.

| Tool | Version | Where |
|------|---------|-------|
| .NET SDK | `10.0.x` (LTS) | `dotnet-version:` in each job. It builds older target frameworks too. .NET 8 and 9 reached end of support on 10 November 2026; add a runtime only if you must still test on one |
| SonarScanner for .NET | `12.2.0` | `SONAR_SCANNER_VERSION` |
| Sign CLI (Microsoft, `github.com/dotnet/sign`) | `0.9.1-beta.26608.1` | `SIGN_CLI_VERSION` |
| NBGV | `3.10.94` | your `.config/dotnet-tools.json` |

Microsoft's Sign CLI has no stable release yet, so the template pins an exact Microsoft build. The
stable `sign` 1.x package on nuget.org is a different author's tool. Never install `sign` without an
exact `--version`. `--prerelease` alone also picks that package, because 1.x is the highest version.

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
artifact. Its build and pack pass `-p:PublicRelease=false` and `-p:VersionSuffix=ci.<run_number>`.
The Nerdbank.GitVersioning MSBuild package (for example a `PackageReference` in
`Directory.Build.props`; the `nbgv` tool alone does not change the build) sets the version itself
and ignores the suffix, and `PublicRelease=false` makes it add the commit id on every ref, even one
that `publicReleaseRefSpec` lists. The .NET SDK uses the suffix only to build its default
version, so a `<Version>` or `<PackageVersion>` in the project replaces it too. The inspection
package gets:

| `build-test` builds | Project without the NBGV package | Project with the NBGV package |
|---------------------|----------------------------------|-------------------------------|
| A ref that `publicReleaseRefSpec` does not list (with the `version.json` below: `develop`, `feature/**`, a pull request) | `<VersionPrefix>-ci.<run_number>`, for example `1.0.0-ci.42` | NBGV's version with the commit id, for example `1.1.0-alpha.3.g664215c3f2` |
| A ref that it lists (`main`/`master`, `release/**`, `hotfix/**`, a `v*` tag) | `<VersionPrefix>-ci.<run_number>`, for example `1.0.0-ci.42` | NBGV's version with the commit id, for example `1.0.0-rc.3.g3a89cbcd1e` on `release/1.0.0`, where `publish-rc` publishes `1.0.0-rc.3`, and `1.0.0-g3a89cbcd1e` on `main` or tag `v1.0.0`, where `publish-stable` publishes `1.0.0` |

A project that sets `<Version>` or `<PackageVersion>` itself gets that version on every ref.
Otherwise no inspection package has the version of a published package. Take packages from
nuget.org or from a publish job's `published-<version>` artifact, never from `nupkg-<run_number>`.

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
dotnet tool install nbgv --version 3.10.94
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
| `TRUSTED_SIGNING_ACCOUNT` | Signing account name, e.g. `my-signing-account` |
| `TRUSTED_SIGNING_PROFILE` | Certificate profile name, e.g. `my-certificate-profile` |
| `TRUSTED_SIGNING_ENDPOINT` | Region endpoint, e.g. `https://wcus.codesigning.azure.net/` |
| `LINUX_RUNNER` | _(optional, private repos)_ JSON runner label for `build-test` (see [Runners](#runners)) |
| `WINDOWS_RUNNER` | _(optional, private repos)_ JSON runner label for the publish jobs (see [Runners](#runners)) |

The signing variables keep the service's former name (Trusted Signing). The workflow passes them to
the Sign CLI's `code artifact-signing` command. The Sign CLI version is pinned in `ci.yml`
(`SIGN_CLI_VERSION`); there is no override variable.

> **Region note:** The `TRUSTED_SIGNING_ENDPOINT` host must match the region of the Trusted Signing account
> (e.g. `eus`, `wus2`, `wcus`). Wrong region → `403 Forbidden` from the signing endpoint.

#### Optional Sonar variables (CI only)

| Name | Description |
|------|-------------|
| `SONAR_PROJECT_KEY` _(repo var)_ | If set, CI runs SonarCloud analysis on pushes to this repo's branches. Pull requests, tags and manual runs skip Sonar and never get the token |
| `SONAR_ORG` _(repo var)_ | SonarCloud org slug |
| `SONAR_TOKEN` _(repo secret)_ | SonarCloud token |

### 4. Azure: federated credential on the signing managed identity

On the user-assigned managed identity (e.g. `my-signing-identity`):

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

The .NET 10 SDK in `dotnet-version:` builds every target framework in `<TargetFrameworks>`. Add a
runtime there only if you must run tests on an older target (see [Tool versions](#tool-versions)). If
the repository is private, also read [Runners](#runners).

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
| **Create GitHub Release** fails with `403` | The organization or repository limits the workflow token to read | Allow the `github-release` job to write contents, or create the release by hand from the `published-<version>` artifact. The package is already on nuget.org |
| Push fails with `409 Conflict` | Re-running same version | `--skip-duplicate` is already set; bump `version.json` and retag |
| Policy stuck "temporarily active" | Private repo, no successful publish yet | Publish within 7 days of policy creation |
| `Node.js 20 actions are deprecated` warning | An action still declares Node.js 20 (`Azure/login` 2.3.2 does) | Already handled by the `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24` env var; remove it once every action declares node24 |
| Sign step prints `The trusted-signing command is obsolete` | An old workflow copy calls `sign code trusted-signing` | Use `sign code artifact-signing` with the `--artifact-signing-*` switches, as `ci.yml` does |

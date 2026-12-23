# Azure Artifact Signing — Pipeline Setup

How to wire an Azure DevOps pipeline (or any CI) to sign NuGet packages with **Azure Artifact Signing** (formerly Trusted Signing) using workload-identity federation. No long-lived secrets.

This is a generic guide. Substitute your own tenant/subscription/account/profile names where shown.

---

## What & Why

**Azure Artifact Signing** is Microsoft's managed code-signing service. Certificates live in Azure, never on a build agent. Signing requests are authenticated with Entra ID, so pipelines need no client secret.

**Why migrate from `NuGetKeyVaultSignTool`:**
- `NuGetKeyVaultSignTool` is deprecated and unmaintained.
- The old flow stored an Entra app `ClientSecret` in an ADO variable group — a long-lived secret on disk.
- Artifact Signing uses workload-identity federation (OIDC): ADO trades a short-lived federated token for an Azure access token. Zero secrets in the repo or pipeline.

---

## Naming & Region Notes

- The service was rebranded **Trusted Signing → Artifact Signing**. Underlying ARM resources still live under the `Microsoft.CodeSigning` namespace.
- The **role** name was renamed too: use `Artifact Signing Certificate Profile Signer` (not the older `Trusted Signing Certificate Profile Signer`, which no longer exists in some subscriptions).
- The **ADO task** was renamed: use `ArtifactSigning@1` from publisher `VisualStudioClient`. The old `TrustedSigning@0` task is deprecated.
- The **signing endpoint host must match the account's Azure region**, e.g.:
  | Region | Endpoint |
  |---|---|
  | East US | `https://eus.codesigning.azure.net/` |
  | West US 2 | `https://wus2.codesigning.azure.net/` |
  | West Central US | `https://wcus.codesigning.azure.net/` |
  | West Europe | `https://weu.codesigning.azure.net/` |
  | North Europe | `https://neu.codesigning.azure.net/` |

  Wrong region → `403 Forbidden`.
- Microsoft's free timestamp server: `http://timestamp.acs.microsoft.com` (no rate limits, RFC 3161).

---

## Prerequisites

- An Azure subscription where you can create a **Code Signing Account** and **Certificate Profile**.
- Owner / User Access Administrator on that subscription (or at least on the cert profile resource) so you can grant RBAC.
- An Azure DevOps organization + project with **Project Administrator** rights.
- The owner of the Code Signing Account must complete **Identity Verification** in the Azure portal once before any signing succeeds (publisher validation for the certificate). Done once per account.

---

## One-Time Setup

### 1. Install the marketplace extension

In your ADO organization, install **Artifact Signing** by `VisualStudioClient`:

<https://marketplace.visualstudio.com/items?itemName=VisualStudioClient.ArtifactSigning>

This makes `ArtifactSigning@1` available in YAML.

### 2. Create the ARM service connection

ADO → **Project settings** → **Service connections** → **New service connection**:

- Type: **Azure Resource Manager**
- Authentication: **Workload Identity federation (automatic)** — Microsoft's recommended path; no secrets to rotate.
- Subscription: the one containing your Code Signing Account.
- Resource group: optional but recommended (scopes the SP tighter).
- Name: e.g. `myorg-azure-signing`.
- Grant access permission to all pipelines: **off**. Authorize only the pipeline that signs: open the
  connection's **Security** page and add that pipeline under **Pipeline permissions**. Then add a
  **Branch control** check under **Approvals and checks** so only your release branches can use it.

ADO auto-creates an Entra **app registration** in your tenant and federates it to ADO via OIDC.

> **Important:** the GUID shown in the workload-identity *Subject identifier* (the trailing GUID after `.../sc/<scope>/`) is the **service connection / federated credential ID**, not the Application (client) ID of the auto-created app reg. The two are different. The App ID is shown separately on the service-connection details page.

### 3. Find the Application (client) ID

On the service-connection details page, click **Manage App registration** to open the auto-created Entra app — the **Application (client) ID** is at the top.

Or list it from the CLI by name (the auto-generated app is named `<org>-<project>-<credentialId>`):

```bash
az ad app list \
  --filter "startswith(displayName,'<your-ado-org>')" \
  --query "[].{name:displayName, appId:appId}" -o table
```

### 4. Grant the signing role

Scope the role to the **certificate profile**, not the whole account. Replace placeholders:

```bash
APP_ID="<application-client-id>"
SUB_ID="<subscription-id>"
RG="<resource-group>"
ACCOUNT="<code-signing-account-name>"
PROFILE="<certificate-profile-name>"

SCOPE="/subscriptions/$SUB_ID/resourceGroups/$RG/providers/Microsoft.CodeSigning/codeSigningAccounts/$ACCOUNT/certificateProfiles/$PROFILE"

az role assignment create \
  --role "Artifact Signing Certificate Profile Signer" \
  --assignee "$APP_ID" \
  --scope "$SCOPE"
```

If you get *"Cannot find user or service principal in graph database"*, the SP for the new app reg hasn't replicated yet — wait ~60 s and retry, or run `az ad sp create --id $APP_ID` first.

### 5. Confirm Identity Verification

Azure portal → your Code Signing Account → **Identity Verification**. Must be `Completed`. The first signing call will return a permission error otherwise.

---

## Pipeline YAML

### What to remove (legacy `NuGetKeyVaultSignTool` flow)

```yaml
variables:
  - group: 'Code Signing'   # holds ApplicationId / ClientSecret — delete

# delete both of these:
- task: DotNetCoreCLI@2
  displayName: Install NuGetKeyVaultSignTool
  inputs:
    command: 'custom'
    custom: 'tool'
    arguments: 'install --tool-path . NuGetKeyVaultSignTool'

- task: PowerShell@2
  displayName: Running NuGetKeyVaultSign
  inputs:
    targetType: 'inline'
    script: |
      .\NuGetKeyVaultSignTool sign ./bin/$(buildConfiguration)/*.nupkg `
        --file-digest "sha256" `
        --timestamp-rfc3161 "http://ts.ssl.com" `
        --timestamp-digest "sha256" `
        --azure-key-vault-url "..." `
        --azure-key-vault-tenant-id "..." `
        --azure-key-vault-client-id "$(ApplicationId)" `
        --azure-key-vault-client-secret "$(ClientSecret)" `
        --azure-key-vault-certificate "..."
```

### What to add

After your `dotnet pack` step:

```yaml
- task: ArtifactSigning@1
  displayName: 'Sign nupkg with Azure Artifact Signing'
  inputs:
    AzureServiceConnectionName: '<service-connection-name>'   # e.g. myorg-azure-signing
    Endpoint: 'https://<region-prefix>.codesigning.azure.net/'
    ArtifactSigningAccountName: '<code-signing-account-name>'
    CertificateProfileName: '<certificate-profile-name>'
    FilesFolder: '$(Build.SourcesDirectory)'
    FilesFolderFilter: 'nupkg'
    FilesFolderRecurse: true
    FileDigest: 'SHA256'
    TimestampRfc3161: 'http://timestamp.acs.microsoft.com'
    TimestampDigest: 'SHA256'
```

Optionally set `env: { CI: 'true' }` on the build step so MSBuild's `ContinuousIntegrationBuild` flag activates and the produced nupkg has deterministic, normalized source paths.

---

## Notes & Gotchas

- **`.snupkg` symbol packages cannot be signed.** No tool supports it. NuGet.org accepts an unsigned `.snupkg` next to a signed `.nupkg`.
- **Build agent must be Windows.** Every Azure code-signing client (`ArtifactSigning` task, `dotnet sign`, AzureSignTool, NuGetKeyVaultSignTool) calls Windows-only APIs (`SetDllDirectoryW`, `kernel32.dll`) and crashes on macOS/Linux. Use `vmImage: 'windows-latest'` (or `windows-2022`).
- **Endpoint vs. account region.** If the account is later moved or recreated in another region, update `Endpoint:` to match.
- **Rollback.** If the new task fails in CI, `git revert` the pipeline commit. Other build changes are independent.
- **ADO service connection ID ≠ App ID.** The GUID at the end of the federated-credential subject identifier is the credential ID. Use **Manage App registration** to find the actual Application (client) ID.
- **Local signing.** Not possible from macOS/Linux. To sign locally, on Windows:
  ```pwsh
  dotnet tool install --global sign --prerelease
  sign code trusted-signing <package.nupkg> `
    --trusted-signing-account <account-name> `
    --certificate-profile <profile-name> `
    --endpoint https://<region>.codesigning.azure.net/
  ```
  The user running the command needs the same `Artifact Signing Certificate Profile Signer` role.

---

## Verification

After a successful CI build, download the artifact and verify locally:

```bash
dotnet nuget verify ./<package>.<version>.nupkg
```

Expected output includes the publisher subject (e.g. `CN=<Your Org>, O=<Your Org>, ...`) and a valid timestamp counter-signature from `timestamp.acs.microsoft.com`.

---

## GitHub Actions Equivalent

For repos that build on GHA instead of ADO, the same flow uses the [`azure/trusted-signing-action`](https://github.com/Azure/trusted-signing-action) (still under that name as of writing) on `windows-latest`, authenticating via `azure/login` with OIDC federation. RBAC grant on the cert profile is identical.

```yaml
permissions:
  contents: read

jobs:
  sign:
    runs-on: windows-latest
    environment: release      # protected: its deployment rules decide which refs can sign
    permissions:
      id-token: write         # only the signing job gets an OIDC token
      contents: read
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      # ... build + pack ...
      - uses: azure/login@v2
        with:
          client-id: ${{ vars.AZURE_CLIENT_ID }}
          tenant-id: ${{ vars.AZURE_TENANT_ID }}
          subscription-id: ${{ vars.AZURE_SUBSCRIPTION_ID }}
      - uses: azure/trusted-signing-action@v0.5.1
        with:
          endpoint: https://<region>.codesigning.azure.net/
          trusted-signing-account-name: <account>
          certificate-profile-name: <profile>
          files-folder: ${{ github.workspace }}
          files-folder-filter: nupkg
          files-folder-recurse: true
          file-digest: SHA256
          timestamp-rfc3161: http://timestamp.acs.microsoft.com
          timestamp-digest: SHA256
```

The "secrets" here are just identifiers (not credentials) — auth is OIDC. On the same Entra app,
federate the environment subject `repo:OWNER/REPO:environment:release`, and protect that environment
with deployment branch and tag rules. Do not federate a branch subject (`repo:OWNER/REPO:ref:...`):
any workflow that runs on that branch could then sign.

---

## References

- Artifact Signing overview: <https://learn.microsoft.com/azure/trusted-signing/overview>
- Quickstart: <https://learn.microsoft.com/azure/trusted-signing/quickstart>
- ADO task: <https://marketplace.visualstudio.com/items?itemName=VisualStudioClient.ArtifactSigning>
- GH Action: <https://github.com/Azure/trusted-signing-action>
- ADO workload identity federation: <https://learn.microsoft.com/azure/devops/pipelines/library/connect-to-azure>

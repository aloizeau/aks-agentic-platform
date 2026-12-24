# aks-agentic-platform

Terraform and PowerShell for an AI agent platform on Azure Kubernetes Service, with Microsoft Entra ID and Cloudflare DNS. It installs a model gateway (agentgateway) in front of Microsoft Foundry models, and LibreChat behind it. kagent, agentregistry and a local model served by KAITO are planned.

It accompanies the talk « Agents IA : du POC à la prod, sans perdre sa souveraineté » ("AI agents: from proof of concept to production without losing sovereignty"), Paris, 2 February 2027.

Author: Antoine Loizeau — Smart Cloud Architect

## Status

**The Azure foundation and the cluster platform (gateway, models, LibreChat) are written. Neither has been deployed yet.**

- Both are validated only by mocked `terraform test` runs, Helm chart tests and Pester tests. See [Not verified on a real cluster](#not-verified-on-a-real-cluster).
- The Substrate spike ([spike/](spike/README.md)) has run on a separate, temporary AKS cluster. Its results are in [spike/RESULTATS.md](spike/RESULTATS.md) (in French).
- Nothing installs kagent, agentregistry, dashboards or a GPU model on the platform.

| Phase | Terraform root | Content | State |
|---|---|---|---|
| 1. Azure foundation | `terraform/` | Network, AKS (with the KAITO add-on), container registry, Log Analytics, private PostgreSQL, Key Vault, Foundry and model deployments, managed identities, Entra ID applications, public IP and DNS records, budget | Code written, never applied |
| 2. Cluster platform | `terraform/platform/` | Gateway API, cert-manager, External Secrets, agentgateway, published models, LibreChat | Code written, never applied |
| Later | | kagent and agents, agentregistry, dashboards, on-demand GPU | Planned |

The [design document](docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md) (in French) describes the target platform, including the parts that do not exist yet.

## Prerequisites

Tools on the workstation:

- Terraform 1.11 or later
- PowerShell 7
- Azure CLI (`az`), signed in with `az login` as a user
- `kubectl`, `helm` and `kubelogin` (checked by `preflight.ps1`)

Azure, Entra ID and Cloudflare:

- An Azure subscription where you are Owner.
- The deploying identity needs an Entra role allowed to grant tenant-wide admin consent (for example Cloud Application Administrator) and to read service principals.
- It also needs permission to write budgets at subscription scope.
- A Cloudflare zone, and an API token (Zone:Read and DNS:Edit on that zone) in the `CLOUDFLARE_API_TOKEN` environment variable. The token is needed only with `public_exposure`. Never put it in a file.
- Quota for 12 vCPUs of the Dasv5 family in the platform region (default `francecentral`), and for the model deployments in the Foundry region (default `swedencentral`). `preflight.ps1` also warns about the A10 GPU quota, which only the planned GPU node needs.
- Access from the workstation to the Kubernetes API server, `ghcr.io` and `quay.io`: Terraform installs the Helm charts from there.

## Configure

### Azure foundation

Copy the sample variables file, then edit it. The copy is ignored by git.

```powershell
Copy-Item terraform/terraform.tfvars.example terraform/terraform.tfvars
```

| Variable | What to know |
|---|---|
| `subscription_id` | The target subscription. |
| `name_prefix` | The prefix feeds globally unique names (Key Vault, container registry, Foundry, PostgreSQL), so choose your own: the default, `agtevt`, will collide with an existing deployment. |
| `location`, `ai_location` | Two regions. `location` (default `francecentral`) holds everything except Foundry; `ai_location` (default `swedencentral`) holds the Foundry account and the model deployments. They are apart because model availability and AKS capacity differ by region: a trial run found new AKS clusters refused in `swedencentral`. |
| `aks_api_authorized_ip_ranges` | **The Kubernetes API server is open to the whole internet until this is set.** Use your own public IP ranges, including that of the workstation that runs `deploy-platform.ps1`; the sample value lets nobody in. |
| `budget` | **There is no budget and no cost alert until this block is uncommented.** See [Budget](#budget). |
| `public_exposure` | Off by default. Set it to create the static public IP, the DNS records and the portal application. |
| `model_deployments` | Three aliases: `gpt-high`, `gpt-medium` and `gpt-light`, on GPT-6 models by default. |
| `authorized_principal_object_ids` | Users or groups allowed to sign in, besides the identity running Terraform. |

If the subscription has no GPT-6 quota, uncomment the `model_deployments` block of [terraform.tfvars.example](terraform/terraform.tfvars.example): it falls back to gpt-5.6 and keeps the same keys and aliases.

### Cluster platform

Nothing is required: every variable below has a default. To change one, create `terraform/platform/terraform.tfvars`, which git ignores. Never put a secret in it.

| Variable | Default | Purpose |
|---|---|---|
| `model_label_format` | `"%s-%s"` | Pattern of the published model names: alias, then where the model runs |
| `local_model` | `null` | Self-hosted OpenAI-compatible model to publish (`name`, `base_url`, `served_model`) |
| `scaleway_model` | `null` | Scaleway model to publish (same three fields) |
| `token_limit_per_user_per_hour` | `200000` | Tokens each user may consume per hour |
| `request_limit_per_user_per_minute` | `60` | Requests each user may send per minute |
| `metrics_user_label` | `true` | Labels the gateway metrics with the user, one time series per user |
| `model_prices` | `{}` | Prices of the Foundry models in the cost metrics, in USD per million tokens. Empty: the catalog built into the gateway |

The other four variables are not for this file: the scripts pass `subscription_id`, and `bootstrap-state.ps1` writes `state_resource_group`, `state_storage_account` and `state_container` to `terraform/platform/state.auto.tfvars`, also ignored by git.

Keep a copy of `terraform/platform/terraform.tfvars` for other workstations. Without it, the next `deploy-platform.ps1` removes the optional models. The plan shows this as an update, so the script does not ask for `-AllowDestroy`.

## Published models

| Name callers use | Runs on | Published when |
|---|---|---|
| `gpt-high-foundry` | Foundry deployment with the alias `gpt-high` | By default |
| `gpt-medium-foundry` | Foundry deployment with the alias `gpt-medium` | By default |
| `gpt-light-foundry` | Foundry deployment with the alias `gpt-light` | By default |
| `<name>-local-gpu` | Your own OpenAI-compatible server | `local_model` is set |
| `<name>-scaleway` | Scaleway | `scaleway_model` is set |

Every enabled entry of `model_deployments` is published under its alias. `model_label_format` changes the pattern of all these names. After a deployment, list the names with:

```powershell
terraform -chdir=terraform/platform output published_models
```

To publish the optional models, add them to `terraform/platform/terraform.tfvars` and run `deploy-platform.ps1` again:

```hcl
local_model = {
  name         = "my-model"
  base_url     = "http://<service>.<namespace>.svc.cluster.local/v1"
  served_model = "<model name the server expects>"
}

scaleway_model = {
  name         = "my-model"
  base_url     = "<OpenAI-compatible base URL from Scaleway>"
  served_model = "<model name Scaleway expects>"
}
```

- **Local model**: this repository does not deploy the server. `gpu_enabled` creates nothing today.
- **Scaleway model**: the Key Vault secret `scaleway-api-key` holds the placeholder `to-be-set` until you set the real key. External Secrets reads it every hour, so a new value can take up to an hour to reach the gateway.

```powershell
az keyvault secret set --vault-name kv-<prefix> --name scaleway-api-key --value <api-key> --output none
```

## Deploy

Run from the root of the repository. Script messages are in French. The order matters: the platform reads the outputs of the Azure foundation and needs a running cluster.

```powershell
az login
az account set --subscription <subscription-id>

./scripts/bootstrap-state.ps1 -SubscriptionId <subscription-id>   # once: Terraform state storage
./scripts/preflight.ps1 -SubscriptionId <subscription-id>         # read-only checks
./scripts/deploy.ps1 -SubscriptionId <subscription-id> -WhatIf    # plan only
./scripts/deploy.ps1 -SubscriptionId <subscription-id>            # Azure foundation: plan, confirm, apply

./scripts/start.ps1 -SubscriptionId <subscription-id>             # only if the cluster is stopped

./scripts/deploy-platform.ps1 -SubscriptionId <subscription-id> -WhatIf   # plan only
./scripts/deploy-platform.ps1 -SubscriptionId <subscription-id>           # cluster platform: plan, confirm, apply
./scripts/Test-Platform.ps1 -SubscriptionId <subscription-id>             # checks the gateway
```

If `terraform/platform/backend.hcl` is missing, run `bootstrap-state.ps1` again: it is safe, and it writes the files of both roots.

Terraform registers no resource provider, so a plan changes nothing in the subscription: `deploy.ps1` registers the missing ones after you confirm. If you run `terraform apply` by hand instead, first register the providers listed in `$script:requiredProviders` in [scripts/Common.psm1](scripts/Common.psm1) with `az provider register --namespace <namespace> --wait`.

**A first apply may fail with 403 on Key Vault secret writes**, despite the built-in 90 second wait for role propagation. Running `deploy.ps1` again is safe.

### Check after the deployment

`Test-Platform.ps1` prints one `OUI` or `NON` line per check: 401 without a token, the model list, one call to `gpt-light` (billed per token), and 404 on an unknown model. Check the rest by hand. `kubectl` needs the credentials of the cluster, which `start.ps1` also fetches:

```powershell
az aks get-credentials --resource-group rg-<prefix> --name aks-<prefix> --admin
```

1. **No refused object.** The models are accepted and the ExternalSecrets are synced:

   ```powershell
   kubectl get agentgatewaymodels,externalsecrets -A
   ```

2. **DNS** (with `public_exposure`). `<subdomain>.<zone>` must resolve to the static IP, shown by `terraform -chdir=terraform output public_ip_address`. The certificate cannot be issued before that.
3. **Certificate** (with `public_exposure`). It must become ready:

   ```powershell
   kubectl get certificate -n agentgateway-system
   ```

   The issuer is Let's Encrypt **production**, which has rate limits: fix the cause of a failure before you try again.
4. **Sign-in.** Open `https://<subdomain>.<zone>` and sign in with Entra ID. Without `public_exposure`, run the command below and open `http://localhost:3080`:

   ```powershell
   kubectl -n librechat port-forward service/librechat 3080:3080
   ```

5. **Model list.** Sign in as each user, check that LibreChat shows the published models, and send a message.

## Operate

```powershell
./scripts/stop.ps1 -SubscriptionId <subscription-id>      # stop AKS and PostgreSQL
./scripts/start.ps1 -SubscriptionId <subscription-id>     # start them again
```

To remove everything, start the platform if it is stopped, then destroy in the reverse order of the deployment:

```powershell
./scripts/destroy-platform.ps1 -SubscriptionId <subscription-id>   # what runs in the cluster
./scripts/destroy.ps1 -SubscriptionId <subscription-id>            # the Azure resources
```

If the cluster went first, the platform state would describe resources that Terraform can no longer reach. `destroy.ps1` therefore refuses to run while that state is not empty or cannot be read.

| Script | What it does | Parameters besides `-SubscriptionId` |
|---|---|---|
| `bootstrap-state.ps1` | Creates the state storage account in `rg-<prefix>-tfstate` and writes the git-ignored `backend.hcl` of both roots and `terraform/platform/state.auto.tfvars` | `-Prefix`, `-Location`, `-WhatIf` |
| `preflight.ps1` | Checks tools, resource providers, Kubernetes version, vCPU and model quotas, chart and image registries, Cloudflare token; changes nothing | `-Prefix`, `-Location`, `-AiLocation` |
| `deploy.ps1` | Plans and applies the Azure foundation; refuses to destroy or replace anything without `-AllowDestroy` | `-Prefix`, `-AllowDestroy`, `-WhatIf` |
| `deploy-platform.ps1` | Plans and applies the cluster platform; same rule for `-AllowDestroy`, and refuses any change to an Azure resource | `-Prefix`, `-AllowDestroy`, `-WhatIf` |
| `Test-Platform.ps1` | Checks the internal gateway through a port-forward; changes nothing | `-Prefix` |
| `stop.ps1` | Stops the cluster and the PostgreSQL server | `-Prefix`, `-WhatIf` |
| `start.ps1` | Starts PostgreSQL then the cluster, fetches the admin kubeconfig, waits for the nodes | `-Prefix`, `-WhatIf` |
| `destroy-platform.ps1` | Shows the destroy plan and asks you to type the cluster name; keeps the Azure resources | `-Prefix`, `-WhatIf` |
| `destroy.ps1` | Refuses while the cluster platform is deployed; shows the destroy plan and asks you to type the resource group name; keeps the state group | `-Prefix`, `-WhatIf` |

`-SubscriptionId` is mandatory and must match the current `az` subscription. `-Prefix` defaults to `agtevt`: pass it if you changed `name_prefix`. The three platform scripts read the target cluster from the Azure state, refuse a `-Prefix` that does not match it, and stop if the cluster is not running. `bootstrap-state.ps1` and `preflight.ps1` also take `-Location` (default `francecentral`), and `preflight.ps1` takes `-AiLocation` (default `swedencentral`): pass them if you changed `location` or `ai_location`, which `preflight.ps1` does not read from `terraform.tfvars`. `destroy.ps1` needs the cluster and the database to be running. Whether `deploy.ps1` plans cleanly while AKS or PostgreSQL is stopped is unverified: if the plan fails on refresh, run `scripts/start.ps1` first.

## Costs

No price is given here. Estimate with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

**While the platform is on**, you pay for:

- the AKS nodes (3 `Standard_D4as_v5` by default, Free control plane tier), their disks, the LibreChat volumes and the load balancer;
- the PostgreSQL flexible server (`B_Standard_B1ms`), its storage and backups;
- the public IP (with `public_exposure`), Key Vault, the container registry and Log Analytics;
- Foundry, per token, and Scaleway if you publish its model, on your Scaleway account.

**While it is stopped** with `stop.ps1`, you still pay for the disks, PostgreSQL storage and backups, the public IP, Key Vault, the container registry and the retained logs. Foundry is billed per token: nothing without calls.

**The state storage account** in `rg-<prefix>-tfstate` also keeps costing money, stopped or not, including after `destroy.ps1`, which keeps it.

**Azure restarts a stopped PostgreSQL server by itself after 7 days**, and its billing resumes. Run `stop.ps1` again.

**GPU**: the KAITO add-on is installed and is free. The on-demand GPU node comes in a later phase; `gpu_enabled` creates nothing today.

**Spike**: the separate spike cluster costs about 0.37 USD per hour until you delete it (see [spike/README.md](spike/README.md)).

### Budget

There is no budget until the `budget` block of `terraform.tfvars` is uncommented. It creates a monthly subscription budget filtered on the two platform resource groups, `rg-<prefix>` and `rg-<prefix>-nodes` (default amount 80, in the billing currency of the subscription).

Alerts are e-mails at 50 % and 80 % of actual spend and 100 % of forecast. **It is not a spending cap: nothing gets stopped.** After the first deployment, check in Azure Cost Management that both resource groups are counted.

## Limits

- **Token and request limits are approximate.** Each gateway replica counts in memory: N replicas allow up to N times the limit, and a restart resets the counters. The longest window is one hour, so there is no daily or monthly quota.
- **No custom message when a model has no backend.** Callers get HTTP 503 with the text `no backends available`.
- **`model_prices` goes by the name the provider returns first**, then by the name sent to it, which is the Foundry deployment name. To override a model that the built-in catalog already prices, add the name Azure returns too.
- **A change to a local chart needs a version bump**, both in its `Chart.yaml` and in the matching `helm_release` of `terraform/platform/`. Without it, Terraform sees nothing to change.
- **A successful apply does not prove that the custom resources work.** Helm does not check them: a refused model or SecretStore does not fail its release. Run `kubectl get agentgatewaymodels,externalsecrets -A`. If the LibreChat Secrets are missing, the `librechat` release fails after ten minutes, because its pods wait for them.
- **Do not rotate the generated secrets without resetting the MongoDB volume.** Raising `secret_version` (see [SECURITY.md](SECURITY.md#regenerating-secrets)) also regenerates `librechat-mongodb-root-password`. MongoDB keeps the old password in its volume, so LibreChat can no longer connect. Resetting the volume deletes the LibreChat accounts and conversations. To keep them, put the previous version of that secret back in Key Vault, wait for the sync, then restart LibreChat.

## Not verified on a real cluster

Nothing of the cluster platform has run on a cluster. Check these points at the first deployment:

- Real calls to Foundry, and the Let's Encrypt HTTP-01 challenge, through agentgateway 1.8.1. Both have worked only in an earlier demo, with version 1.5.
- The client URL ending in `/v1`, behind a route whose backend is all the models.
- Download of the charts from `quay.io` and `ghcr.io` at the pinned versions.
- Entra ID sign-in to LibreChat, the gateway accepting the user's token, and the model list fetched for each user.
- External Secrets reading Key Vault.
- The static public IP attached to the public gateway.
- The token `Test-Platform.ps1` requests with `az account get-access-token`. The Azure foundation pre-authorizes the Azure CLI on the gateway API application, but this has not been tried. If Entra ID answers with a consent error, the three checks that need a token report `NON`.
- The scripts on Windows. CI runs their tests on Linux, with simulated tools.

## Pinned versions

| Component | Version |
|---|---|
| Kubernetes (node OS: Azure Linux) | 1.37 |
| PostgreSQL | 17 |
| Gateway API CRDs / cert-manager / External Secrets Operator | 1.7.0 / v1.22.0 / 3.0.0 |
| agentgateway | v1.8.1 |
| LibreChat (Helm chart) | v0.8.9 (3.2.4) |
| Terraform | 1.11 or later (CI uses 1.14.3) |
| `azurerm` / `azuread` providers | 5.16.0 / 3.10.0 |
| `cloudflare` / `random` / `time` providers | 5.30.0 / 3.9.1 / 0.14.2 |
| `azapi` provider (declared in `terraform/`, not used yet) | 2.14.0 |
| `kubernetes` / `helm` providers (`terraform/platform/`) | 2.38.0 / 3.3.0 |
| TFLint / Pester / PSScriptAnalyzer (CI) | 0.66.0 / 5.7.1 / 1.24.0 |
| Helm / helm-unittest / kubeconform (CI) | 3.19.0 / 1.0.3 / 0.7.0 |
| kagent / agentgateway / Gateway API (spike) | 1.1.1 / 1.8.1 / 1.7.0 |
| Agent Substrate / agentregistry (planned) | 1.1.0 / 0.5.0 |

Provider versions are locked in [terraform/.terraform.lock.hcl](terraform/.terraform.lock.hcl) and [terraform/platform/.terraform.lock.hcl](terraform/platform/.terraform.lock.hcl).

## Repository layout

| Path | Content |
|---|---|
| `terraform/` | Azure root module: wiring, public exposure, budget, outputs |
| `terraform/modules/foundation` | Resource group, network, AKS, container registry, Log Analytics, public IP |
| `terraform/modules/data` | Private PostgreSQL flexible server and its databases |
| `terraform/modules/secrets` | Key Vault, generated secrets, per-secret access |
| `terraform/modules/ai` | Foundry account, project and model deployments |
| `terraform/modules/identity` | Managed identities, federated credentials, Entra ID applications |
| `terraform/platform/` | Cluster root module, with its own state: Helm releases of the gateway, the models and LibreChat |
| `charts/` | Local Helm charts that `terraform/platform/` installs, see [charts/README.md](charts/README.md) |
| `scripts/` | Operating scripts, shared module `Common.psm1`, Pester tests |
| `spike/` | Throwaway Substrate trial, removed once its results are used |
| `docs/superpowers/` | Design and implementation plans (in French) |
| `.github/workflows/ci.yml` | Format, validate, test and lint, with no Azure access |

## Tests

No Azure access is needed. The script tests require Pester 5 (CI pins 5.7.1).

```powershell
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform test

terraform -chdir=terraform/platform init -backend=false
terraform -chdir=terraform/platform test

foreach ($module in Get-ChildItem terraform/modules -Directory) {
    terraform "-chdir=$($module.FullName)" init -backend=false
    terraform "-chdir=$($module.FullName)" test
}

Invoke-Pester -Path scripts, spike
```

The chart tests are described in [charts/README.md](charts/README.md).

## Security

See [SECURITY.md](SECURITY.md) for the secret model, what is publicly reachable and how to report a vulnerability.

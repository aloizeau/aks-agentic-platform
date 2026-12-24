# aks-agentic-platform

Terraform and PowerShell for the Azure foundation of an AI agent platform on Azure Kubernetes Service, with Microsoft Entra ID and Cloudflare DNS. The open-source Solo.io stack (kagent, agentgateway, agentregistry) and a local model served by KAITO are planned on top of it.

It accompanies the talk « Agents IA : du POC à la prod, sans perdre sa souveraineté » ("AI agents: from proof of concept to production without losing sovereignty"), Paris, 2 February 2027.

Author: Antoine Loizeau — Smart Cloud Architect

## Status

**Phase 1, the Azure foundation, is what exists today.**

- It is validated only by mocked `terraform test` runs and Pester tests. Nothing has been applied to a real subscription yet, neither by hand nor by CI.
- The Substrate spike ([spike/](spike/README.md)) has not been run yet. Its results may change the design.
- The cluster stack is planned: nothing installs kagent, agentgateway, agentregistry, LibreChat or a GPU model on the platform. After a phase 1 deployment, no application is running.

| Phase | Content | State |
|---|---|---|
| 1 | Network, AKS (with the KAITO add-on), container registry, Log Analytics, private PostgreSQL, Key Vault, Foundry and model deployments, managed identities, Entra ID applications, public IP and DNS records, budget | Code written, never applied |
| 2 and later | Gateway and models, LibreChat, kagent and agents, agentregistry, dashboards, on-demand GPU | Planned |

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

## Configure

Copy the sample variables file, then edit it. The copy is ignored by git.

```powershell
Copy-Item terraform/terraform.tfvars.example terraform/terraform.tfvars
```

| Variable | What to know |
|---|---|
| `subscription_id` | The target subscription. |
| `name_prefix` | The prefix feeds globally unique names (Key Vault, container registry, Foundry, PostgreSQL), so choose your own: the default, `agtevt`, will collide with an existing deployment. |
| `location`, `ai_location` | Two regions. `location` (default `francecentral`) holds everything except Foundry; `ai_location` (default `swedencentral`) holds the Foundry account and the model deployments. They are apart because model availability and AKS capacity differ by region: a trial run found new AKS clusters refused in `swedencentral`. |
| `aks_api_authorized_ip_ranges` | **The Kubernetes API server is open to the whole internet until this is set.** Use your own public IP ranges; the sample value lets nobody in. |
| `budget` | **There is no budget and no cost alert until this block is uncommented.** See [Budget](#budget). |
| `public_exposure` | Off by default. Set it to create the static public IP, the DNS records and the portal application. |
| `model_deployments` | Three aliases: `gpt-high`, `gpt-medium` and `gpt-light`, on GPT-6 models by default. |
| `authorized_principal_object_ids` | Users or groups allowed to sign in, besides the identity running Terraform. |

If the subscription has no GPT-6 quota, uncomment the `model_deployments` block of [terraform.tfvars.example](terraform/terraform.tfvars.example): it falls back to gpt-5.6 and keeps the same keys and aliases.

## Deploy

Run from the root of the repository. Script messages are in French.

```powershell
az login
az account set --subscription <subscription-id>

./scripts/bootstrap-state.ps1 -SubscriptionId <subscription-id>   # once: Terraform state storage
./scripts/preflight.ps1 -SubscriptionId <subscription-id>         # read-only checks
./scripts/deploy.ps1 -SubscriptionId <subscription-id> -WhatIf    # plan only
./scripts/deploy.ps1 -SubscriptionId <subscription-id>            # plan, confirm, apply
```

Terraform registers no resource provider, so a plan changes nothing in the subscription: `deploy.ps1` registers the missing ones after you confirm. If you run `terraform apply` by hand instead, first register the providers listed in `$script:requiredProviders` in [scripts/Common.psm1](scripts/Common.psm1) with `az provider register --namespace <namespace> --wait`.

**A first apply may fail with 403 on Key Vault secret writes**, despite the built-in 90 second wait for role propagation. Running `deploy.ps1` again is safe.

## Operate

```powershell
./scripts/stop.ps1 -SubscriptionId <subscription-id>      # stop AKS and PostgreSQL
./scripts/start.ps1 -SubscriptionId <subscription-id>     # start them again
./scripts/destroy.ps1 -SubscriptionId <subscription-id>   # remove the platform
```

| Script | What it does | Parameters besides `-SubscriptionId` |
|---|---|---|
| `bootstrap-state.ps1` | Creates the state storage account in `rg-<prefix>-tfstate` and writes `terraform/backend.hcl` | `-Prefix`, `-Location`, `-WhatIf` |
| `preflight.ps1` | Checks tools, resource providers, Kubernetes version, vCPU and model quotas, Cloudflare token; changes nothing | `-Prefix`, `-Location`, `-AiLocation` |
| `deploy.ps1` | Plans and applies phase 1; refuses to destroy or replace anything without `-AllowDestroy` | `-Prefix`, `-AllowDestroy`, `-WhatIf` |
| `stop.ps1` | Stops the cluster and the PostgreSQL server | `-Prefix`, `-WhatIf` |
| `start.ps1` | Starts PostgreSQL then the cluster, fetches the admin kubeconfig, waits for the nodes | `-Prefix`, `-WhatIf` |
| `destroy.ps1` | Shows the destroy plan and asks you to type the resource group name; keeps the state group | `-Prefix`, `-WhatIf` |

`-SubscriptionId` is mandatory and must match the current `az` subscription. `-Prefix` defaults to `agtevt`: pass it if you changed `name_prefix`. `bootstrap-state.ps1` and `preflight.ps1` also take `-Location` (default `francecentral`), and `preflight.ps1` takes `-AiLocation` (default `swedencentral`): pass them if you changed `location` or `ai_location`, which `preflight.ps1` does not read from `terraform.tfvars`. `destroy.ps1` needs the cluster and the database to be running. Whether `deploy.ps1` plans cleanly while AKS or PostgreSQL is stopped is unverified: if the plan fails on refresh, run `scripts/start.ps1` first.

## Costs

No price is given here. Estimate with the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/).

**While the platform is on**, you pay for:

- the AKS nodes (3 `Standard_D4as_v5` by default, Free control plane tier), their disks and the load balancer;
- the PostgreSQL flexible server (`B_Standard_B1ms`), its storage and backups;
- the public IP (with `public_exposure`), Key Vault, the container registry and Log Analytics;
- Foundry, per token.

**While it is stopped** with `stop.ps1`, you still pay for the disks, PostgreSQL storage and backups, the public IP, Key Vault, the container registry and the retained logs. Foundry is billed per token: nothing without calls.

**The state storage account** in `rg-<prefix>-tfstate` also keeps costing money, stopped or not, including after `destroy.ps1`, which keeps it.

**Azure restarts a stopped PostgreSQL server by itself after 7 days**, and its billing resumes. Run `stop.ps1` again.

**GPU**: the KAITO add-on is installed and is free. The on-demand GPU node comes in a later phase; `gpu_enabled` creates nothing today.

**Spike**: the separate spike cluster costs about 0.37 USD per hour until you delete it (see [spike/README.md](spike/README.md)).

### Budget

There is no budget until the `budget` block of `terraform.tfvars` is uncommented. It creates a monthly subscription budget filtered on the two platform resource groups, `rg-<prefix>` and `rg-<prefix>-nodes` (default amount 80, in the billing currency of the subscription).

Alerts are e-mails at 50 % and 80 % of actual spend and 100 % of forecast. **It is not a spending cap: nothing gets stopped.** After the first deployment, check in Azure Cost Management that both resource groups are counted.

## Pinned versions

| Component | Version |
|---|---|
| Kubernetes (node OS: Azure Linux) | 1.37 |
| PostgreSQL | 17 |
| Terraform | 1.11 or later (CI uses 1.14.3) |
| `azurerm` / `azuread` providers | 5.16.0 / 3.10.0 |
| `cloudflare` / `random` / `time` providers | 5.30.0 / 3.9.1 / 0.14.2 |
| `azapi` / `kubernetes` / `helm` providers (declared, not used yet) | 2.14.0 / 2.38.0 / 3.3.0 |
| TFLint / Pester / PSScriptAnalyzer (CI) | 0.66.0 / 5.7.1 / 1.24.0 |
| kagent / agentgateway / Gateway API (spike) | 1.1.1 / 1.8.1 / 1.7.0 |
| Agent Substrate / agentregistry (planned) | 1.1.0 / 0.5.0 |

Provider versions are locked in [terraform/.terraform.lock.hcl](terraform/.terraform.lock.hcl).

## Repository layout

| Path | Content |
|---|---|
| `terraform/` | Root module: wiring, public exposure, budget, outputs |
| `terraform/modules/foundation` | Resource group, network, AKS, container registry, Log Analytics, public IP |
| `terraform/modules/data` | Private PostgreSQL flexible server and its databases |
| `terraform/modules/secrets` | Key Vault, generated secrets, per-secret access |
| `terraform/modules/ai` | Foundry account, project and model deployments |
| `terraform/modules/identity` | Managed identities, federated credentials, Entra ID applications |
| `scripts/` | Operating scripts, shared module `Common.psm1`, Pester tests |
| `spike/` | Throwaway Substrate trial, removed once its results are used |
| `docs/superpowers/` | Design and implementation plan (in French) |
| `.github/workflows/ci.yml` | Format, validate, test and lint, with no Azure access |

## Tests

No Azure access is needed. The script tests require Pester 5 (CI pins 5.7.1).

```powershell
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform test

foreach ($module in Get-ChildItem terraform/modules -Directory) {
    terraform "-chdir=$($module.FullName)" init -backend=false
    terraform "-chdir=$($module.FullName)" test
}

Invoke-Pester -Path scripts, spike
```

## Security

See [SECURITY.md](SECURITY.md) for the secret model, what is publicly reachable and how to report a vulnerability.

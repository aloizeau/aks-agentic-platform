# Essai Substrate et socle Azure (phase 1) Implementation Plan

**Goal:** Livrer le script d'essai jetable de kagent 1.1.1 / Substrate sur AKS 1.37, puis toute la phase 1 Terraform (réseau, AKS, PostgreSQL privé, Key Vault, Foundry, Entra ID, DNS, budget) avec ses scripts PowerShell et sa CI, sans rien déployer.

**Architecture:** Une racine Terraform `terraform/` à deux phases (`deploy_platform`), dont ce plan ne construit que la phase 1 : cinq modules (`foundation`, `data`, `secrets`, `ai`, `identity`) et le câblage racine. Chaque module est couvert par `terraform test` avec des providers simulés (`mock_provider`), donc sans accès Azure. L'essai Substrate vit dans `spike/`, à part, et sera supprimé une fois ses résultats consignés.

**Tech Stack:** Terraform ≥ 1.11 (ressources `ephemeral`, attributs write-only, `mock_provider`), azurerm ~> 5.6, azuread ~> 3.9, azapi ~> 2.12, cloudflare ~> 5.25, random ~> 3.7 ; PowerShell 7 + Pester 5 + PSScriptAnalyzer ; GitHub Actions ; tflint.

**Spec:** `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`

**Plans suivants (hors de ce document) :** 2. gateway, modèles, LibreChat ; 3. kagent et agents ; 4. agentregistry, tableaux de bord, GPU à la demande, README final. Ils seront écrits après les résultats de l'essai, qui peuvent modifier la conception.

**Référence en lecture seule :** le dépôt de Genève (`https://github.com/aloizeau/agentic-ai-azure-and-beyond-geneve-2026`, branche `main`). On en reprend `terraform/modules/{foundation,ai,identity}`, `terraform/{public,providers,versions,locals}.tf` et `scripts/`. On n'en reprend aucun fichier Solo.io, aucune démo, aucun slide.

## Global Constraints

- Aucun `terraform apply`, `az ... create` ni ressource payante lancé par l'exécutant. Seul Antoine déploie.
- Aucun secret, identifiant d'abonnement, identifiant de tenant ni adresse e-mail dans le dépôt. `terraform.tfvars` et `backend.hcl` sont ignorés par git.
- Commits dont l'auteur est Antoine LOIZEAU, messages en français, sans autre auteur ni ligne de co-auteur. Push direct sur `main`, pas de pull request.
- Ne jamais citer de client. Aucune donnée de salarié, même fictive.
- Versions épinglées ; `terraform/.terraform.lock.hcl` est versionné.
- Région par défaut : `swedencentral`. Kubernetes : `1.37`. OS des nœuds : `AzureLinux`.
- Préfixe de nommage par défaut : `agtevt` (Genève utilise `agwpoc` ; les deux doivent cohabiter). Tag `event = "paris-2027-02"`.
- Zone DNS et sous-domaine en variables ; valeurs d'exemple `shift-cloud.io` et `events`. Enregistrements Cloudflare non proxifiés.
- Commentaires de code en anglais (comme à Genève), README en anglais, messages des scripts en français.
- PowerShell 7, `Set-StrictMode -Version Latest`, `$ErrorActionPreference = 'Stop'`. Tout script qui modifie Azure prend en charge `-WhatIf` et affiche l'abonnement courant avant d'agir.
- L'abonnement cible héberge aussi le site professionnel d'Antoine : aucun script ne touche à un groupe de ressources dont le nom ne commence pas par `rg-<prefix>`.

## Review Focus

1. **Quota GPT-6 absent sur l'abonnement** : le déploiement doit pouvoir se replier sur gpt-5.6 en changeant une seule variable, sans toucher aux alias. Test : Task 4.
2. **Redéploiement après destruction** : Key Vault en suppression réversible bloque la recréation sous le même nom. Attendu : purge à la destruction activée côté provider et protection contre la purge désactivée. Test : Task 6.
3. **Cohabitation avec Genève** : mêmes noms globaux (ACR, Foundry, Key Vault) ou mêmes enregistrements DNS. Attendu : préfixe (`agtevt`) et sous-domaine (`events`) distincts de ceux de Genève par défaut, et validation qui refuse un sous-domaine vide. Test : Task 8.
4. **Mauvais abonnement** : lancer `deploy.ps1` ou `destroy.ps1` connecté ailleurs. Attendu : affichage du nom de l'abonnement et confirmation explicite, refus sous `-Confirm:$false` si `-SubscriptionId` n'est pas fourni. Test : Task 9.
5. **Cluster ou base arrêtés** : PostgreSQL redémarre seul après 7 jours d'arrêt et recommence à coûter. Attendu : `stop.ps1` l'annonce, `start.ps1` tolère un serveur déjà démarré. Test : Task 9.

---

### Task 1: Essai jetable Substrate sur AKS

**Files:**
- Create: `spike/Start-Spike.ps1`, `spike/Test-Spike.ps1`, `spike/Remove-Spike.ps1`, `spike/README.md`, `spike/RESULTATS.md`
- Test: `spike/Spike.Tests.ps1`

**Interfaces:**
- Produces: `spike/RESULTATS.md`, un tableau à sept lignes (une par question ci-dessous) avec les colonnes `Question | Résultat (oui/non/partiel) | Preuve (commande et sortie) | Conséquence`, rempli par Antoine. Les plans 2 et 3 le lisent.

Paramètres communs aux trois scripts : `-SubscriptionId` (obligatoire), `-Location` (défaut `swedencentral`), `-Prefix` (défaut `agtspk`). Groupe de ressources : `rg-<Prefix>-spike`. Cluster : `aks-<Prefix>-spike`.

`Start-Spike.ps1` exécute, dans l'ordre :
1. `az account set` puis affichage du nom de l'abonnement et confirmation.
2. `az aks get-versions -l <Location>` ; arrêt avec message si aucune `1.37.x`.
3. `az group create`, puis `az aks create` avec : `--kubernetes-version 1.37`, `--os-sku AzureLinux`, `--network-plugin azure --network-plugin-mode overlay --network-dataplane cilium`, `--node-count 2 --node-vm-size Standard_D4as_v5`, `--enable-oidc-issuer --enable-workload-identity`, `--enable-ai-toolchain-operator`, `--tier free`, `--generate-ssh-keys`.
4. `az aks get-credentials`.
5. Installation du CLI kagent `v1.1.1` avec `scripts/get-kagent.ps1` du dépôt kagent (`$env:KAGENT_VERSION = 'v1.1.1'`), puis `kagent install --profile minimal` (PostgreSQL de développement embarqué : c'est un essai).
6. Installation d'agentgateway 1.8.1 (CRD Gateway API 1.7.0 standard, charts `agentgateway-crds` et `agentgateway`) ; le script essaie `oci://cr.agentgateway.dev/charts` puis `oci://ghcr.io/agentgateway/charts` et note lequel répond.

`Test-Spike.ps1` répond aux sept questions et imprime une ligne `OUI`/`NON` par question, avec la sortie de la commande :
1. `kubectl api-resources --api-group=certificates.k8s.io` liste `podcertificaterequests` et `clustertrustbundles` en `v1`.
2. `kubectl -n ate-system rollout status daemonset/atelet` réussit (gVisor téléchargé sur Azure Linux 3).
3. Un `Agent` minimal (manifeste dans `spike/agent.yaml`, modèle factice accepté) atteint l'état prêt et répond à `GET /agents/kagent/<nom>/.well-known/agent-card.json` sur `kagent-controller:8083`.
4. L'agent reprend après mise en veille (deux appels A2A espacés de la durée d'inactivité).
5. Aucun paquet Substrate refusé par Cilium : `kubectl -n kube-system exec ds/cilium -- cilium-dbg monitor --type drop` pendant les tests 3 et 4.
6. `kagent-controller:8083/mcp` est appelable à travers un `AgentgatewayBackend` MCP et une `HTTPRoute` (manifeste `spike/mcp-route.yaml`) : `tools/list` renvoie au moins un outil.
7. Un `Workspace` KAITO est accepté par l'API en tier Free (`kubectl apply --dry-run=server -f spike/workspace.yaml`, sans créer de nœud GPU).

`Remove-Spike.ps1` : `az group delete --name rg-<Prefix>-spike --yes`, refuse tout autre nom de groupe.

- [ ] **Step 1: Écrire les tests Pester qui échouent** dans `spike/Spike.Tests.ps1` : avec `az`, `kubectl`, `helm` et `kagent` simulés par `Mock`, vérifier que `Start-Spike.ps1 -WhatIf` n'appelle aucune commande de création ; que la commande `az aks create` composée contient `--kubernetes-version 1.37`, `--os-sku AzureLinux`, `--network-dataplane cilium` ; que `Remove-Spike.ps1 -Prefix x` ne supprime que `rg-x-spike` ; que `Start-Spike.ps1` s'arrête sans rien créer quand `az aks get-versions` ne renvoie pas de `1.37`.
- [ ] **Step 2: Lancer** `pwsh -c "Invoke-Pester spike"` — attendu : échec, scripts absents.
- [ ] **Step 3: Écrire les trois scripts et les trois manifestes.**
- [ ] **Step 4: Relancer Pester et** `Invoke-ScriptAnalyzer -Path spike -Recurse -Severity Warning` — attendu : tests verts, aucun avertissement.
- [ ] **Step 5: Écrire `spike/README.md`** (prérequis, coût attendu : deux `Standard_D4as_v5`, environ 0,37 USD/h, à supprimer le jour même ; trois commandes) et `spike/RESULTATS.md` vide au format ci-dessus.
- [ ] **Step 6: Commit** `Ajoute l'essai jetable Substrate sur AKS`, push, puis **s'arrêter pour prévenir Antoine** : c'est lui qui lance l'essai. Les tâches 2 à 10 continuent sans attendre.

### Task 2: Squelette Terraform et CI

**Files:**
- Create: `.gitignore`, `terraform/versions.tf`, `terraform/providers.tf`, `terraform/variables.tf`, `terraform/locals.tf`, `terraform/main.tf`, `terraform/.tflint.hcl`, `.github/workflows/ci.yml`, `terraform/.terraform.lock.hcl`

**Interfaces:**
- Produces : variables racine `subscription_id` (string), `name_prefix` (string, défaut `agtevt`, regex `^[a-z0-9]{3,10}$`), `location` (défaut `swedencentral`), `tags` (map), `deploy_platform` (bool, défaut `false`) ; locaux `local.base` (`"${var.name_prefix}"`), `local.tags`, `local.role_ids` (map nom → GUID de rôle intégré, repris de Genève et complété par `key_vault_secrets_user`, `key_vault_secrets_officer`).

- [ ] **Step 1:** `.gitignore` de Genève, sans la ligne `terraform/.terraform.lock.hcl`, sans les sections Python et Node.
- [ ] **Step 2:** `versions.tf` : `required_version = ">= 1.11.0"`, providers et contraintes de la section Tech Stack plus `kubernetes ~> 2.38`, `helm ~> 3.0` (déclarés maintenant pour figer le verrou), `backend "azurerm" {}`.
- [ ] **Step 3:** `providers.tf` : azurerm avec `subscription_id = var.subscription_id`, `storage_use_azuread = true`, `features { key_vault { purge_soft_delete_on_destroy = true } }` ; cloudflare sans argument (jeton lu dans `CLOUDFLARE_API_TOKEN`). Les providers kubernetes et helm restent pour le plan 2.
- [ ] **Step 4:** `ci.yml`, déclenché sur push et pull request, sans secret : `terraform fmt -check -recursive`, `terraform init -backend=false`, `terraform validate`, `terraform test`, `tflint --recursive`, puis `Invoke-Pester` et `Invoke-ScriptAnalyzer` sur `scripts` et `spike`. Actions épinglées par version majeure.
- [ ] **Step 5:** `terraform init -backend=false && terraform validate` — attendu : `Success!`. Générer le verrou pour `windows_amd64` et `linux_amd64` (`terraform providers lock`).
- [ ] **Step 6:** Commit `Ajoute le squelette Terraform et la CI`.

### Task 3: Module `foundation`

**Files:**
- Create: `terraform/modules/foundation/{main,variables,outputs}.tf`
- Test: `terraform/modules/foundation/tests/foundation.tftest.hcl`

**Interfaces:**
- Consumes : `base`, `location`, `tags`, `tenant_id`.
- Variables : `kubernetes_version` (défaut `"1.37"`), `aks_sku_tier` (défaut `"Free"`), `node_vm_size` (défaut `"Standard_D4as_v5"`), `node_count` (défaut `3`), `ai_toolchain_operator_enabled` (bool), `public_ip_enabled` (bool), `aks_admin_group_object_ids` (list), `admin_principal_object_id` (string, nullable), `api_server_authorized_ip_ranges` (list).
- Produces (outputs) : `resource_group_name`, `resource_group_id`, `vnet_id`, `aks_subnet_id`, `postgres_subnet_id`, `cluster_id`, `cluster_name`, `cluster_principal_id`, `oidc_issuer_url`, `kubelet_object_id`, `acr_id`, `acr_login_server`, `public_ip_name`, `public_ip_address`, `log_analytics_workspace_id`, `kube_admin_config` (sensitive).

Point de départ : `terraform/modules/foundation` de Genève. Écarts imposés :
- sous-réseau `snet-postgres` `10.40.16.0/28`, délégué à `Microsoft.DBforPostgreSQL/flexibleServers` ;
- `kubernetes_version` retiré de `ignore_changes` ;
- `automatic_upgrade_channel = "patch"` et `node_os_upgrade_channel = "NodeImage"` ;
- pool Spot supprimé ; un seul pool, tous les nœuds de la même taille (snapshots Substrate liés au CPU) ;
- `local_account_disabled` inchangé (`false`) : les providers Helm du plan 2 en dépendent.

- [ ] **Step 1: Test qui échoue** : `mock_provider "azurerm" {}`, `command = plan`, assertions : version `1.37` ; `os_sku == "AzureLinux"` ; `network_data_plane == "cilium"` ; `oidc_issuer_enabled` et `workload_identity_enabled` vrais ; `node_count == 3` ; sous-réseau PostgreSQL `10.40.16.0/28` avec la délégation attendue ; avec `public_ip_enabled = false`, zéro IP publique.
- [ ] **Step 2:** `terraform test` dans le module — attendu : échec.
- [ ] **Step 3: Écrire le module.**
- [ ] **Step 4:** `terraform test` — attendu : `Success!`.
- [ ] **Step 5:** Commit `Ajoute le module foundation`.

### Task 4: Module `ai` (Foundry)

**Files:**
- Create: `terraform/modules/ai/{main,variables,outputs}.tf`
- Test: `terraform/modules/ai/tests/ai.tftest.hcl`

**Interfaces:**
- Variable `model_deployments` : `map(object({ alias = string, model_name = string, model_version = string, model_format = optional(string, "OpenAI"), sku_name = string, capacity = number, enabled = optional(bool, true) }))`. La clé est le nom du déploiement Foundry.
- Valeur par défaut, définie à la racine (Task 8) :

| Clé | alias | model_name | model_version | sku_name | capacity |
|---|---|---|---|---|---|
| `gpt-high` | `gpt-high` | `gpt-6-sol` | `2026-09-22` | `GlobalStandard` | 50 |
| `gpt-medium` | `gpt-medium` | `gpt-6.1-terra` | `2026-10-26` | `DataZoneStandard` | 50 |
| `gpt-light` | `gpt-light` | `gpt-6-luna` | `2026-09-22` | `DataZoneStandard` | 50 |

- Produces : `foundry_account_id`, `foundry_account_name`, `foundry_project_name`, `models` (map alias → `{ deployment = string, model_name = string, sku_name = string }`, entrées activées seulement).

Point de départ : module `ai` de Genève (authentification locale désactivée, diagnostics). Écart : le nom du déploiement est la clé, égale à l'alias, donc la gateway n'aura aucun nom à réécrire.

- [ ] **Step 1: Test qui échoue** : trois déploiements créés avec les noms `gpt-high`, `gpt-medium`, `gpt-light` ; `local_auth_enabled == false` ; **repli gpt-5.6** : en remplaçant seulement `model_name`/`model_version` des trois entrées (`gpt-5.6-sol`, `gpt-5.6-terra`, `gpt-5.6-luna`, `2026-07-09`), les clés de `output.models` restent identiques ; une entrée `enabled = false` disparaît de `output.models` ; deux entrées avec le même `alias` font échouer une `validation`.
- [ ] **Step 2–4:** échec, implémentation, succès (`terraform test`).
- [ ] **Step 5:** Commit `Ajoute le module ai`.

### Task 5: Module `data` (PostgreSQL)

**Files:**
- Create: `terraform/modules/data/{main,variables,outputs}.tf`
- Test: `terraform/modules/data/tests/data.tftest.hcl`

**Interfaces:**
- Consumes : `base`, `location`, `resource_group_name`, `tags`, `vnet_id`, `postgres_subnet_id`, `tenant_id`, `entra_admin` (`object({ object_id = string, name = string })` : l'identité managée du Job de préparation, créée par Task 7).
- Variables : `sku_name` (défaut `"B_Standard_B1ms"`), `postgres_version` (défaut `"17"`), `storage_mb` (défaut `32768`), `databases` (défaut `["kagent", "agentregistry"]`).
- Produces : `server_id`, `server_name`, `server_fqdn`, `databases`.

Décisions : zone DNS privée `<base>.private.postgres.database.azure.com` liée au VNet ; `public_network_access_enabled = false` ; authentification Entra et par mot de passe toutes deux actives ; administrateur Entra = `entra_admin`. Le compte administrateur local, exigé par Azure quand le mot de passe est actif, reçoit un mot de passe `ephemeral "random_password"` écrit en `administrator_password_wo` et conservé nulle part. Pas de haute disponibilité, sauvegarde 7 jours.

- [ ] **Step 1: Test qui échoue** : SKU `B_Standard_B1ms` ; accès public désactivé ; `delegated_subnet_id` égal à l'entrée ; deux bases nommées `kagent` et `agentregistry` ; administrateur Entra présent ; **aucun attribut de l'état planifié ne contient de mot de passe** (`administrator_password == null`).
- [ ] **Step 2–4:** échec, implémentation, succès.
- [ ] **Step 5:** Commit `Ajoute le module data`.

### Task 6: Module `secrets` (Key Vault)

**Files:**
- Create: `terraform/modules/secrets/{main,variables,outputs}.tf`
- Test: `terraform/modules/secrets/tests/secrets.tftest.hcl`

**Interfaces:**
- Consumes : `base`, `location`, `resource_group_name`, `tags`, `tenant_id`, `deployer_object_id`.
- Variable `generated_secrets` : `map(object({ length = optional(number, 32), special = optional(bool, false), hex = optional(bool, false) }))`.
- Variable `external_secrets` : `map(string)` (nom → valeur sensible fournie par un autre module ; sert au secret client LibreChat).
- Variable `placeholder_secrets` : `set(string)` (créés vides, remplis à la main ; sert à la clé Scaleway).
- Variable `readers` : `map(object({ principal_id = string, secrets = set(string) }))`.
- Variable `secret_version` (number, défaut `1`) : l'incrémenter régénère les secrets générés.
- Produces : `key_vault_id`, `key_vault_name`, `key_vault_uri`, `secret_names` (set).

Inventaire passé par la racine (Task 8), noms exacts dans Key Vault :

| Nom | Type | Lecteur (identité) |
|---|---|---|
| `pg-kagent-owner`, `pg-kagent-readwrite` | généré | `kagent`, `db-prep` |
| `pg-substrate-owner`, `pg-substrate-readwrite` | généré | `substrate`, `db-prep` |
| `pg-agentregistry` | généré | `agentregistry`, `db-prep` |
| `rustfs-access-key`, `rustfs-secret-key` | généré | `substrate` |
| `oauth2-cookie-grafana`, `oauth2-cookie-kagent`, `oauth2-cookie-registry` | généré, 32 octets | `portal` |
| `librechat-creds-key` (hex, 64), `librechat-creds-iv` (hex, 32), `librechat-jwt-secret`, `librechat-jwt-refresh-secret`, `librechat-meili-key`, `librechat-session-secret` | généré | `librechat` |
| `librechat-oidc-client-secret` | externe | `librechat` |
| `scaleway-api-key` | à remplir | `gateway` |

Décisions : Key Vault `kv-<base>`, mode RBAC, SKU standard, accès public, suppression réversible 7 jours, protection contre la purge désactivée. Secrets générés : `ephemeral "random_password"` (ou `random_bytes` pour `hex`) + `value_wo` / `value_wo_version = var.secret_version`. Le déployeur reçoit `Key Vault Secrets Officer` sur le coffre. Chaque lecteur reçoit `Key Vault Secrets User` **sur chaque secret listé**, jamais sur le coffre.

- [ ] **Step 1: Test qui échoue** : `rbac_authorization_enabled` vrai et `purge_protection_enabled` faux ; avec un lecteur ayant deux secrets, exactement deux affectations dont la portée se termine par `/secrets/<nom>` ; aucune affectation de lecteur à la portée du coffre ; `value` nul sur chaque secret généré ; un lecteur citant un secret inexistant fait échouer une `validation` ; `hex = true, length = 64` produit une valeur demandée sur 32 octets.
- [ ] **Step 2–4:** échec, implémentation, succès.
- [ ] **Step 5:** Commit `Ajoute le module secrets`.

### Task 7: Module `identity`

**Files:**
- Create: `terraform/modules/identity/{main,variables,outputs}.tf`
- Test: `terraform/modules/identity/tests/identity.tftest.hcl`

**Interfaces:**
- Consumes : `base`, `location`, `resource_group_name`, `tags`, `oidc_issuer_url`, `tenant_id`, `public_hosts` (map), `authorized_principal_object_ids` (set), `assign_current_principal` (bool).
- Variable `workload_identities` : `map(object({ namespace = string, service_account = string }))`. Valeur passée par la racine :

| Clé | Namespace | ServiceAccount |
|---|---|---|
| `gateway` | `agentgateway-system` | `ai-gateway` |
| `gateway-public` | `agentgateway-system` | `public-gateway` |
| `kagent` | `kagent` | `keyvault-reader` |
| `substrate` | `ate-system` | `keyvault-reader` |
| `db-prep` | `kagent` | `db-prep` |
| `librechat` | `librechat` | `keyvault-reader` |
| `agentregistry` | `agentregistry` | `keyvault-reader` |
| `portal` | `portal` | `oauth2-proxy` |
| `grafana` | `monitoring` | `kps-grafana` |

- Produces : `workload_identities` (map clé → `{ client_id, principal_id, name }`), `entra_issuer`, `entra_jwks_uri`, `gateway_api_client_id`, `gateway_api_audience`, `gateway_scope`, `librechat_client_id`, `librechat_client_secret` (sensitive), `portal_client_id`.

Point de départ : module `identity` de Genève. Écarts imposés :
- l'application « portail » n'a **pas** de secret client : elle porte un `azuread_application_federated_identity_credential` dont le sujet est `system:serviceaccount:portal:oauth2-proxy` et l'émetteur l'OIDC du cluster ;
- ses URI de redirection : `https://<hôte>/oauth2/callback` pour les clés `grafana`, `kagent`, `registry` de `public_hosts` ;
- les rôles Azure ne sont plus attribués ici mais à la racine (Task 8) ;
- les trois applications gardent `app_role_assignment_required = true` et `sign_in_audience = "AzureADMyOrg"`.

- [ ] **Step 1: Test qui échoue** (`mock_provider` azurerm et azuread) : neuf identités et neuf fédérations, sujet `system:serviceaccount:<ns>:<sa>` ; aucune ressource `azuread_application_password` pour le portail ; exactement une pour LibreChat ; trois URI de redirection portail ; l'URI LibreChat vaut `https://<chat>/oauth/openid/callback` ; un principal autorisé produit une affectation sur chacune des trois applications.
- [ ] **Step 2–4:** échec, implémentation, succès.
- [ ] **Step 5:** Commit `Ajoute le module identity`.

### Task 8: Câblage racine, DNS, budget

**Files:**
- Modify: `terraform/main.tf`, `terraform/variables.tf`, `terraform/locals.tf`
- Create: `terraform/public.tf`, `terraform/budget.tf`, `terraform/outputs.tf`, `terraform/terraform.tfvars.example`
- Test: `terraform/tests/root.tftest.hcl`

**Interfaces:**
- Variables ajoutées : `public_exposure` (`object({ zone = string, subdomain = optional(string, "events"), acme_email = string })`, nullable), `gpu_enabled` (bool, défaut `false`), `gpu_instance_type` (défaut `"Standard_NV36ads_A10_v5"`), `model_deployments` (défaut de Task 4), `budget` (`object({ amount = optional(number, 80), contact_emails = list(string) })`, nullable), `authorized_principal_object_ids`, `aks_admin_group_object_ids`, `aks_api_authorized_ip_ranges`.
- `local.public_hosts` : `chat = "<sub>.<zone>"`, `grafana = "grafana.<sub>.<zone>"`, `kagent = "kagent.<sub>.<zone>"`, `registry = "registry.<sub>.<zone>"` ; `null` si `public_exposure` est nul.
- Outputs (lus par le plan 2 et les scripts) : `resource_group_name`, `cluster_name`, `key_vault_name`, `key_vault_uri`, `postgres_fqdn`, `postgres_server_name`, `public_ip_address`, `public_hosts`, `models`, `workload_identities`, `gateway_api_audience`, `librechat_client_id`, `portal_client_id`, `tenant_id`.

Rôles attribués à la racine, par GUID :
- `gateway` et `gateway-public` → Cognitive Services User sur le compte Foundry ;
- `grafana` → Log Analytics Reader sur l'espace de travail ;
- identité de contrôle AKS → Network Contributor sur le groupe de ressources (si exposition publique) ;
- lecteurs Key Vault : via `module.secrets.readers`, selon le tableau de Task 6.

`public.tf` : enregistrements A `<sub>` et `*.<sub>`, `proxied = false`, TTL 300, repris de Genève. `budget.tf` : `azurerm_consumption_budget_subscription` filtré sur les deux groupes de ressources de la plateforme (`rg-<prefix>` et `rg-<prefix>-nodes`, où sont facturés les nœuds AKS et le nœud GPU), mensuel, alertes à 50 %, 80 % (réel) et 100 % (prévision), créé seulement si `var.budget` n'est pas nul.

- [ ] **Step 1: Test qui échoue** (tous providers simulés) : avec `public_exposure = { zone = "example.org", acme_email = "a@example.org" }`, deux enregistrements `events.example.org` et `*.events.example.org`, non proxifiés ; `subdomain = ""` fait échouer une `validation` ; sans `public_exposure`, zéro enregistrement, zéro IP publique et `output.public_hosts == null` ; budget à `80` par défaut (devise de facturation de l'abonnement, l'euro ici), absent si `budget = null` ; `deploy_platform = false` ne planifie aucune ressource `helm_release` ni `kubernetes_*` ; `name_prefix = "agwpoc"` est accepté mais le défaut vaut `agtevt`.
- [ ] **Step 2–4:** échec, implémentation, succès (`terraform test` à la racine, puis `terraform validate` et `tflint`).
- [ ] **Step 5:** `terraform.tfvars.example` : toutes les variables, sans valeur réelle (`subscription_id = "00000000-0000-0000-0000-000000000000"`).
- [ ] **Step 6:** Commit `Câble la phase 1 : DNS, budget, rôles et sorties`.

### Task 9: Scripts PowerShell

**Files:**
- Create: `scripts/Common.psm1`, `scripts/bootstrap-state.ps1`, `scripts/preflight.ps1`, `scripts/deploy.ps1`, `scripts/destroy.ps1`, `scripts/stop.ps1`, `scripts/start.ps1`
- Test: `scripts/tests/Scripts.Tests.ps1`

**Interfaces:**
- `Common.psm1` exporte : `Confirm-Subscription([string]$SubscriptionId) -> [pscustomobject]` (nom, id, tenant ; lève une erreur si l'abonnement courant diffère), `Assert-Tool([string[]]$Names)`, `Get-TerraformOutput([string]$Name)`, `Assert-ResourceGroupOwned([string]$Name, [string]$Prefix)` (lève une erreur si le nom ne commence pas par `rg-<Prefix>`).
- Tous les scripts : `-SubscriptionId` obligatoire, `-Prefix` (défaut `agtevt`), `[CmdletBinding(SupportsShouldProcess)]`.

Comportements :
- `bootstrap-state.ps1` : traduction en PowerShell de la partie stockage de `scripts/bootstrap-state.sh` de Genève (groupe `rg-<Prefix>-tfstate`, compte ZRS, clés partagées désactivées, versioning, rôle Blob Data Contributor pour l'appelant, écriture de `terraform/backend.hcl`). Les identités GitHub OIDC ne sont pas reprises.
- `preflight.ps1`, lecture seule : outils (`az`, `terraform >= 1.11`, `kubectl`, `helm`, `kubelogin`) ; fournisseurs de ressources enregistrés ; `1.37` disponible dans la région ; quota vCPU de la famille DASv5 ≥ 12 ; quota de la famille NVadsA10v5 ≥ 36 (avertissement seulement) ; présence et quota des trois modèles de `model_deployments` ; variable `CLOUDFLARE_API_TOKEN` définie. Sortie : un tableau, code de retour 1 si un contrôle bloquant échoue.
- `deploy.ps1` : `Confirm-Subscription`, `terraform init -backend-config=backend.hcl`, `terraform plan -out`, **affiche le plan et demande confirmation**, puis `apply`. Dans ce plan, phase 1 seulement. Refuse de continuer si le plan contient une destruction et que `-AllowDestroy` n'est pas passé.
- `destroy.ps1` : `Confirm-Subscription`, confirmation qui exige de retaper le nom du groupe de ressources, `terraform destroy`. Ne touche pas au groupe d'état.
- `stop.ps1` : si un pool de nœuds porte le label `kaito.sh/workspace`, s'arrête en demandant de couper le GPU d'abord (script du plan 4) ; sinon `az aks stop`, puis `az postgres flexible-server stop` ; affiche que PostgreSQL redémarrera seul au bout de 7 jours.
- `start.ps1` : `az postgres flexible-server start` (ignore « déjà démarré »), puis `az aks start`, puis attend que les nœuds soient prêts.

- [ ] **Step 1: Tests Pester qui échouent**, `az` et `terraform` simulés : `deploy.ps1` connecté à un autre abonnement lève une erreur avant tout appel `terraform` ; `deploy.ps1 -WhatIf` n'appelle pas `apply` ; un plan avec destruction s'arrête sans `-AllowDestroy` ; `destroy.ps1` s'arrête si le nom retapé diffère ; `Assert-ResourceGroupOwned 'rg-siteweb' 'agtevt'` lève une erreur ; `stop.ps1` n'appelle pas `az aks stop` quand un pool `kaito.sh/workspace` existe ; `start.ps1` réussit quand le serveur PostgreSQL répond « already started » ; `preflight.ps1` renvoie 1 quand `1.37` est absent et 0 quand seul le quota GPU manque.
- [ ] **Step 2:** `Invoke-Pester scripts` — attendu : échec.
- [ ] **Step 3: Écrire le module et les six scripts.**
- [ ] **Step 4:** Pester et PSScriptAnalyzer — attendu : verts, aucun avertissement.
- [ ] **Step 5:** Commit `Ajoute les scripts de déploiement, d'arrêt et de contrôle`.

### Task 10: README et sécurité, phase 1

**Files:**
- Modify: `README.md`
- Create: `SECURITY.md`

- [ ] **Step 1:** `README.md` en anglais : objet du dépôt et du talk (titre, date, auteurs), état d'avancement honnête (« phase 1 seulement, jamais déployé par la CI »), prérequis, les cinq commandes (`bootstrap-state`, `preflight`, `deploy`, `stop`/`start`, `destroy`), tableau des coûts horaires repris de Genève et marqué « prix d'octobre 2026, à revérifier », tableau des versions épinglées, lien vers la conception.
- [ ] **Step 2:** `SECURITY.md` : le tableau des secrets de la conception, ce qui reste dans l'état Terraform (secret client LibreChat, kubeconfig administrateur), ce qui est en accès public (Foundry, Key Vault, API AKS), et comment signaler un problème.
- [ ] **Step 3:** Vérifier qu'aucun identifiant réel ne traîne : `git grep -nE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'` ne renvoie que des GUID de rôles intégrés, des scopes Graph et l'exemple à zéros ; `git grep -n -i -E 'hotmail|gmail|smartcloudarchitect'` ne renvoie que le lien du site dans le README.
- [ ] **Step 4:** Commit `Documente la phase 1`, push, et remettre à Antoine la sortie de `terraform test` et de la CI.

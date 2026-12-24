# Plan 2 : passerelle, modèles et LibreChat

**Objectif :** installer sur le cluster de la phase 1 la passerelle agentgateway 1.8.1, les modèles Foundry publiés sous leurs alias, et LibreChat connecté par Entra ID, chaque appel de modèle passant par la passerelle avec le jeton de l'utilisateur.

**Architecture :** une seconde racine Terraform, `terraform/platform/`, avec son propre état, lit les sorties de la phase 1 et pilote le cluster par les providers `helm` et `kubernetes`. Les manifestes agentgateway vivent dans des charts Helm locaux (`charts/`), testés hors cluster. Les secrets viennent de Key Vault par External Secrets Operator et Workload Identity.

**Pile technique :** Terraform ≥ 1.11 (helm ~> 3.0, kubernetes ~> 2.38, azurerm ~> 5.6), Helm 3, helm-unittest, PowerShell 7, Pester 5. Gateway API 1.7.0, cert-manager v1.22.0, External Secrets Operator 3.0.0, agentgateway 1.8.1, chart LibreChat 3.2.4 (application v0.8.9).

**Conception :** `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`. Résultats de l'essai : `spike/RESULTATS.md`.

## Écart avec la conception, à valider par Antoine

La conception retenait « une racine, deux phases (`deploy_platform`) » et écartait « deux racines et deux états ». Ce plan prend la seconde voie, pour trois raisons apparues depuis :

1. Le cluster est arrêté par défaut. Avec un seul état, tout `plan`, même limité à Azure, interroge l'API Kubernetes et échoue cluster arrêté.
2. Avec un seul état, relancer la phase 1 sans `deploy_platform=true` détruit toute la plateforme. Genève s'en protégeait par un garde-fou dans le script ; deux états suppriment le risque.
3. La documentation du provider Kubernetes déconseille de créer le cluster et ses ressources dans la même configuration.

Coût : deux `apply` à enchaîner et un ordre de destruction à respecter, tous deux portés par les scripts. La ligne « Approches / Organisation Terraform » de la conception est mise à jour par la tâche 1.

## Contraintes globales

- Aucun secret, identifiant d'abonnement, identifiant de tenant ni adresse e-mail dans le dépôt. Aucune mention d'un assistant ou d'un outillage d'agents.
- Commits dont l'auteur est Antoine LOIZEAU, messages en français, sans autre auteur ni ligne de co-auteur. Push direct sur `main`.
- Versions épinglées, exactement celles de la pile technique. Charts OCI : `oci://ghcr.io/agentgateway/charts` (`agentgateway-crds`, `agentgateway`, version `v1.8.1`), `oci://quay.io/jetstack/charts` (`cert-manager`, `v1.22.0`), `oci://ghcr.io/external-secrets/charts` (`external-secrets`, `3.0.0`), `oci://ghcr.io/librechat-ai/librechat-chart` (`librechat`, `3.2.4`).
- Noms imposés par la phase 1 (identités fédérées) : namespace `agentgateway-system` ; Gateway interne `ai-gateway` ; Gateway publique `public-gateway` ; namespace `librechat`, ServiceAccount `keyvault-reader`. agentgateway nomme le Deployment, le Service et le ServiceAccount d'un proxy d'après sa Gateway.
- GatewayClass `agentgateway`. API `agentgateway.dev/v1alpha1`, `gateway.networking.k8s.io/v1`, `external-secrets.io/v1`.
- Aucune ressource `kubernetes_manifest` : elle exige la CRD au `plan`. Tout manifeste passe par un chart local.
- Chaque chart tiers crée ses propres ServiceAccounts ; Terraform n'en crée pas pour eux.
- Aucun script n'applique ni ne détruit sans confirmation ; `-WhatIf` s'arrête après le plan. Aucun script ne touche un groupe de ressources qui ne commence pas par `rg-<préfixe>`.
- PowerShell 7, mode strict, messages en français, commentaires en anglais. README et SECURITY.md en anglais.
- Code correct seulement sous simulation = défaut. Ce qui n'a pas été vérifié sur un vrai cluster est listé dans le README.

## Points de vigilance

1. **Cluster arrêté au moment du plan de la plateforme.** Attendu : `deploy-platform.ps1` s'arrête avant `terraform plan` avec un message qui renvoie à `start.ps1`. Test : tâche 8.
2. **La politique JWT bloque le défi ACME ou LibreChat.** Attendu : elle ne cible que la route des modèles. Test : tâche 4 (cible) et tâche 5 (aucune politique sur la Gateway publique).
3. **Le pod LibreChat démarre avant son Secret.** Attendu : la release LibreChat vient après celle qui crée l'ExternalSecret, et laisse dix minutes au pod pour démarrer ; Kubernetes relance le pod tant que le Secret manque. Test : tâche 7.
4. **Relancer la phase 1 ou la détruire avec la plateforme en place.** Attendu : la phase 1 ne voit aucune ressource Kubernetes ; `destroy.ps1` refuse tant que l'état de la plateforme n'est pas vide. Test : tâche 8.
5. **Audience du jeton.** Entra v2 met dans `aud` l'identifiant client de l'application API, pas `api://…`. Attendu : la même valeur (`gateway_api_audience`) alimente la politique JWT et `OPENID_AUDIENCE`. Test : tâche 7.

## Non vérifié à la source, à constater au premier déploiement

- Un nom de modèle avec espace et parenthèses (`gpt-high (foundry)`) : le schéma l'accepte, aucun test amont ne l'exerce. Repli par variable (tâche 6).
- Appels Foundry réels et défi HTTP-01 avec agentgateway 1.8.1 : prouvés à Genève sur la 1.5 seulement.
- URL cliente `/v1` derrière une route `PathPrefix /` dont le backend est `AgentgatewayModel "*"` : déduite du code.
- Registre `quay.io` et `cr.agentgateway.dev` : non joignables depuis l'environnement de rédaction ; `ghcr.io/agentgateway/charts` a été vérifié et est retenu.

---

### Tâche 1 : ajustements de la phase 1

**Fichiers :**
- Modifier : `terraform/locals.tf`, `terraform/outputs.tf`, `terraform/versions.tf`, `terraform/.terraform.lock.hcl`, `terraform/tests/root.tftest.hcl`
- Modifier : `scripts/bootstrap-state.ps1`, `scripts/tests/Scripts.Tests.ps1`
- Modifier : `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md` (ligne « Organisation Terraform »)

**Interfaces :**
- Produit, sorties racine nouvelles : `node_resource_group_name`, `public_ip_name`, `foundry_account_name`, `foundry_project_name`, `gateway_scope` (forme `api://<id client>/agents.invoke`), `acme_email` (nul sans `public_exposure`). Aucune sortie ne porte de kubeconfig ni d'identifiant d'abonnement.
- Produit, secret Key Vault nouveau : `librechat-mongodb-root-password` (généré, 32 caractères, lecteur `librechat`).
- Produit : `bootstrap-state.ps1` écrit aussi `terraform/platform/backend.hcl` (même compte, `key = "agentic-platform-cluster.tfstate"`) et `terraform/platform/state.auto.tfvars` (`state_resource_group`, `state_storage_account`, `state_container`).

- [ ] **Étape 1 : tests en échec.** Dans `root.tftest.hcl` : chaque sortie nouvelle existe et vaut la valeur attendue (`node_resource_group_name == "rg-agtevt-nodes"` avec le préfixe par défaut, `gateway_scope` se termine par `/agents.invoke`, `acme_email == null` par défaut) ; `librechat-mongodb-root-password` figure dans les secrets générés et son seul lecteur est l'identité `librechat`. Dans `Scripts.Tests.ps1` : `bootstrap-state.ps1` écrit les deux fichiers de `terraform/platform/`, avec la clé d'état distincte ; aucun des deux ne contient l'identifiant d'abonnement.
- [ ] **Étape 2 :** lancer, constater l'échec.
- [ ] **Étape 3 :** implémenter. Retirer `kubernetes` et `helm` de `required_providers` de la racine phase 1 et régénérer le verrou. Réécrire la ligne de la conception : deux racines, deux états, avec les trois raisons de ce plan.
- [ ] **Étape 4 :** `terraform fmt -check -recursive`, `validate`, `test`, `tflint --recursive` ; Pester ; PSScriptAnalyzer. Tout vert.
- [ ] **Étape 5 :** commit « Prépare la phase 1 pour la racine de la plateforme ».

### Tâche 2 : squelette de la racine `terraform/platform` et CI des charts

**Fichiers :**
- Créer : `terraform/platform/{versions,providers,variables,data,locals,outputs}.tf`, `terraform/platform/.terraform.lock.hcl`, `terraform/platform/.tflint.hcl`, `terraform/platform/tests/platform.tftest.hcl`
- Créer : `charts/README.md` (une ligne par chart local, complétée par les tâches suivantes)
- Modifier : `.github/workflows/ci.yml`, `.gitignore`

**Interfaces :**
- Consomme : sorties de la phase 1 par `data "terraform_remote_state" "azure"` (backend `azurerm`, `use_azuread_auth = true`, clé `agentic-platform.tfstate`).
- Produit : `local.azure` = sorties de la phase 1 ; providers `kubernetes` et `helm` configurés depuis `data "azurerm_kubernetes_cluster"` (`kube_admin_config`) ; variables `subscription_id`, `state_resource_group`, `state_storage_account`, `state_container`.
- Produit, variables fonctionnelles, toutes avec défaut : `model_label_format` (`"%s (%s)"`, repli `"%s-%s"`), `token_limit_per_user_per_hour` (`200000`), `request_limit_per_user_per_minute` (`60`), `metrics_user_label` (`true`), `local_model` (objet nul par défaut : `{ name, base_url, served_model }`), `scaleway_model` (objet nul par défaut : `{ name, base_url, served_model }`).

- [ ] **Étape 1 : test en échec.** `platform.tftest.hcl` simule `azurerm`, `helm` et `kubernetes`, remplace l'état distant par `override_data` (valeurs réalistes : préfixe `agtevt`, trois modèles, `public_hosts` nul) et vérifie que `plan` réussit et que `output.gateway_base_url == "http://ai-gateway.agentgateway-system.svc.cluster.local/v1"`.
- [ ] **Étape 2 :** lancer, constater l'échec.
- [ ] **Étape 3 :** implémenter le squelette. Verrou pour `linux_amd64` et `windows_amd64`.
- [ ] **Étape 4 : CI.** Ajouter à `ci.yml` : `terraform fmt/validate/test/tflint` pour `terraform/platform` ; pour chaque dossier de `charts/`, `helm lint`, `helm unittest` (plugin helm-unittest épinglé) et `helm template | kubeconform -strict -ignore-missing-schemas` (kubeconform épinglé). Les étapes tolèrent l'absence de `charts/*/`.
- [ ] **Étape 5 :** tout vert en local ; commit « Ajoute la racine Terraform de la plateforme ».

### Tâche 3 : socle du cluster (Gateway API, cert-manager, External Secrets, agentgateway)

**Fichiers :**
- Créer : `charts/gateway-api-crds/` (`Chart.yaml` version `1.7.0`, `templates/standard-install.yaml` = manifeste officiel `standard-install.yaml` de la version v1.7.0, non modifié, avec en tête un commentaire donnant l'URL d'origine)
- Créer : `terraform/platform/base.tf`
- Modifier : `terraform/platform/tests/platform.tftest.hcl`, `charts/README.md`

**Interfaces :**
- Produit : releases `gateway-api-crds` (namespace `kube-system`), `cert-manager` (namespace `cert-manager`), `external-secrets` (namespace `external-secrets`), `agentgateway-crds` et `agentgateway` (namespace `agentgateway-system`). Les tâches suivantes dépendent de `helm_release.agentgateway`, `helm_release.external_secrets`, `helm_release.cert_manager`.

Décisions :
- Ordre imposé par `depends_on` : CRD Gateway API, puis cert-manager et External Secrets, puis `agentgateway-crds`, puis `agentgateway`. cert-manager ne cherche les CRD Gateway API qu'au démarrage.
- cert-manager : `crds.enabled = true`, `config.gatewayAPI.enabled = true`.
- Toutes les releases : `wait = true`, `atomic = true`, `create_namespace = true`. Les webhooks de cert-manager et d'External Secrets doivent répondre avant les charts des tâches suivantes.
- agentgateway : `monitoring.enabled = false` (Prometheus arrive au plan 4).

- [ ] **Étape 1 : test en échec.** Vérifier pour chaque release : dépôt, chart, version exacts ; les deux valeurs cert-manager ; `agentgateway` dépend de `agentgateway-crds`, cert-manager dépend des CRD Gateway API (assertion sur les versions et dépôts ; l'ordre se relit dans le code).
- [ ] **Étape 2 :** constater l'échec, implémenter, constater le succès. `helm lint charts/gateway-api-crds`.
- [ ] **Étape 3 :** commit « Installe le socle du cluster ».

### Tâche 4 : chart `gateway`, partie interne

**Fichiers :**
- Créer : `charts/gateway/{Chart.yaml,values.yaml,values.schema.json}`, `charts/gateway/templates/{parameters-internal,gateway-internal,route-models,policy-jwt,policy-ratelimit,policy-metrics,model-costs}.yaml`, `charts/gateway/tests/internal_test.yaml`
- Créer : `terraform/platform/gateway.tf` ; modifier le test de la racine

**Interfaces :**
- Consomme : `local.azure.tenant_id`, `gateway_api_audience`, `workload_identities["gateway"].client_id`.
- Produit : Gateway `ai-gateway` (Service `ClusterIP`), écouteur `llm` (HTTP 80, `allowedRoutes.kinds` = `HTTPRoute` seulement, namespaces `Same`) ; HTTPRoute `models` (`PathPrefix /`, `backendRefs` : `group: agentgateway.dev`, `kind: AgentgatewayModel`, `name: "*"`) ; `helm_release.gateway`.

Décisions :
- Les modèles se rattachent à la **route** `models`, pas à l'écouteur : les politiques JWT et de limite ciblent alors une HTTPRoute, forme prouvée, et la route `/mcp` du plan 3 cohabitera sur la même Gateway.
- `AgentgatewayParameters` `ai-gateway` : Service `ClusterIP` ; annotation `azure.workload.identity/client-id` sur le ServiceAccount ; label de pod `azure.workload.identity/use: "true"` ; `modelCatalog.sources[0].configMap.name: model-costs`.
- Politique JWT : `targetRefs` → HTTPRoute `models` ; `mode: Strict` ; émetteur `https://login.microsoftonline.com/<tenant>/v2.0` ; `audiences: [<gateway_api_audience>]` ; `jwks.remote.url` = `…/<tenant>/discovery/v2.0/keys`.
- Limites : deux règles `rateLimit.local` sur la même route, clé `jwt.oid` : `tokens` par `Hours`, `requests` par `Minutes`, valeurs des variables. Commentaire : compteur en mémoire, par réplique.
- Métriques : politique `frontend.metrics.attributes.add` ciblant la Gateway, attribut `user` = `default(jwt.preferred_username, default(jwt.oid, "anonymous"))`, rendue seulement si `metrics_user_label`.
- `model-costs` : ConfigMap, clé `catalog.json`, fournisseur `azure`, une entrée par nom de déploiement. Tarifs en variable `model_prices` (carte nom de déploiement → `{ input, output }` en dollars par million de jetons, vide par défaut : sans entrée, le catalogue intégré s'applique).

- [ ] **Étape 1 : tests helm-unittest en échec** (`internal_test.yaml`) : le Service du proxy est `ClusterIP` ; l'écouteur `llm` n'accepte que `HTTPRoute` ; la politique JWT cible `HTTPRoute/models` et aucune Gateway ; `audiences` et l'émetteur portent les valeurs passées ; les deux règles de limite ont la clé `jwt.oid` ; la politique de métriques disparaît avec `metricsUserLabel=false` ; `values.schema.json` refuse un `tenantId` vide.
- [ ] **Étape 2 :** constater l'échec, écrire le chart, constater le succès ; `helm lint`.
- [ ] **Étape 3 :** `gateway.tf` : `helm_release.gateway` (chart local, `depends_on` agentgateway). Test racine : les valeurs passées au chart reprennent `gateway_api_audience` et l'identifiant client de l'identité `gateway`.
- [ ] **Étape 4 :** commit « Ajoute la passerelle interne et ses politiques ».

### Tâche 5 : chart `gateway`, partie publique

**Fichiers :**
- Créer : `charts/gateway/templates/{parameters-public,gateway-public,cluster-issuer}.yaml`, `charts/gateway/tests/public_test.yaml`
- Modifier : `charts/gateway/values.yaml`, `values.schema.json`, `terraform/platform/gateway.tf`, test racine

**Interfaces :**
- Consomme : `local.azure.public_hosts`, `public_ip_name`, `resource_group_name`, `acme_email`, `workload_identities["gateway-public"].client_id`.
- Produit : Gateway `public-gateway` avec écouteurs `http` (80) et `https-chat` (443, `hostname` = hôte du chat, `tls.mode: Terminate`, `certificateRefs` → Secret `public-chat-tls`) ; ClusterIssuer `letsencrypt`. Les deux écouteurs acceptent les HTTPRoutes des namespaces portant le label `agentic.io/public: "true"`.

Décisions :
- Tout ce bloc est rendu seulement si `public.enabled` ; Terraform le met à vrai quand `public_hosts` n'est pas nul.
- Service `LoadBalancer`, annotations `service.beta.kubernetes.io/azure-pip-name`, `azure-load-balancer-resource-group`, et `azure-load-balancer-health-probe-protocol: tcp` (une sonde HTTP sur `/` recevrait une redirection).
- Annotation `cert-manager.io/cluster-issuer: letsencrypt` sur la Gateway. Solveur `http01.gatewayHTTPRoute` avec `parentRefs` → `public-gateway`, `sectionName: http`.
- Aucune politique JWT ni de limite sur la Gateway publique : LibreChat s'authentifie lui-même, et le défi ACME doit passer.
- Les écouteurs Grafana, kagent et registre arrivent aux plans 3 et 4.

- [ ] **Étape 1 : tests en échec** (`public_test.yaml`) : sans `public.enabled`, aucun des trois objets n'est rendu ; avec, les trois annotations du Service portent les valeurs passées ; le solveur vise l'écouteur `http` ; aucune `AgentgatewayPolicy` ne cible `public-gateway` ; le schéma refuse `public.enabled=true` sans `acmeEmail`.
- [ ] **Étape 2 :** constater l'échec, implémenter, constater le succès.
- [ ] **Étape 3 :** test racine : `public.enabled` suit `public_hosts`. Commit « Ajoute la passerelle publique et le certificat ».

### Tâche 6 : chart `models`

**Fichiers :**
- Créer : `charts/models/{Chart.yaml,values.yaml,values.schema.json}`, `charts/models/templates/{foundry,local,scaleway,scaleway-secret}.yaml`, `charts/models/tests/models_test.yaml`
- Créer : `terraform/platform/models.tf` ; modifier le test racine

**Interfaces :**
- Consomme : `local.azure.models` (alias → `{ deployment, model_name, sku_name }`), `foundry_account_name`, `foundry_project_name`, `key_vault_uri`, variables `model_label_format`, `local_model`, `scaleway_model`.
- Produit : un `AgentgatewayModel` par modèle, `parentRefs` → HTTPRoute `models` ; `output.published_models` (liste des noms publiés, alias Foundry en tête dans l'ordre `gpt-high`, `gpt-medium`, `gpt-light`).

Décisions :
- Nom publié (`match.model`) : `format(model_label_format, alias, famille)`, famille `foundry`, `local GPU` ou `scaleway`. Nom de l'objet : `<alias>-<famille>` en DNS-1123.
- Foundry : `provider: Azure`, `azure.resourceType: Foundry`, `resourceName`, `projectName` ; `policies.auth.azure.workloadIdentity: {}` ; `policies.transformations` : champ `model`, expression CEL = le nom du déploiement entre guillemets.
- Local (rendu si `local_model` non nul) : `provider: OpenAI`, `baseURL`, transformation vers `served_model`. Aucune bascule : pas de `virtualModel`.
- Scaleway (rendu si `scaleway_model` non nul) : `provider: OpenAI`, `baseURL`, `policies.auth.secretRef.name: scaleway-api-key`. Le Secret vient d'un `SecretStore` `key-vault` et d'un `ExternalSecret` du namespace `agentgateway-system`, authentifiés par le ServiceAccount `ai-gateway` ; clé de données `Authorization`, valeur nue.

- [ ] **Étape 1 : tests en échec** : trois modèles Foundry rendus avec les noms `gpt-high (foundry)`… ; avec `labelFormat="%s-%s"`, `gpt-high-foundry` ; la transformation porte le nom du déploiement entre guillemets ; aucun objet local ni Scaleway par défaut ; avec `scaleway` renseigné, le modèle, le SecretStore et l'ExternalSecret apparaissent et aucune clé n'est dans les valeurs ; aucun `virtualModel` nulle part.
- [ ] **Étape 2 :** constater l'échec, implémenter, constater le succès.
- [ ] **Étape 3 :** `models.tf` (`depends_on` : `helm_release.gateway`, `helm_release.external_secrets`). Test racine : repli gpt-5.6 dans l'état distant → mêmes trois noms publiés, déploiements différents.
- [ ] **Étape 4 :** commit « Publie les modèles derrière la passerelle ».

### Tâche 7 : LibreChat

**Fichiers :**
- Créer : `charts/librechat-support/{Chart.yaml,values.yaml,values.schema.json}`, `templates/{namespace-labels,serviceaccount,secretstore,externalsecret-env,externalsecret-mongodb,httproute}.yaml`, `tests/support_test.yaml`
- Créer : `terraform/platform/librechat.tf`, `terraform/platform/files/librechat.yaml.tftpl` ; modifier le test racine

**Interfaces :**
- Consomme : `local.azure.librechat_client_id`, `gateway_scope`, `gateway_api_audience`, `tenant_id`, `key_vault_uri`, `public_hosts`, `workload_identities["librechat"].client_id`, `output.published_models`.
- Produit : namespace `librechat` (label `agentic.io/public: "true"`), Secrets `librechat-credentials-env` et `librechat-mongodb`, release `librechat`, HTTPRoute `librechat`.

Décisions :
- Deux releases : `librechat-support` (chart local, `wait = true`) puis `librechat` (chart officiel), la seconde dépendant de la première. L'ExternalSecret a `refreshInterval: 1h`. Helm n'attend pas qu'un ExternalSecret soit prêt : la release `librechat` a donc `wait = true` et `timeout = 600`, le pod restant en attente du Secret puis démarrant seul.
- `librechat-credentials-env` : clés `CREDS_KEY`, `CREDS_IV`, `JWT_SECRET`, `JWT_REFRESH_SECRET`, `MEILI_MASTER_KEY`, `OPENID_SESSION_SECRET`, `OPENID_CLIENT_SECRET`, chacune depuis son secret Key Vault. `OPENID_CLIENT_ID` passe par `configEnv` (ce n'est pas un secret).
- `librechat-mongodb` : clé `mongodb-root-password` depuis `librechat-mongodb-root-password`.
- Valeurs du chart officiel : `global.librechat.existingSecretName` et `meilisearch.auth.existingMasterKeySecret` = `librechat-credentials-env` ; `mongodb.auth.existingSecret` = `librechat-mongodb` ; `ingress.enabled = false` ; `librechat-rag-api.enabled = false` ; `updateStrategy.type = Recreate` (disque ReadWriteOnce).
- `configEnv` : `OPENID_ISSUER` (émetteur v2 du tenant), `OPENID_CALLBACK_URL=/oauth/openid/callback`, `OPENID_SCOPE="openid profile email offline_access <gateway_scope>"`, `OPENID_REUSE_TOKENS=true`, `OPENID_AUDIENCE=<gateway_api_audience>`, `ALLOW_SOCIAL_LOGIN=true`, `ALLOW_SOCIAL_REGISTRATION=true`, `ALLOW_EMAIL_LOGIN=false`, `ALLOW_REGISTRATION=false`, `OPENID_AUTO_REDIRECT=true`, `OPENID_USERNAME_CLAIM=preferred_username`, `DOMAIN_CLIENT` et `DOMAIN_SERVER` = `https://<hôte du chat>`, ou `http://localhost:3080` sans exposition publique.
- `librechat.yaml` : un seul endpoint personnalisé `Passerelle`, `baseURL` = `output.gateway_base_url`, en-tête `Authorization: "Bearer {{LIBRECHAT_OPENID_ACCESS_TOKEN}}"`, `apiKey` non vide et inutilisée, `models.fetch: true`, `models.default` = noms publiés, `titleModel` = nom publié de `gpt-light`. Aucun endpoint vers Foundry ni vers KAITO. Pas de `mcpServers` (plan 3).
- HTTPRoute (rendue si exposition publique) : `parentRefs` → `public-gateway`, `sectionName: https-chat`, filtre `RequestHeaderModifier` qui fixe `X-Forwarded-Proto: https`, backend `librechat:3080`.

- [ ] **Étape 1 : tests en échec.** helm-unittest : les sept clés du Secret d'environnement et leur secret Key Vault d'origine ; SecretStore en `authType: WorkloadIdentity` avec `serviceAccountRef: keyvault-reader` ; annotations d'identité du ServiceAccount ; HTTPRoute absente sans hôte public, et portant l'en-tête avec. Test racine : `OPENID_AUDIENCE` égale exactement l'audience passée à la politique JWT ; `OPENID_SCOPE` contient `gateway_scope` ; le fichier rendu ne contient ni `services.ai.azure.com` ni `openai.azure.com` ; `titleModel` est un nom publié ; la release `librechat` dépend de `librechat-support` et a un délai de 600 secondes.
- [ ] **Étape 2 :** constater l'échec, implémenter, constater le succès.
- [ ] **Étape 3 :** commit « Installe LibreChat derrière la passerelle ».

### Tâche 8 : scripts de la plateforme

**Fichiers :**
- Créer : `scripts/deploy-platform.ps1`, `scripts/destroy-platform.ps1`, `scripts/Test-Platform.ps1`
- Modifier : `scripts/Common.psm1`, `scripts/destroy.ps1`, `scripts/preflight.ps1`, `scripts/tests/Scripts.Tests.ps1`

**Interfaces :**
- `Get-ClusterPowerState -Prefix <p>` → `Running` | `Stopped` (dans `Common.psm1`).
- `Test-PlatformStateEmpty` → booléen, par `terraform state list` dans `terraform/platform`.
- Les trois scripts prennent `-SubscriptionId` (obligatoire), `-Prefix` (`agtevt`) ; les deux premiers `-WhatIf`, `deploy-platform.ps1` aussi `-AllowDestroy`.

Décisions :
- `deploy-platform.ps1` : confirme l'abonnement ; refuse si le cluster n'est pas `Running` (message : lancer `start.ps1`) ; `terraform init -backend-config=backend.hcl` dans `terraform/platform` ; `plan -out` ; contrôle des suppressions comme `deploy.ps1` ; confirmation ; applique le plan enregistré ; supprime le fichier de plan dans `finally`.
- `destroy-platform.ps1` : même garde sur l'état du cluster ; applique un plan de destruction vérifié ; demande de retaper le nom du cluster.
- `destroy.ps1` : refuse si `Test-PlatformStateEmpty` est faux, en nommant `destroy-platform.ps1`.
- `Test-Platform.ps1`, lecture seule, par `kubectl port-forward` vers `ai-gateway` : `GET /v1/models` sans jeton répond 401 ; avec un jeton obtenu par `az account get-access-token --scope <gateway_scope>`, la liste contient les noms publiés ; un appel `chat/completions` sur `gpt-light` répond 200 ; un modèle inconnu répond 404 `model_not_found`. Une ligne `OUI` ou `NON` par contrôle, code de sortie 1 au premier `NON`. Le jeton n'est jamais affiché.
- `preflight.ps1` : `helm` devient bloquant ; avertissement si `quay.io`, `ghcr.io` ou `registry.librechat.ai` ne répondent pas.

- [ ] **Étape 1 : tests Pester en échec** : refus cluster arrêté, sans appel à `terraform plan` ; `destroy.ps1` refuse avec un état de plateforme non vide et n'appelle aucun `terraform` destructif ; `-WhatIf` n'applique rien ; le plan appliqué est le plan enregistré ; `Test-Platform.ps1` sort en 1 si `/v1/models` répond 200 sans jeton, et n'écrit jamais la valeur du jeton.
- [ ] **Étape 2 :** constater l'échec, implémenter, constater le succès ; PSScriptAnalyzer sans défaut.
- [ ] **Étape 3 :** commit « Ajoute les scripts de la plateforme ».

### Tâche 9 : documentation

**Fichiers :**
- Modifier : `README.md`, `SECURITY.md`, `charts/README.md`

Contenu imposé :
- Le déroulé en deux temps (`deploy.ps1`, puis `start.ps1` si besoin, puis `deploy-platform.ps1`, puis `Test-Platform.ps1`) et l'ordre de destruction inverse.
- Le tableau des modèles publiés et la variable de repli des noms.
- Les limites : compteur de jetons en mémoire et par réplique, fenêtre d'une heure au plus ; pas de message personnalisé quand un modèle n'a pas de backend (503 « no backends available »).
- La liste « non vérifié à la source » de ce plan, reprise telle quelle, et la liste de contrôle manuelle après déploiement (connexion Entra, liste des modèles par utilisateur, certificat émis, 401 sans jeton).
- SECURITY.md : chemin du jeton de l'utilisateur (LibreChat → passerelle, jeton retiré après validation) ; Secrets Kubernetes créés par External Secrets et leur origine ; image MongoDB `bitnamilegacy` figée ; registres d'images sollicités.
- Statut : rien de ce plan n'a tourné sur un cluster tant qu'Antoine ne l'a pas déployé.

- [ ] **Étape 1 :** écrire, puis vérifier chaque commande, paramètre, chemin et nom de variable contre le code.
- [ ] **Étape 2 :** commit « Documente la plateforme ».

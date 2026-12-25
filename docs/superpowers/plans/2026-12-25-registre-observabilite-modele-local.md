# Plan 4 : registre, observabilité et modèle local

**Objectif :** terminer la plateforme de la conception : Prometheus et Grafana (derrière Entra ID) avec deux tableaux de bord d'usage et de coût, agentregistry en catalogue consultable derrière Entra ID, et le modèle local Phi-4-mini servi par KAITO sur un nœud GPU allumé et éteint par script.

**Architecture :** tout s'ajoute à `terraform/platform/` et à son état, sauf deux retouches de la phase 1 (tâche 1). La supervision est la release `kps` (kube-prometheus-stack) installée avant agentgateway. Les trois interfaces (kagent, Grafana, registre) partagent le chart `portal` et une release oauth2-proxy par interface. Le registre n'a aucune authentification propre : sa route publique n'accepte que la lecture, et seul un Job interne écrit le catalogue. Le modèle local reste publié en permanence ; quand le GPU est éteint, une politique de la passerelle répond à sa place par un message clair. `gpu-start.ps1` et `gpu-stop.ps1` basculent `gpu_enabled` dans un fichier `gpu.auto.tfvars` et appliquent.

**Pile technique :** celle du plan 3, plus kube-prometheus-stack 96.9.5 (Prometheus 3.17.0, Grafana 13.4.1, prometheus-operator 0.96.0), agentregistry 0.5.0, KAITO 0.6.0 et gpu-provisioner 0.3.5 (module géré d'AKS 1.37), promtool 3.17.0 pour la CI.

**Conception :** `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`. Les plans 2 et 3 décrivent ce qui existe. Faits vérifiés à la source : `plan4-facts-a.md` (registre, Grafana, métriques, prix) et `plan4-facts-b.md` (KAITO, GPU, scripts), fournis avec chaque tâche.

## Écarts avec la conception, à valider par Antoine

1. **`gpu_enabled` change de racine.** Aujourd'hui c'est une variable de la phase 1 qui ne sert à rien. Retenu : `gpu_enabled` et `gpu_instance_type` deviennent des variables de `terraform/platform/` ; les scripts GPU écrivent `terraform/platform/gpu.auto.tfvars` (ignoré par git). Un `gpu_enabled` resté dans `terraform/terraform.tfvars` ne provoque qu'un avertissement.
2. **Suppression du pool GPU.** La conception disait « KAITO ne le fait pas ». Le code amont le supprime, mais après la disparition du Workspace ; la documentation Microsoft du module géré dit de le faire à la main. Retenu : `gpu-stop.ps1` supprime le Workspace, attend la disparition du pool, le supprime lui-même après un délai, et échoue avec un message « encore facturé » s'il en reste un.
3. **Nœud GPU sous Ubuntu.** Le pilote de la carte A10 ne prend pas en charge Azure Linux, et KAITO ne choisit pas l'OS. Exception assumée à « Azure Linux partout ».
4. **Modèle local toujours publié.** Retenu : `Phi-4-mini-local-gpu` reste dans la liste des modèles ; GPU éteint, la passerelle répond 503 avec le code `local_model_stopped` et un message. Pendant le chargement du modèle (jusqu'à 20 minutes), la réponse reste un 503 brut. Coût : le modèle est visible dans LibreChat même éteint. `kaito_model = null` le retire entièrement.
5. **Registre en lecture seule depuis Internet.** agentregistry n'a ni authentification ni mode lecture seule : derrière oauth2-proxy, tout utilisateur connecté pourrait créer et supprimer des entrées. Retenu : la route publique n'accepte que `GET` et `HEAD` ; le catalogue est écrit par un Job du cluster. Effet sur l'interface (boutons d'ajout en erreur) non vérifié.
6. **Contenu du catalogue.** agentregistry n'accepte comme « Model » que le fournisseur `bedrock`. Retenu : le catalogue contient les agents de `var.agents` et le serveur MCP de kagent, pas les modèles.
7. **Droits du chart agentregistry.** Par défaut il crée un ClusterRole avec écriture sur tous les Secrets, derrière une API sans authentification. Retenu : `rbac.enabled = false`.
8. **Rôle PostgreSQL du registre.** Rien ne le crée aujourd'hui. Retenu : un Job dans le namespace `agentregistry`, sous l'identité administratrice existante, ce qui demande un second identifiant fédéré en phase 1 (un passage de `deploy.ps1`). Le rôle reçoit `CREATE` sur sa base (les migrations l'exigent) et une limite de 10 connexions, parce que le serveur `B1ms` n'en offre que 35 à partager avec kagent et Substrate.
9. **Ce que Prometheus ne collecte pas.** Le registre (son port de métriques est aussi son API d'écriture), le contrôleur kagent (métriques internes seulement, TLS et droits supplémentaires) et LibreChat (secret supplémentaire). La conception citait kagent ; reporté.
10. **Stockage de Prometheus.** Sans volume, chaque `stop.ps1` efface l'historique d'usage. Retenu : un volume de 20 Gio, 15 jours de rétention. C'est un disque managé facturé, qui survit à `destroy-platform.ps1` jusqu'à sa suppression ou celle du cluster.
11. **Grafana.** Tous les utilisateurs sont `Viewer` ; les tableaux de bord ne changent que par git. Alertmanager désactivé (aucun destinataire défini).
12. **Étiquettes de métriques.** Les métriques de la passerelle portent le nom de déploiement (`gpt-medium`), pas le nom publié, et ne distinguent pas le modèle local de Scaleway. Retenu : deux attributs bornés, `model` (nom publié, sinon `other`) et `family` (`foundry`, `local-gpu`, `scaleway`, `other`). L'agent appelé par `invoke_agent` n'est pas une étiquette ; les appels de modèle faits par un agent le sont déjà (`user="agent-<nom>"`).
13. **Prix.** Les trois modèles Foundry sont déjà tarifés par le catalogue intégré de la passerelle. Le modèle local n'a pas de prix au jeton : son coût apparaît « non tarifé », avec une note dans le tableau de bord. `model_prices` accepte désormais un fournisseur, pour Scaleway.
14. **Deux interrupteurs** : `monitoring_enabled` et `registry_enabled`, vrais par défaut, comme `kagent_enabled`.
15. **Aucun nœud GPU n'a jamais été créé.** L'essai du plan 1 n'était qu'une validation à blanc. Le composant qui crée le pool n'indique pas de sous-réseau alors que le cluster a le sien : l'issue est inconnue. Le premier `gpu-start.ps1` sera le vrai test. Le repli (pool GPU créé par Terraform, que KAITO adopte) n'est pas écrit dans ce plan.

## Contraintes globales

- Celles du plan 3, inchangées : aucun secret, identifiant d'abonnement ou de tenant, adresse e-mail ; contrôle `git grep` du dépôt vide, y compris dans les JSON de tableaux de bord et le contenu du catalogue ; commits au nom d'Antoine LOIZEAU, en français, sans co-auteur, push direct sur `main` ; aucune ressource `kubernetes_manifest` ; règle de version des charts locaux ; releases `atomic = true` ; PowerShell 7 strict, messages en français, commentaires en anglais ; README et SECURITY.md en anglais ; rien ne touche un groupe de ressources hors `rg-<préfixe>`.
- Versions épinglées. `oci://ghcr.io/prometheus-community/charts` (`kube-prometheus-stack`, `96.9.5`) ; `oci://ghcr.io/agentregistry-dev/agentregistry/charts` (`agentregistry`, `0.5.0`, sans `v`) ; image `ghcr.io/agentregistry-dev/agentregistry/server:v0.5.0` ; images des Jobs : celles de `charts/kagent-bootstrap/values.yaml`, étiquette et empreinte ; promtool 3.17.0 avec l'empreinte de `plan4-facts-a.md`.
- Noms imposés par la phase 1 : release `kps` dans `monitoring` (ServiceAccount `kps-grafana`) ; `agentregistry/keyvault-reader` (lit `pg-agentregistry`) ; `portal/oauth2-proxy` (lit `oauth2-cookie-grafana`, `oauth2-cookie-registry`) ; hôtes `grafana.<base>`, `registry.<base>`.
- Noms imposés par l'amont : Service `kps-grafana:80` (conteneur 3000), Prometheus `kps-kube-prometheus-stack-prometheus:9090`, source de données d'uid `prometheus` ; Service `agentregistry:12121` (conteneur 8080), pods `app.kubernetes.io/name=agentregistry` ; Workspace `kaito.sh/v1beta1` sans champ `spec`, Service du nom du Workspace, port 80 vers 5000, pods `kaito.sh/workspace=<nom>`, modèle servi `phi-4-mini-instruct`.
- Seuls les namespaces étiquetés `agentic.io/public=true` attachent des routes à la Gateway publique : `portal` l'est, `monitoring`, `agentregistry` et `local-model` ne le sont pas.
- Aucun script ne crée de ressource payante sans confirmation : `gpu-start.ps1` garde `ConfirmImpact = 'High'` et nomme la taille de VM dans la question.
- Aucun basculement silencieux entre modèles : pas de `virtualModel`.
- Un fait marqué `UNCONFIRMED` dans les fichiers de faits reste une hypothèse : le signaler dans le rapport si la tâche en dépend. Ce qui n'a pas été vérifié sur un vrai cluster est listé dans le README.

## Ordre des releases

`cert-manager`, External Secrets → **`monitoring-support` → `kps`** → `agentgateway` (avec `monitoring.enabled`) → namespaces → … ordre du plan 3 … → `gateway` → `models` → `kagent` → `agents` → `librechat` ; **`dashboards`** après `kps` ; **`registry-support` → `agentregistry` → `registry-catalog`** après External Secrets (et après `agents` pour le catalogue) ; **`local-model`** après `models`, seulement si `gpu_enabled` ; `portal` puis une release oauth2-proxy par interface, après `gateway`.

Avec `monitoring_enabled = false`, `registry_enabled = false` et `kaito_model = null`, le plan Terraform est celui du plan 3.

## Points de vigilance

1. **Grafana joignable sans oauth2-proxy.** En mode `auth.proxy`, quiconque atteint le port 3000 choisit son identité par un en-tête. Attendu : `auth.proxy` n'est activé que si l'hôte public existe, et une NetworkPolicy n'admet sur 3000 que les pods `oauth2-proxy-grafana` de `portal` et le namespace `monitoring`. Tests : tâches 2 et 4.
2. **Écriture dans le registre depuis Internet.** Attendu : la route publique du registre ne correspond qu'à `GET` et `HEAD` ; un `POST /v0/apply` par l'hôte public ne reçoit jamais 200. Tests : tâche 4 (rendu), tâche 8 (appel réel).
3. **Job de catalogue qui réussit à tort.** `/v0/apply` renvoie toujours 200. Attendu : le Job échoue si un résultat vaut `failed` ou si la liste est vide. Test : tâche 6, avec un faux `curl`.
4. **Cardinalité des métriques.** Le nom de modèle vient du client. Attendu : tout nom hors de la liste publiée donne `model="other"`, `family="other"`. Test : tâche 3 (rendu, et sonde sur le binaire agentgateway 1.8.1 comme à la tâche 4 du plan 3).
5. **GPU éteint mais encore facturé.** Attendu : `gpu-stop.ps1` ne se termine avec succès que si aucun pool ne porte l'étiquette `kaito.sh/workspace` ; `stop.ps1` refuse d'arrêter le cluster dans le cas contraire. Test : tâche 8.
6. **`gpu.auto.tfvars` incohérent.** Attendu : si le plan est refusé ou si l'application échoue avant tout changement, le fichier retrouve son contenu précédent. Test : tâche 8.
7. **Garde-fou de destruction contourné.** Éteindre le GPU détruit une release. Attendu : `gpu-stop.ps1` n'accepte que la destruction de `helm_release.local_model` ; toute autre destruction dans le plan l'arrête. Test : tâche 8.
8. **Interrupteurs à `false`.** Attendu : rendu par défaut du chart `gateway` identique octet pour octet, aucune release de ce plan. Tests : tâches 2, 3, 6, 7.

## Non vérifié à la source, à constater sur le cluster

Dans l'ordre du risque :

1. Création du pool GPU sans identifiant de sous-réseau sur ce cluster ; offre, quota et capacité de `Standard_NV36ads_A10_v5` en France Central ; droits de l'identité du module géré ; tier Free avec un vrai nœud GPU.
2. Qui supprime le pool sur le module géré, et en combien de temps.
3. `directResponse` conditionnel sur `llm.requestModel`, et son affichage dans LibreChat.
4. Les attributs CEL `model` et `family` acceptés et bornés par une vraie passerelle ; le nom de modèle renvoyé par Azure, dont dépend le calcul du coût.
5. Premier démarrage d'agentregistry dans sa fenêtre de 10 secondes (connexion et migrations) sur un `B1ms` froid ; son comportement à la limite de 10 connexions.
6. Interface du registre sous une route `GET`/`HEAD` seulement.
7. Démarrage de Grafana avec `initDatasources` et `watchMethod: LIST` ; connexion de bout en bout par oauth2-proxy.
8. Place sur le pool système : kube-prometheus-stack n'a aucune demande de ressources par défaut, celles de ce plan sont des estimations.
9. Activation de la supervision d'agentgateway sur un cluster existant (redémarrage des proxys ?) ; deux certificats Let's Encrypt de plus sur la Gateway publique.
10. Arrêt et redémarrage du cluster après une session GPU.

---

### Task 1: retouches de la phase 1

**Fichiers :**
- Modifier : `terraform/locals.tf`, `terraform/modules/identity/` (`main.tf`, `variables.tf`), `terraform/variables.tf`, `terraform/outputs.tf`, `terraform/main.tf` (commentaire), `terraform/terraform.tfvars.example`, `terraform/tests/*.tftest.hcl`

**Interfaces :**
- Produit : un second identifiant fédéré sur l'identité `db-prep`, sujet `system:serviceaccount:agentregistry:db-prep` (le premier, `kagent/db-prep`, est inchangé).
- Retire : variables et sorties `gpu_enabled`, `gpu_instance_type` de la phase 1.

- [ ] **Étape 1 : tests en échec** : `db_prep_is_federated_to_both_namespaces` (deux sujets exacts) ; `phase1_declares_no_gpu_variable` (les deux sorties absentes).
- [ ] **Étape 2 :** `terraform -chdir=terraform test` échoue sur ces deux tests.
- [ ] **Étape 3 : implémenter.** Le module `identity` accepte plusieurs sujets par identité sans changer l'adresse des identifiants existants (sinon bloc `moved`).
- [ ] **Étape 4 :** tests, `fmt`, `validate`, `tflint` verts ; contrôle `git grep` vide.
- [ ] **Étape 5 : commit** « Fédère la préparation de base du registre et sort le GPU de la phase 1 ».

### Task 2: supervision (`kps`)

**Fichiers :**
- Créer : `terraform/platform/monitoring.tf`, `charts/monitoring-support/` (`Chart.yaml` 0.1.0, `values.yaml`, `values.schema.json`, `templates/networkpolicy-grafana.yaml`, `tests/`), `charts/.schemas/fetch-monitoring.sh`
- Modifier : `terraform/platform/base.tf`, `variables.tf`, `locals.tf`, `outputs.tf`, `tests/platform.tftest.hcl`, `.github/workflows/ci.yml`, `charts/.schemas/README.md`, `scripts/destroy-platform.ps1` (rappel du volume) et son test

**Interfaces :**
- Produit, variables : `monitoring_enabled` (bool, `true`) ; `prometheus_retention_days` (nombre, `15`, 1 à 90) ; `prometheus_storage_gb` (nombre, `20`, 5 à 200).
- Produit, locals : `monitoring_namespace = "monitoring"`, `grafana_host = try(local.public_hosts.grafana, null)`, `registry_host` (idem), `grafana_proxy_instance = "oauth2-proxy-grafana"`.
- Produit, ressources (`count = var.monitoring_enabled ? 1 : 0`) : `kubernetes_namespace_v1.monitoring`, `helm_release.monitoring_support`, `helm_release.kps` (nom `kps`).
- Modifie : `helm_release.agentgateway` dépend de `kps` et reçoit `monitoring.enabled = var.monitoring_enabled`.
- Produit, schémas : `PodMonitor` et `ServiceMonitor` (`monitoring.coreos.com/v1`), générés depuis les CRD de prometheus-operator `v0.96.0` avec empreintes épinglées, ignorés par git ; la CI appelle le script.

Valeurs de `kps` (détail et pièges : `plan4-facts-a.md` §3.2 et §3.3) :

| Bloc | Valeurs |
|---|---|
| Composants coupés | `alertmanager`, `kubeControllerManager`, `kubeScheduler`, `kubeEtcd`, `kubeProxy` : `enabled = false` ; `grafana.testFramework.enabled = false` ; `crds.upgradeJob` laissé à faux |
| Sélecteurs | les cinq `prometheus.prometheusSpec.*SelectorNilUsesHelmValues = false` |
| Prometheus | `retention = "<jours>d"`, `storageSpec` avec une demande de `<Gio>Gi`, demandes 200m / 1Gi, limite mémoire 2Gi |
| Demandes des autres | Grafana 100m / 256Mi ; opérateur et kube-state-metrics 50m / 128Mi ; node-exporter 50m / 64Mi |
| Sidecars Grafana | `sidecar.dashboards.skipReload = true`, `folderAnnotation = "grafana_folder"`, `provider.foldersFromFilesStructure = true` ; `sidecar.datasources = { skipReload = true, initDatasources = true, watchMethod = "LIST" }` |
| `grafana.ini`, seulement si `grafana_host` existe | `server.root_url = https://<hôte>` ; `auth.disable_login_form = true`, `auth.disable_signout_menu = true` ; `auth.basic.enabled = false` ; `auth.proxy = { enabled = true, header_name = "X-Forwarded-Preferred-Username", header_property = "username", auto_sign_up = true }` ; `users.auto_assign_org_role = "Viewer"` |

Sans hôte public, Grafana garde sa connexion par défaut (mot de passe généré par le chart, accès par `kubectl port-forward`).

Le chart `monitoring-support` ne contient que la NetworkPolicy de Grafana (pods `app.kubernetes.io/name=grafana`, port 3000) : entrée depuis les pods `app.kubernetes.io/instance=<grafana_proxy_instance>` du namespace `portal`, et depuis le namespace `monitoring`. Il s'installe avant `kps`.

- [ ] **Étape 1 : tests en échec.** Terraform : `kps_is_pinned_and_named` ; `kps_precedes_agentgateway` ; `aks_unreachable_exporters_are_off` ; `prometheus_selects_every_monitor` ; `grafana_proxy_auth_only_with_public_host` (sans hôte : aucune clé `auth.proxy`) ; `grafana_sidecars_do_not_need_basic_auth` (les trois valeurs des sidecars) ; `nothing_from_monitoring_when_disabled` (et `monitoring.enabled` faux sur agentgateway) ; `monitoring_limits_are_bounded`. helm-unittest : la NetworkPolicy n'admet que les deux sources, sur 3000 seulement.
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.** Vérifier le rendu en appliquant les valeurs au chart 96.9.5 téléchargé depuis les releases GitHub (le registre OCI n'est pas joignable d'ici) : ServiceAccount `kps-grafana`, conteneur d'initialisation des sources en `METHOD=LIST`, aucune charge sans demande de ressources.
- [ ] **Étape 4 :** `destroy-platform.ps1` rappelle le volume de Prometheus, comme il le fait pour `rustfs-data` ; test Pester.
- [ ] **Étape 5 :** toutes les suites vertes ; contrôle `git grep` vide.
- [ ] **Étape 6 : commit** « Installe Prometheus et Grafana ».

### Task 3: chart `gateway` 0.4.0 (écouteurs, étiquettes, prix)

**Fichiers :**
- Modifier : `charts/gateway/` (`Chart.yaml`, `values.yaml`, `values.schema.json`, `templates/gateway-public.yaml`, `templates/policy-metrics.yaml`, `templates/model-costs.yaml`, `ci/`, `tests/`), `terraform/platform/gateway.tf`, `terraform/platform/models.tf`, `terraform/platform/variables.tf`, `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Produit, valeurs : `public.grafanaHost`, `public.registryHost` (chaînes optionnelles) → écouteurs `https-grafana`, `https-registry`, Secrets `public-grafana-tls`, `public-registry-tls` ; `metrics.models` (liste de `{ name, family }`) ; `modelCosts` indexé par fournisseur.
- Produit, local : `published_model_families` (liste de `{ name, family }` pour chaque modèle publié ; familles `foundry`, `local-gpu`, `scaleway`).
- Modifie, variable `model_prices` : map nom de modèle → `{ input, output, cache_read = optional, cache_write = optional, provider = optional("azure") }`, fournisseurs admis `azure` et `openai` ; description corrigée : la clé est le nom de modèle renvoyé par le fournisseur (`gpt-6.1-terra`), pas l'alias.
- Les hôtes Grafana et registre sont passés au chart hors de la condition `kagent_enabled` : `grafanaHost` si `monitoring_enabled`, `registryHost` laissé nul jusqu'à la tâche 6.

Attributs ajoutés à `gateway-metrics`, rendus seulement si `metrics.models` n'est pas vide : `model` vaut `llm.originalModel` s'il figure dans la liste, sinon `"other"` ; `family` vaut la famille du modèle, sinon `"other"`. Les valeurs sont des chaînes.

- [ ] **Étape 1 : tests en échec.** helm-unittest : écouteurs présents seulement avec leur hôte ; expression de `model` contenant exactement les noms publiés ; `family` par correspondance ; prix répartis par fournisseur ; taux de cache rendus seulement s'ils sont fournis. `tests/default_render_test.sh` : rendu par défaut inchangé. Terraform : `gateway_listens_for_grafana_only_with_monitoring` ; `metrics_know_every_published_model` ; `prices_accept_a_provider` (et refus de `mistral`).
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 : sonde.** Si le binaire agentgateway 1.8.1 est disponible, charger la politique rendue et constater : modèle publié → étiquette exacte ; modèle inconnu → `other` ; catalogue de prix avec un fournisseur `openai` accepté sans avertissement. Sinon l'écrire dans le rapport comme non vérifié.
- [ ] **Étape 5 :** suites vertes ; contrôle `git grep` vide.
- [ ] **Étape 6 : commit** « Étiquette les métriques par modèle et ouvre les écouteurs des interfaces ».

### Task 4: portail à plusieurs interfaces, Grafana derrière Entra ID

**Fichiers :**
- Modifier : `charts/portal/` (0.2.0 : `values.schema.json`, `templates/httproute.yaml`, `tests/`), `terraform/platform/portal.tf`, `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Produit, valeur du chart : `uis.<nom>.methods` (liste optionnelle de méthodes HTTP ; absente : toute méthode, comme aujourd'hui).
- Modifie : `local.portal_enabled = local.public_hosts != null` ; `local.uis` construit par interface : `kagent` si `kagent_enabled`, `grafana` si `monitoring_enabled` ; chaque entrée porte `host`, `cookie_secret`, `listener`, `upstream`, `extra_args`, `methods`.
- Remplace `helm_release.oauth2_proxy_kagent` par `helm_release.oauth2_proxy` en `for_each` sur `local.uis`, nom `oauth2-proxy-<nom>`, avec `moved { from = helm_release.oauth2_proxy_kagent[0], to = helm_release.oauth2_proxy["kagent"] }`.
- Amont de Grafana : `http://kps-grafana.monitoring.svc.cluster.local:80`.

Arguments communs : ceux d'aujourd'hui, `cookie-expire = 55m` compris. Propres à kagent : `pass-authorization-header`, `api-route`. Grafana n'en a aucun en propre et ne reçoit pas `pass-authorization-header`.

- [ ] **Étape 1 : tests en échec.** helm-unittest : une interface avec `methods = ["GET","HEAD"]` rend deux correspondances, sans méthode une seule. Terraform : `portal_exists_without_kagent` (hôtes publics, `kagent_enabled = false`, `monitoring_enabled = true` : release `oauth2-proxy-grafana` seule) ; `kagent_proxy_keeps_its_address` (bloc `moved`, valeurs de la release kagent inchangées) ; `oauth2_proxy_flags_are_the_expected_ones` devient un jeu de clés exact par interface ; `grafana_proxy_sends_no_bearer`.
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 :** suites vertes ; contrôle `git grep` vide.
- [ ] **Étape 5 : commit** « Publie Grafana derrière Entra ID ».

### Task 5: tableaux de bord

**Fichiers :**
- Créer : `charts/dashboards/` (`Chart.yaml` 0.1.0, `values.yaml`, `values.schema.json`, `templates/configmaps.yaml`, `files/usage-et-cout.json`, `files/agents-et-mcp.json`, `tests/dashboards_test.sh`, `tests/metrics.txt`, `tests/*_test.yaml`)
- Modifier : `terraform/platform/monitoring.tf`, `terraform/platform/tests/platform.tftest.hcl`, `.github/workflows/ci.yml` (promtool épinglé), `charts/README.md`

**Interfaces :**
- Consomme : attributs `user`, `model`, `family` (tâche 3) ; métriques de `plan4-facts-a.md` §4.1 ; métriques vLLM de `plan4-facts-b.md` §5.
- Produit : `helm_release.dashboards` (namespace `monitoring`, après `kps`), une ConfigMap par fichier, étiquette `grafana_dashboard: "1"`, annotation `grafana_folder: "Plateforme"`.

Tous les panneaux filtrent `gateway="agentgateway-system/ai-gateway"`, utilisent la source d'uid `prometheus`, `schemaVersion` 42, un `uid` fixe, sans `id` ni `__inputs`.

| Tableau | Panneaux |
|---|---|
| Usage et coût | coût sur la période par famille, par modèle, par utilisateur ; jetons d'entrée et de sortie par modèle (jamais la somme des quatre types) ; délai du premier jeton p95 par modèle ; refus 429 par utilisateur ; recherches de prix non exactes par modèle, avec la note « le modèle local n'est pas tarifé au jeton : son coût est celui du nœud GPU » ; rangée « Modèle local » : requêtes en cours et en attente, jetons générés, délai du premier jeton (métriques `vllm:*`, vides GPU éteint) |
| Agents et MCP | appels d'outils MCP par outil et par résultat ; erreurs de la passerelle sur `/mcp` ; jetons, coût et erreurs des appels de modèle faits par les agents (`user=~"agent-.*"`), par agent |

- [ ] **Étape 1 : test en échec** `tests/dashboards_test.sh` : JSON valide, `title` et `uid` présents et uniques, `schemaVersion` 42, aucune source autre que `prometheus`, chaque cible a une expression ; chaque expression passe `promtool promql format` après remplacement des variables Grafana ; chaque nom de métrique figure dans `tests/metrics.txt` (liste tirée des deux fichiers de faits). Le script échoue proprement si promtool manque.
- [ ] **Étape 2 :** il échoue (fichiers absents).
- [ ] **Étape 3 : écrire** les deux tableaux et le chart. Le JSON est lu par `.Files.Get`, jamais écrit dans un gabarit.
- [ ] **Étape 4 :** vérifier qu'une expression volontairement cassée et un nom de métrique inventé font chacun échouer le script, puis les retirer.
- [ ] **Étape 5 :** suites vertes ; contrôle `git grep` vide.
- [ ] **Étape 6 : commit** « Ajoute les tableaux de bord d'usage et des agents ».

### Task 6: agentregistry

**Fichiers :**
- Créer : `terraform/platform/registry.tf`, `charts/registry-support/` (0.1.0 : ServiceAccounts, SecretStores, ExternalSecrets, Job de base, NetworkPolicy, `files/db-prep.sh`, `files/token.sh`, `tests/`), `charts/registry-catalog/` (0.1.0 : ConfigMap du catalogue, Job, `files/apply.sh`, `tests/`)
- Modifier : `terraform/platform/variables.tf`, `locals.tf`, `portal.tf` (interface `registry`), `gateway.tf` (`registryHost`), `tests/platform.tftest.hcl`, `charts/README.md`

**Interfaces :**
- Produit, variable : `registry_enabled` (bool, `true`).
- Produit, ressources (`count` sur `registry_enabled`) : `kubernetes_namespace_v1.registry` (`agentregistry`), `helm_release.registry_support` (`wait_for_jobs`), `helm_release.agentregistry`, `helm_release.registry_catalog` (`wait_for_jobs`, seulement si `kagent_enabled`).
- Interface `registry` du portail : amont `http://agentregistry.agentregistry.svc.cluster.local:12121`, `methods = ["GET", "HEAD"]`, aucun argument propre.

`registry-support` :

| Objet | Rôle |
|---|---|
| ServiceAccount `keyvault-reader`, SecretStore | lit `pg-agentregistry` |
| ExternalSecret → `agentregistry-database`, clé `AGENT_REGISTRY_DATABASE_URL` | `postgres://agentregistry:<mot de passe encodé pour une URL>@<fqdn>:5432/agentregistry?sslmode=require` |
| ServiceAccount `db-prep` (identité `db-prep`), SecretStore, ExternalSecret du mot de passe | préparation de la base |
| Job `registry-db-prep-<version>` | mêmes mécanismes que `kagent-bootstrap` (jeton Entra, `PGOPTIONS`, images épinglées) ; base `agentregistry` ; crée le rôle `agentregistry` s'il manque, sinon remet son mot de passe ; `GRANT CONNECT, CREATE ON DATABASE agentregistry` ; `ALTER ROLE agentregistry CONNECTION LIMIT 10` ; s'arrête avant `psql` si le mot de passe est vide |
| NetworkPolicy sur les pods du registre, port 8080 | entrée depuis les pods `oauth2-proxy-registry` de `portal` et depuis les pods du Job de catalogue |

Valeurs de `agentregistry` : base externe par `secretRef` (`agentregistry-database`), `rbac.enabled = false`, `config.agentRegistryMcpPort = "0"`. Le jeton du ServiceAccount reste monté.

`registry-catalog` : une ConfigMap YAML multi-documents (`ar.dev/v1alpha1`) avec un `MCPServer` `kagent` (`remote`, URL interne `/mcp` de la passerelle, celle de `librechat.tf`) et un `Agent` par entrée de `var.agents` (titre, description) ; un Job `registry-catalog-<version>-<empreinte du contenu>` qui envoie `POST /v0/apply` puis exige `(.results | length > 0) and all(.results[]; .status != "failed")`.

- [ ] **Étape 1 : tests en échec.** Scripts (faux `psql`, faux `curl`) : mot de passe vide → arrêt sans `psql` ; SQL rejouable ; réponse 200 avec un `failed` → échec ; liste vide → échec ; tout `created`/`unchanged` → succès. helm-unittest : NetworkPolicy aux deux sources ; aucun ClusterRole ; chaîne de connexion encodée. Terraform : `registry_is_pinned` ; `registry_has_no_cluster_rights` ; `registry_route_is_read_only` ; `catalog_lists_every_agent` ; `no_catalog_without_kagent` ; `nothing_from_registry_when_disabled`.
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.** Rendre le chart amont depuis le dépôt de sources (étiquette `v0.5.0`) avec les valeurs retenues pour vérifier noms et ports.
- [ ] **Étape 4 :** suites vertes, kubeconform compris ; contrôle `git grep` vide.
- [ ] **Étape 5 : commit** « Installe le registre d'agents en lecture seule ».

### Task 7: modèle local KAITO

**Fichiers :**
- Créer : `terraform/platform/local-model.tf`, `charts/local-model/` (0.1.0 : Workspace, ConfigMap optionnelle, NetworkPolicy, PodMonitor, `tests/`), `charts/.schemas/fetch-kaito.sh` (CRD Workspace de KAITO `v0.6.0`, empreinte épinglée)
- Modifier : `charts/models/` (version mineure : `templates/local-stopped.yaml`, valeurs, tests), `terraform/platform/models.tf`, `variables.tf`, `locals.tf`, `outputs.tf`, `tests/platform.tftest.hcl`, `.github/workflows/ci.yml`

**Interfaces :**
- Produit, variables : `gpu_enabled` (bool, `false`) ; `gpu_instance_type` (`"Standard_NV36ads_A10_v5"`) ; `kaito_model` (objet ou `null` ; défaut `{ name = "Phi-4-mini", preset = "phi-4-mini-instruct", served_model = "phi-4-mini-instruct", max_model_len = null }`). Validation : `kaito_model` et `local_model` ne sont pas définis ensemble ; `gpu_enabled` exige `kaito_model`.
- Produit, locals : `local_model_namespace = "local-model"`, `kaito_workspace` (nom du modèle en minuscules), `kaito_base_url = "http://<workspace>.local-model.svc.cluster.local/v1"`. `local.local_models` vient de `kaito_model` quand `local_model` est nul : le nom publié reste `Phi-4-mini-local-gpu`, que le GPU soit allumé ou non.
- Produit, ressources : `kubernetes_namespace_v1.local_model` (si `kaito_model` n'est pas nul, hors de la release) ; `helm_release.local_model` (`count = gpu_enabled ? 1 : 0`, après `models`).
- Produit, sorties : `gpu_enabled`, `kaito_workspace`, `local_model_namespace`, `local_model_published_name` (nul sans `kaito_model`).
- Produit, valeur du chart `models` : `local.stopped` (vrai quand `kaito_model` existe et que `gpu_enabled` est faux) → `AgentgatewayPolicy` `local-model-off` sur la HTTPRoute `models`, `traffic.directResponse.conditional` : condition `llm.requestModel == "<nom publié>"`, statut 503, en-tête `content-type` JSON, corps `{"error":{"message":"Le modèle local est arrêté. Lancez gpu-start.ps1.","type":"server_error","code":"local_model_stopped"}}`.

Chart `local-model` : Workspace (`resource.count = 1`, `instanceType`, `labelSelector` obligatoire, `inference.preset.name`, `inference.config` seulement si `max_model_len` est fourni) ; NetworkPolicy d'entrée seulement, pods `kaito.sh/workspace=<nom>`, port 5000, depuis les pods `gateway.networking.k8s.io/gateway-name=ai-gateway` d'`agentgateway-system` et depuis `monitoring` ; PodMonitor sur le port 5000 par numéro, seulement si `monitoring_enabled`. Aucune politique de sortie (le conteneur d'initialisation télécharge les poids depuis `mcr.microsoft.com`).

- [ ] **Étape 1 : tests en échec.** helm-unittest : Workspace sans `spec`, champs exacts ; NetworkPolicy sur 5000 et deux sources ; pas de PodMonitor sans supervision ; politique `local-model-off` rendue seulement si `stopped`, condition sur le nom publié exact ; toujours aucun `virtualModel`. Terraform : `local_model_is_published_gpu_on_or_off` (même liste de modèles publiés dans les deux cas) ; `stopped_message_only_when_gpu_off` ; `workspace_only_when_gpu_on` ; `kaito_and_manual_local_model_are_exclusive` ; `gpu_needs_a_kaito_model` ; `nothing_local_without_kaito_model` (plan du plan 3).
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 : sonde.** Si le binaire agentgateway 1.8.1 est disponible : avec la politique, le modèle local → 503 et le corps attendu, un autre modèle et `GET /v1/models` → inchangés, appel sans jeton → 401. Sinon, non vérifié dans le rapport.
- [ ] **Étape 5 :** suites vertes ; contrôle `git grep` vide.
- [ ] **Étape 6 : commit** « Publie le modèle local servi par KAITO ».

### Task 8: scripts GPU et contrôles

**Fichiers :**
- Créer : `scripts/gpu-start.ps1`, `scripts/gpu-stop.ps1`
- Modifier : `scripts/Common.psm1`, `scripts/stop.ps1`, `scripts/start.ps1`, `scripts/preflight.ps1`, `scripts/Test-Platform.ps1`, `scripts/tests/Scripts.Tests.ps1`

**Interfaces :**
- Produit, `Common.psm1` : `Get-KubectlOutput` (renvoie la sortie, là où `Invoke-Kubectl` n'affiche que) ; `Set-GpuFlag -Enabled <bool>` (écrit `terraform/platform/gpu.auto.tfvars`, renvoie l'ancien contenu) et `Restore-GpuFlag` ; `Get-GpuPool` (pools portant l'étiquette de nœud `kaito.sh/workspace`, même filtre que `stop.ps1`) ; `Assert-PlanDestroyAllowed -Only <adresses>` (n'autorise que ces destructions).
- Les deux scripts suivent le squelette de `deploy-platform.ps1` : outils, abonnement confirmé, groupe de ressources vérifié, plan enregistré, affiché, confirmé, appliqué.

Comportement :

| Script | Déroulé |
|---|---|
| `gpu-start.ps1` | refuse si le cluster est arrêté ou si `kaito_model` n'est pas publié ; contrôles de `preflight` pour le GPU, en échec ; écrit le drapeau ; plan ; la question de confirmation nomme la taille de VM et rappelle la facturation à l'heure ; applique ; attend `WorkspaceSucceeded` (45 minutes) ; au dépassement, affiche les conditions du Workspace et dit que le nœud est facturé ; drapeau restauré si le plan est refusé ou si l'application échoue sans changement |
| `gpu-stop.ps1` | écrit le drapeau ; plan ; n'accepte que la destruction de `helm_release.local_model` ; applique ; attend la disparition des pools GPU (15 minutes) ; ensuite `az aks nodepool delete` sur ces noms seulement, nouvelle attente ; s'il en reste : échec, message « encore facturé », noms des pools |
| `stop.ps1` | s'il existe un pool GPU ou si le drapeau est vrai, appelle `gpu-stop.ps1` ; revérifie ; refuse toujours d'arrêter s'il reste un pool |
| `start.ps1` | n'allume jamais le GPU ; affiche la commande `gpu-start.ps1` |
| `preflight.ps1` | lit le drapeau : quota GPU en avertissement éteint, en échec allumé ; ajoute le quota régional total de vCPU, l'offre exacte de la taille par `az vm list-skus` (absente ou restreinte pour l'abonnement), et `mcr.microsoft.com` à la sonde des registres |
| `Test-Platform.ps1` | modèle local : GPU allumé, une réponse 200 ; éteint, 503 et code `local_model_stopped` ; Prometheus (redirection de port) : au moins une série `agentgateway_requests_total` ; hôtes publics Grafana et registre sans session : redirection vers la connexion, jamais 200 ; `POST /v0/apply` sur l'hôte public du registre : jamais 200 ; Scaleway configuré et réponse 401 ou 403 : message disant que la clé de Key Vault est encore la valeur d'attente. Chaque ligne n'apparaît que si le composant est activé |

- [ ] **Étape 1 : tests Pester en échec**, un par ligne des points de vigilance 5, 6 et 7, plus : `gpu-start` refuse un cluster arrêté ; la question nomme la taille de VM ; dépassement du délai → conditions affichées et mention de la facturation ; `gpu-stop` ne supprime que les pools étiquetés ; `stop.ps1` appelle `gpu-stop` puis refuse s'il reste un pool (le test existant du refus est adapté) ; `start.ps1` n'appelle jamais `gpu-start` ; `preflight` renvoie 0 avec le seul quota GPU manquant quand le drapeau est faux, et un échec quand il est vrai ; taille non offerte → échec nommé ; chaque nouveau contrôle de `Test-Platform`, cas OUI et cas NON ; aucun jeton dans la sortie ni dans `$Error`.
- [ ] **Étape 2 :** les tests échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 :** Pester et PSScriptAnalyzer verts ; contrôle `git grep` vide.
- [ ] **Étape 5 : commit** « Allume et éteint le GPU par script ».

### Task 9: documentation

**Fichiers :**
- Modifier : `README.md`, `SECURITY.md`, `charts/README.md`, `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`, `terraform/platform/terraform.tfvars.example`

Contenu, vérifié ligne par ligne contre le code :

- README : état du dépôt ; les trois interrupteurs et l'ordre de déploiement conseillé (phase 1 à repasser une fois pour l'identifiant fédéré ; supervision, registre, puis premier `gpu-start.ps1`) ; Grafana, les deux tableaux de bord et ce qu'ils ne montrent pas ; le registre, son catalogue et l'absence de purge ; le modèle local : démarrage, durée, arrêt, coût à l'heure sans chiffre non sourcé, nœud Ubuntu ; l'exemple Scaleway avec le délai d'une heure d'External Secrets ; ce qui survit à une destruction (volume de Prometheus) ; mise à jour des CRD de Prometheus à la main ; contrôles après déploiement ; la liste « non vérifié sur un cluster » de ce plan, avec la commande qui tranche chaque point, et le repli si le pool GPU ne se crée pas.
- SECURITY.md : Grafana en `auth.proxy` et sa seule protection (NetworkPolicy) ; registre sans authentification, route en lecture seule, écriture possible depuis le cluster par les pods admis ; droits du chart retirés ; second sujet fédéré de l'identité administratrice de PostgreSQL ; modèle local sans jeton, protégé par sa NetworkPolicy ; limite de connexions du registre.
- Conception : les quinze écarts, aux lignes qu'ils contredisent.

- [ ] **Étape 1 :** écrire.
- [ ] **Étape 2 :** liens relatifs, blocs de code fermés, contrôle `git grep` vide ; aucune phrase n'affirme une vérification sur un vrai cluster.
- [ ] **Étape 3 : commit** « Documente le registre, la supervision et le modèle local ».

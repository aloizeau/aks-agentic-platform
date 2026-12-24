# Plan 3 : kagent et agents

**Objectif :** installer kagent 1.1.1 et Agent Substrate 1.1.0 sur la plateforme du plan 2, publier deux agents d'exemple qui appellent `gpt-medium` par la passerelle, les rendre utilisables depuis LibreChat comme outils MCP, et publier l'interface kagent derrière Entra ID.

**Architecture :** tout s'ajoute à la racine `terraform/platform/` et à son état. Les étapes que la CLI `kagent install` fait hors Helm (autorités de certification, rôles PostgreSQL) deviennent deux Jobs d'un chart local `kagent-bootstrap`. Les agents s'authentifient auprès de la passerelle par un jeton signé par Substrate (`actorJwt`), validé par la même politique JWT que les utilisateurs. Le point `/mcp` de kagent est une seconde route de la Gateway interne, avec sa propre politique. L'interface passe par oauth2-proxy, sans secret client.

**Pile technique :** celle du plan 2, plus kagent 1.1.1, Agent Substrate 1.1.0, kagent-tools 0.3.2 (sous-chart de kagent), oauth2-proxy 7.15.6 (chart 10.7.4), PostgreSQL 17, RustFS 1.0.3 (livré par le chart `substrate`).

**Conception :** `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`. Résultats de l'essai : `spike/RESULTATS.md`. Le plan 2 (`2026-12-24-passerelle-modeles-librechat.md`) décrit ce qui existe déjà.

## Écarts avec la conception, à valider par Antoine

La lecture des sources de kagent 1.1.1 et de Substrate 1.1.0 contredit la conception sur huit points. La tâche 9 met la conception à jour.

1. **Jeton des agents.** La conception disait « jeton de leur ServiceAccount ». Les agents sont des acteurs Substrate dans des pods partagés, sans jeton Kubernetes. Retenu : `ModelConfig.spec.actorJwt`, un jeton ES384 émis par `https://idp.ate-system.svc`, sans secret.
2. **Limite par agent.** Le `sub` du jeton change à chaque session. Retenu : une audience par agent (`agent-<nom>`) et une limite indexée sur `jwt.aud[0]`. L'audience est une étiquette de quota choisie par qui écrit le ModelConfig, pas une preuve d'identité. La passerelle refuse un jeton Substrate qui ne porte pas exactement une audience.
3. **Autorités de certification.** Aucune image publiée ne contient l'outil qui les génère. Retenu : un Job télécharge le binaire `kubectl-ate` de la version 1.1.0 depuis GitHub, vérifie son empreinte épinglée, puis l'exécute. Coût : le cluster doit joindre `github.com` au premier déploiement. Les autorités expirent après 365 jours et rien ne les renouvelle : suffisant pour le 2 février 2027, à documenter.
4. **Clés RustFS.** Le chart `substrate` ne les accepte qu'en valeurs claires. Retenu : Terraform les lit dans Key Vault par une ressource éphémère et les passe en valeur en écriture seule ; elles restent hors de l'état Terraform mais visibles dans la spec du pod et dans le Secret de release Helm, namespace `ate-system`. Appliqué : le repli prévu à la tâche 3, donc les deux clés sont dans l'état de la plateforme.
5. **Mode `trusted-proxy`.** Il ne lit pas d'en-têtes `X-*` : il lit `Authorization: Bearer <JWT>` sans vérifier la signature. Conséquences : la passerelle doit retransmettre le jeton vers `/mcp`, oauth2-proxy doit transmettre le jeton d'identité, et les NetworkPolicies sont la seule protection du contrôleur. Identifiant d'utilisateur : la revendication `oid`, identique dans LibreChat et dans l'interface.
6. **Outils MCP exposés à LibreChat.** Le point `/mcp` de kagent publie 27 outils, dont l'exécution en bac à sable et la suppression de sessions. Retenu : la passerelle n'en laisse passer que deux, `list_agents` et `invoke_agent`.
7. **Session de l'interface.** L'application « portail » ne demande pas de jeton de rafraîchissement. Retenu : cookie oauth2-proxy de 55 minutes, puis reconnexion silencieuse. Aucun changement en phase 1.
8. **Interrupteur `kagent_enabled`.** Absent de la conception. Retenu : variable booléenne, vraie par défaut ; à `false`, la plateforme est exactement celle du plan 2. Elle permet un premier déploiement en deux temps.

La charge mesurée dans les charts est d'environ 1 vCPU et 3 Gio de demandes, pas 2 vCPU : le pool 3 × `Standard_D4as_v5` suffit.

## Contraintes globales

- Aucun secret, identifiant d'abonnement, identifiant de tenant ni adresse e-mail dans le dépôt. Aucune mention d'un assistant ou d'un outillage d'agents : la commande `git grep` de contrôle du dépôt doit rester vide, y compris dans les valeurs Helm et les schémas générés.
- Commits dont l'auteur est Antoine LOIZEAU, messages en français, sans autre auteur ni ligne de co-auteur. Push direct sur `main`.
- Versions épinglées. Charts : `oci://ghcr.io/kagent-dev/kagent/helm` (`kagent-crds`, `kagent`, version `1.1.1`) ; `oci://ghcr.io/kagent-dev/substrate/helm` (`substrate-crds`, `substrate-podcert`, `substrate-atelet`, `substrate`, version `1.1.0`) ; `https://oauth2-proxy.github.io/manifests` (`oauth2-proxy`, `10.7.4`). Images des Jobs épinglées par étiquette et empreinte.
- Noms imposés par la phase 1 (identités fédérées et lecteurs Key Vault) : `kagent/keyvault-reader` (lit `pg-kagent-owner`, `pg-kagent-readwrite`) ; `ate-system/keyvault-reader` (lit `pg-substrate-owner`, `pg-substrate-readwrite`, `rustfs-access-key`, `rustfs-secret-key`) ; `kagent/db-prep` (administrateur Entra de PostgreSQL, lit les quatre mots de passe) ; `portal/oauth2-proxy` (lit `oauth2-cookie-kagent`, sujet fédéré de l'application « portail »).
- Noms imposés par les charts amont : namespaces `kagent`, `ate-system`, `podcertificate-controller-system` ; Services `kagent-controller:8083`, `kagent-ui:8080` ; Secrets `kagent-postgres-owner` (clé `ownerConnectionString`), `kagent-postgres-readwrite` (clé `readWriteConnectionString`), `substrate-postgres-owner`, `substrate-postgres-readwrite` (mêmes clés), `kagent-rustfs-credentials` (clés `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`).
- API `api.kagent.dev/v1alpha3`, `agentgateway.dev/v1alpha1`, `gateway.networking.k8s.io/v1`, `external-secrets.io/v1`, `networking.k8s.io/v1`.
- Aucune ressource `kubernetes_manifest`. Les namespaces sont des `kubernetes_namespace_v1` ; tout autre manifeste passe par un chart local.
- Règle des charts locaux (`charts/README.md`) : tout changement de contenu monte la version du chart, et la release Terraform suit.
- Releases Helm `atomic = true`, comme au plan 2.
- Aucun script n'applique ni ne détruit sans confirmation ; rien ne touche un groupe de ressources qui ne commence pas par `rg-<préfixe>`.
- PowerShell 7, mode strict, messages en français, commentaires en anglais. README et SECURITY.md en anglais.
- Faits vérifiés à la source : `plan3-facts.md`, fourni avec chaque tâche. Un fait marqué « non vérifié » y reste une hypothèse : le signaler dans le rapport si la tâche en dépend.
- Code correct seulement sous simulation = défaut. Ce qui n'a pas été vérifié sur un vrai cluster est listé dans le README.

## Ordre des releases

`base` (plan 2) → namespaces → `kagent-crds`, `substrate-crds` → `kagent-bootstrap` → `substrate-podcert` → `substrate-atelet` → `substrate` → `gateway` → `models` → `kagent` → `agents` → `librechat` ; `portal` puis `oauth2-proxy-kagent` après `kagent` et `gateway`.

La release `gateway` passe après `substrate` parce que sa politique JWT lit les clés de `idp.ate-system.svc`. Avec `kagent_enabled = false`, les releases de ce plan ont `count = 0` et l'ordre du plan 2 est inchangé.

## Points de vigilance

1. **Route `/mcp` sans politique.** Les politiques du plan 2 ne ciblent que la route `models`. Attendu : dès que la route `kagent-mcp` existe, une politique JWT la cible, et un appel sans jeton reçoit 401. Tests : tâche 4 (rendu), tâche 8 (appel réel).
2. **Jetons Substrate qui ne sont pas des agents.** Les jetons `worker-for-actor/…` sont signés par les mêmes clés. Attendu : la passerelle refuse tout jeton de cet émetteur dont le `sub` ne commence pas par `actor/`. Test : tâche 4.
3. **Relance du Job des autorités.** Remplacer un pool invalide tous les certificats émis. Attendu : chaque objet est créé seulement s'il est absent ; une seconde exécution ne crée ni ne modifie rien. Exception : la copie de l'autorité DNS de service dans `agentgateway-system` est une donnée dérivée, remplacée quand elle diffère de son pool. Test : tâche 2, avec un faux `kubectl`.
4. **Mot de passe vide.** Le script SQL amont supprime le mot de passe d'un utilisateur si la variable est vide. Attendu : le Job s'arrête avant `psql` si l'un des quatre mots de passe est vide. Test : tâche 2, avec un faux `psql`.
5. **`kagent_enabled = false`.** Attendu : aucune release de ce plan, valeurs du chart `gateway` identiques à celles du plan 2, `librechat.yaml` sans `mcpServers`. Tests : tâches 1, 4 et 6.

## Non vérifié à la source, à constater au premier déploiement

Dans l'ordre du risque :

1. `setup.sql` sous l'administrateur Azure, qui n'est pas super-utilisateur : PostgreSQL 17 peut refuser `CREATE SCHEMA … AUTHORIZATION`. Parade prévue : `createrole_self_grant = 'set, inherit'` dans la session (tâche 2).
2. `kubectl-ate` exécuté dans un pod, avec le compte de service du pod.
3. `actorJwt` accepté par agentgateway 1.8.1, et effet sur les utilisateurs Entra si les clés de Substrate sont injoignables.
4. `/mcp` avec le jeton de l'utilisateur en mode `trusted-proxy`, retransmission du jeton par la passerelle, routage `Stateless`.
5. NetworkPolicies du contrôleur : la liste des flux est déduite du code.
6. Un seul ServiceAccount `portal/oauth2-proxy` servant à la fois External Secrets (identité managée) et oauth2-proxy (application Entra).
7. Une vraie réponse de modèle à travers kagent : l'essai n'en a jamais obtenu, sa clé de modèle était factice.
8. Hôte de téléchargement de gVisor (`storage.googleapis.com`, déduit).

---

### Task 1: namespaces, CRD et interrupteur

**Fichiers :**
- Créer : `terraform/platform/kagent.tf`, `charts/.schemas/fetch-kagent.sh`
- Modifier : `terraform/platform/variables.tf`, `terraform/platform/locals.tf`, `terraform/platform/outputs.tf`, `terraform/platform/tests/platform.tftest.hcl`, `.github/workflows/ci.yml`, `.gitignore`, `charts/.schemas/README.md`

**Interfaces :**
- Produit, variables : `kagent_enabled` (bool, `true`) ; `agents` (map d'objets `{ description = string, system_prompt = string, model_alias = optional(string, "gpt-medium"), tools = optional(list(string), []) }`, clés validées comme étiquettes DNS d'au plus 40 caractères, 1 à 16 agents ; valeur par défaut : tâche 5) ; `agent_token_limit_per_hour` (nombre, `200000`) ; `mcp_request_limit_per_user_per_minute` (nombre, `30`). Les deux limites sont bornées de 1 à 2147483647.
- Produit, locals : `kagent_namespace = "kagent"`, `substrate_namespace = "ate-system"`, `podcert_namespace = "podcertificate-controller-system"`, `portal_namespace = "portal"`, `substrate_issuer = "https://idp.ate-system.svc"`, `agent_audiences` (map nom d'agent → `"agent-<nom>"`, vide si `kagent_enabled` est faux), `kagent_host` (`try(local.public_hosts.kagent, null)`).
- Produit, ressources : `kubernetes_namespace_v1.kagent` (labels `pod-security.kubernetes.io/enforce = "privileged"`, `ate.dev/api-access = "true"`), `.substrate` (`enforce = "privileged"`), `.podcert` (sans label de sécurité), `helm_release.kagent_crds`, `helm_release.substrate_crds`. Toutes en `count = var.kagent_enabled ? 1 : 0`.
- Produit, sortie : `agents` (liste des noms, vide si désactivé).

- [ ] **Étape 1 : tests en échec** dans `platform.tftest.hcl` : `kagent_namespaces_carry_the_expected_labels` ; `kagent_crds_are_pinned` (versions `1.1.1` et `1.1.0`, dépôts exacts, `atomic`) ; `nothing_from_kagent_when_disabled` (`kagent_enabled = false` : longueur 0 pour chaque ressource de `kagent.tf`, `agent_audiences` vide) ; `agent_names_are_validated` (`expect_failures` pour `Mon_Agent` et pour 17 agents) ; `limits_are_bounded` (0 et 2147483648 refusés).
- [ ] **Étape 2 :** `terraform -chdir=terraform/platform test` échoue sur ces cinq tests.
- [ ] **Étape 3 : implémenter.** Les namespaces précèdent les CRD ; les CRD dépendent de `helm_release.agentgateway`.
- [ ] **Étape 4 : schémas.** Les CRD de kagent contiennent un nom de fournisseur que le contrôle du dépôt refuse : comme pour agentgateway, `fetch-kagent.sh` télécharge les CRD des étiquettes `v1.1.1` (kagent) et `v1.1.0` (Substrate), vérifie leurs empreintes épinglées dans le script, et génère les schémas dans `charts/.schemas/`, ignorés par git. La CI l'appelle avant `kubeconform`.
- [ ] **Étape 5 :** tests, `fmt`, `validate`, `tflint` verts ; contrôle `git grep` vide.
- [ ] **Étape 6 : commit** « Prépare les namespaces et les CRD de kagent ».

### Task 2: chart `kagent-bootstrap`

**Fichiers :**
- Créer : `charts/kagent-bootstrap/` (`Chart.yaml` 0.1.0, `values.yaml`, `values.schema.json`, `templates/`, `files/pki.sh`, `files/db-prep.sh`, `files/token.sh`, `files/kagent-setup.sql`, `files/substrate-setup.sql`, `ci/values.yaml`, `tests/*_test.yaml`, `tests/scripts_test.sh`)
- Modifier : `terraform/platform/kagent.tf`, `terraform/platform/tests/platform.tftest.hcl`, `.github/workflows/ci.yml` (exécuter `charts/*/tests/*_test.sh`), `charts/README.md`

**Interfaces :**
- Consomme : sorties de phase 1 `workload_identities` (`kagent`, `substrate`, `db-prep` : `client_id`, `name`), `key_vault_uri`, `tenant_id`, `postgres_fqdn` ; `data.azurerm_kubernetes_cluster.this.oidc_issuer_url`.
- Produit, objets Kubernetes : les neuf objets du tableau « Prerequisite objects » de `plan3-facts.md` (A.1), sauf `kagent-rustfs-credentials` et `ate-api-authentication` qui sont des gabarits ordinaires ; ConfigMap `substrate-service-dns-ca` (clé `ca.crt`) dans `agentgateway-system` ; les quatre Secrets de connexion PostgreSQL et `kagent-rustfs-credentials`, par ExternalSecret.
- Produit : `helm_release.kagent_bootstrap` (namespace `kagent`, `wait_for_jobs = true`, délai 600 s).

Contenu du chart :

| Objet | Namespace | Rôle |
|---|---|---|
| ServiceAccount `keyvault-reader`, SecretStore `keyvault` | `kagent`, `ate-system` | lecture Key Vault par Workload Identity, comme `charts/librechat-support` |
| ServiceAccount `db-prep`, SecretStore `keyvault-db-prep` | `kagent` | identité administratrice de PostgreSQL |
| ExternalSecret → `kagent-postgres-owner`, `kagent-postgres-readwrite` | `kagent` | chaînes `postgres://kagent_owner_user:<mdp>@<fqdn>:5432/kagent?sslmode=require` (et `kagent_readwrite_user`) |
| ExternalSecret → `substrate-postgres-owner`, `substrate-postgres-readwrite` | `ate-system` | mêmes chaînes, utilisateurs `substrate_owner_user`, `substrate_readwrite_user`, même base `kagent` |
| ExternalSecret → `kagent-rustfs-credentials` | `ate-system` | `rustfs-access-key`, `rustfs-secret-key` |
| ExternalSecret → `db-prep-passwords` | `kagent` | les quatre mots de passe, pour le Job SQL |
| ConfigMap `ate-api-authentication` | `ate-system` | `authentication.yaml` : fournisseur `kubernetes`, émetteur = OIDC du cluster, audience `api.ate-system.svc` |
| ServiceAccount `substrate-pki` + Roles | `ate-system` ; Roles dans `podcertificate-controller-system` et `agentgateway-system` | créer et lire les Secrets et la ConfigMap listés, rien d'autre |
| Job `substrate-pki-<version du chart>` | `ate-system` | exécute `pki.sh` |
| Job `db-prep-<version du chart>` | `kagent` | conteneur d'init `token.sh`, puis `db-prep.sh` |

- `pki.sh` : télécharge `kubectl-ate-linux-amd64` de `https://github.com/kagent-dev/substrate/releases/download/v1.1.0/`, compare son SHA-256 à la valeur épinglée dans `values.yaml`, puis pour chaque pool absent appelle `kubectl ate admin make-ca-pool --name <nom> --secret-namespace <ns> --ca-id 1 --key-type ECDSAP384` (cinq pools) et `make-jwt-pool --name actor-id-jwt-pool --secret-namespace ate-system` ; crée ensuite, s'ils sont absents, `actor-id-ca-certs` (clé `ca.crt` = `tls.crt` de `actor-id-ca-pool`) et `substrate-service-dns-ca` (clé `ca.crt` = `tls.crt` de `service-dns-ca-pool`). Vérifier dans les sources de Substrate si un consommateur lit la clé `jwks` du pool JWT et si `make-jwt-pool` l'écrit ; si elle est lue et non écrite, s'arrêter et le signaler.
- `token.sh` : échange le jeton fédéré du pod (`AZURE_FEDERATED_TOKEN_FILE`, `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`) contre un jeton d'accès de portée `https://ossrdbms-aad.database.windows.net/.default`, par `client_assertion`, et l'écrit dans un volume `emptyDir` en mémoire. Vérifier la portée dans Microsoft Learn.
- `db-prep.sh` : refuse tout mot de passe vide ; exécute les deux commandes `psql` de `plan3-facts.md` (A.3), utilisateur = nom de l'identité `db-prep`, base `kagent`, `sslmode=require`, `PGOPTIONS="-c createrole_self_grant=set,inherit"`.
- Les deux fichiers `.sql` sont des copies sans modification de `go/core/pkg/postgressetup/setup.sql` (kagent `v1.1.1`) et `pkg/postgressetup/setup.sql` (Substrate `v1.1.0`) ; `charts/README.md` note leur origine et leur SHA-256.
- Images : une image avec `kubectl`, `curl` et `sha256sum` pour `pki.sh` et `token.sh` ; l'image officielle `postgres` 17 pour `psql`. Étiquette et empreinte relevées sur `registry-1.docker.io`, écrites dans `values.yaml`.
- Les Jobs n'ont pas de jeton monté sauf `substrate-pki` ; `runAsNonRoot`, système de fichiers racine en lecture seule, aucune capacité.

- [ ] **Étape 1 : tests de scripts en échec** (`tests/scripts_test.sh`, bash, faux `kubectl`, `curl` et `psql` placés en tête du `PATH`, qui journalisent leurs appels) : `pki_creates_every_object_on_an_empty_cluster` (six pools, deux copies) ; `pki_second_run_changes_nothing` (aucun appel de création quand `kubectl get` réussit) ; `pki_stops_on_a_wrong_checksum` (code non nul, aucun appel `kubectl`) ; `db_prep_refuses_an_empty_password` (code non nul, `psql` jamais appelé) ; `db_prep_runs_both_scripts_in_a_single_transaction_each`.
- [ ] **Étape 2 : tests de rendu en échec** (helm-unittest) : identifiants clients sur les trois ServiceAccounts ; `tenantId` sur les SecretStores ; chaînes de connexion sans rôle ; nom des Jobs suffixé par la version du chart ; Roles limités aux noms d'objets listés (`resourceNames` pour `get`) ; schéma des valeurs refusant un FQDN ou une empreinte vides.
- [ ] **Étape 3 :** les deux suites échouent.
- [ ] **Étape 4 : implémenter** le chart puis `helm_release.kagent_bootstrap`, dépendante des namespaces, des CRD et de `helm_release.external_secrets`.
- [ ] **Étape 5 :** `helm lint`, helm-unittest, `scripts_test.sh`, `kubeconform` sur `ci/values.yaml`, `terraform test` verts.
- [ ] **Étape 6 : commit** « Ajoute la préparation de kagent : autorités et rôles PostgreSQL ».

### Task 3: Substrate

**Fichiers :**
- Modifier : `terraform/platform/kagent.tf`, `terraform/platform/versions.tf` (si une version minimale change), `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Consomme : `helm_release.kagent_bootstrap` ; secrets Key Vault `rustfs-access-key`, `rustfs-secret-key`.
- Produit : `helm_release.substrate_podcert` (namespace `podcertificate-controller-system`), `helm_release.substrate_atelet`, `helm_release.substrate` (namespace `ate-system`), dans cet ordre, chacune `atomic`, délai 600 s.

Valeurs : exactement le bloc « Values only the CLI sets » de `plan3-facts.md` (A.1) pour `substrate` et `substrate-atelet`, `preview` compris sur les deux. `postgres.clientCertificates.enabled` reste `false`. RustFS : `rustfs.enabled = true`, `rustfs.storageSize = "5Gi"`.

Clés RustFS : `ephemeral "azurerm_key_vault_secret"` pour les deux secrets, passées par `set_wo` avec `set_wo_revision = 1`. Vérifier d'abord que `terraform test` sait simuler une ressource éphémère avec `mock_provider`. **Repli décidé d'avance** si ce n'est pas le cas : deux `random_password` dans l'état de la plateforme, `set_sensitive`, et un `kubernetes_secret_v1` `kagent-rustfs-credentials` à la place de l'ExternalSecret de la tâche 2 (à retirer du chart, version 0.1.1) ; l'écart est écrit dans SECURITY.md.

- [ ] **Étape 1 : tests en échec** : `substrate_releases_are_pinned_and_ordered` (versions, dépôts, `depends_on` lu dans le plan) ; `substrate_values_match_the_installer` (les six blocs de valeurs, propriétaires d'amorçage et liste SPIFFE compris) ; `rustfs_keys_are_not_in_the_plan` (aucune valeur `rustfs.accessKey` ni `rustfs.secretKey` dans `values` ni `set`) ; `atelet_reads_the_credentials_secret` (`kagent-rustfs-credentials`).
- [ ] **Étape 2 :** ils échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 :** tests, `fmt`, `validate`, `tflint` verts.
- [ ] **Étape 5 : commit** « Installe Agent Substrate ».

### Task 4: chart `gateway` 0.3.0

**Fichiers :**
- Modifier : `charts/gateway/Chart.yaml`, `values.yaml`, `values.schema.json`, `templates/policy-jwt.yaml`, `templates/policy-ratelimit.yaml`, `templates/policy-metrics.yaml`, `templates/gateway-public.yaml`, `ci/public-values.yaml`, `tests/`
- Créer : `charts/gateway/templates/backend-substrate-idp.yaml`, `templates/kagent-mcp.yaml`, `templates/policy-kagent-mcp.yaml`, `ci/agents-values.yaml`
- Modifier : `terraform/platform/gateway.tf`, `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Consomme : `local.agent_audiences`, `local.substrate_issuer`, `local.kagent_host`, `var.agent_token_limit_per_hour`, `var.mcp_request_limit_per_user_per_minute`, `helm_release.substrate`.
- Produit, valeurs nouvelles du chart : `agents.enabled`, `agents.issuer`, `agents.audiences` (liste), `agents.tokenLimitPerHour` ; `kagentMcp.enabled`, `kagentMcp.host` (`kagent-controller.kagent.svc.cluster.local`), `kagentMcp.port` (`8083`), `kagentMcp.allowedTools` (`[list_agents, invoke_agent]`), `kagentMcp.requestsPerUserPerMinute` ; `public.kagentHost`.
- Produit, objets : AgentgatewayBackend `substrate-idp`, AgentgatewayBackend `kagent-mcp`, HTTPRoute `kagent-mcp`, AgentgatewayPolicy `kagent-mcp`, listener `https-kagent` (Secret `public-kagent-tls`).

Avec toutes les valeurs nouvelles à leur défaut (désactivé, hôte nul), le rendu est identique octet pour octet à celui de la version 0.2.0.

Quand `agents.enabled` :
- `policy-jwt.yaml` reçoit un second fournisseur : émetteur `agents.issuer`, audiences `agents.audiences`, clés par `jwks.remote` avec `backendRef` vers `substrate-idp` et `jwksPath: openid/v1/jwks`. Le backend `substrate-idp` est statique (`idp.ate-system.svc:443`), TLS avec `caCertificateRefs` vers la ConfigMap `substrate-service-dns-ca` et `sni: idp.ate-system.svc`.
- Une autorisation `Require` : `jwt.iss != "<issuer>" || jwt.sub.startsWith("actor/")`.
- `policy-ratelimit.yaml` passe en `conditional` : première entrée, condition `jwt.iss == "<issuer>"`, limite de jetons par heure indexée sur `jwt.aud[0]` ; entrée sans condition : les limites actuelles par `jwt.oid`, inchangées.
- `policy-metrics.yaml` : l'étiquette d'utilisateur devient `jwt.aud[0]` pour cet émetteur, jamais `jwt.sub`.

Quand `kagentMcp.enabled` : backend et route de `plan3-facts.md` (C.2), `sessionRouting: Stateless`, `auth.passthrough`, `timeouts.request: 300s`, autorisation MCP `Allow` sur `mcp.tool.name in [...]`. La politique `kagent-mcp` cible la route `kagent-mcp` : fournisseur Entra seul (mêmes émetteur, audience et clés que la route `models`), limite de requêtes par minute indexée sur `jwt.oid`.

- [ ] **Étape 1 : tests de rendu en échec** : `default_render_is_unchanged` (comparaison à un instantané de la 0.2.0) ; `agents_provider_is_added` ; `substrate_tokens_must_be_actor_tokens` ; `agent_limit_is_keyed_on_the_audience` et `user_limits_are_unchanged` ; `mcp_route_has_its_own_jwt_policy` (cible, fournisseur unique, pas d'émetteur Substrate) ; `mcp_route_is_absent_by_default` ; `only_allowed_tools_pass` ; `token_is_passed_through_to_kagent` ; `kagent_listener_needs_a_host` (listener `https-kagent` seulement si `public.kagentHost`) ; schéma : `agents.enabled` sans audience refusé.
- [ ] **Étape 2 :** ils échouent.
- [ ] **Étape 3 : implémenter le chart**, version 0.3.0.
- [ ] **Étape 4 : tests Terraform en échec puis verts** : `gateway_values_carry_the_agents` (audiences = `agent-<nom>` pour chaque agent) ; `gateway_values_are_those_of_plan_2_when_disabled` ; `gateway_waits_for_substrate` ; `kagent_host_reaches_the_gateway_only_when_public`.
- [ ] **Étape 5 :** `helm lint`, helm-unittest, `kubeconform` sur les trois fichiers `ci/`, `terraform test` verts.
- [ ] **Étape 6 : commit** « Ouvre la passerelle aux agents et à leur point MCP ».

### Task 5: kagent et chart `agents`

**Fichiers :**
- Créer : `charts/agents/` (`Chart.yaml` 0.1.0, `values.yaml`, `values.schema.json`, `templates/harness.yaml`, `templates/modelconfig.yaml`, `templates/agent.yaml`, `templates/networkpolicy.yaml`, `ci/values.yaml`, `tests/`)
- Modifier : `terraform/platform/kagent.tf`, `terraform/platform/variables.tf` (défaut de `agents`), `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Consomme : `var.agents`, `local.agent_audiences`, `local.gateway_base_url`, le nom publié de chaque alias (le local de `models.tf` qui alimente la sortie `published_models`), `helm_release.substrate`, `helm_release.gateway`, `helm_release.models`.
- Produit : `helm_release.kagent` (namespace `kagent`, délai 600 s), `helm_release.agents` (namespace `kagent`).

Valeurs de `kagent` :
- Bloc `# kagent` de `plan3-facts.md` (A.1), sauf `harnesses.enabled`, qui reste `false` : le chart rendrait deux harnais tiers dont le nom est refusé par le contrôle du dépôt. Le harnais `kagent-default` vient du chart `agents`.
- `config.server.auth.mode = "trusted-proxy"`, `config.server.auth.userIdClaim = "oid"`, `ui.auth.ssoRedirectPath = "/oauth2/start"`, `ui.externalUrl = "https://<kagent_host>"` si l'hôte existe.
- `kagent-tools.rbac.readOnly = true`, `examples.enabled = false`, `oauth2-proxy.enabled = false`.
- `substrateWorkerPool.template.resources` : demandes `250m` / `512Mi`, limites `2` / `2Gi`.
- ModelConfig par défaut du chart : ne pas le rendre (`providers = null`). Vérifier par un rendu du chart depuis les sources épinglées ; s'il est rendu malgré tout, le laisser et le signaler dans le rapport (il reste non prêt, faute de Secret).

Chart `agents` :
- Harness `kagent-default` : `spec.kagent: {}`, `spec.substrate.workerPoolRef.name: kagent-default`, `snapshotPolicy.location: s3://ate-snapshots/kagent/`.
- Par agent : ModelConfig `<nom>` (`provider: OpenAI`, `model` = nom publié, `openAI.baseUrl` = URL de la passerelle, `apiFormat: chatCompletions`, `actorJwt.audiences: [agent-<nom>]`, `expirationSeconds: 900`) et Agent `<nom>` (`harnessRef.name: kagent-default`, `template.inline` avec description, invite système, `modelConfig.name`, et un outil MCP vers `RemoteMCPServer kagent-tool-server` limité à la liste `tools`, sans bloc `tools` si la liste est vide).
- NetworkPolicies, étiquettes de `plan3-facts.md` (D.1) : `kagent-ui` n'accepte sur 8080 que les pods du namespace `portal` ; `kagent-controller` n'accepte sur 8083 que les pods `component=ui`, les pods du proxy `ai-gateway` (`gateway.networking.k8s.io/gateway-name=ai-gateway`, namespace `agentgateway-system`) et les pods `app: atenet-egress` de `ate-system`. Aucune politique sur les pods workers.

Agents par défaut :

| Nom | Outils | Rôle |
|---|---|---|
| `platform-guide` | aucun | explique l'architecture de la plateforme (passerelle, modèles, souveraineté) à partir de son invite système, en français |
| `cluster-observer` | outils de lecture de kagent-tools | décrit l'état du cluster de démonstration ; ne lit aucun Secret, ne modifie rien |

Choisir les outils de `cluster-observer` dans les sources de kagent-tools `v0.3.2` : lecture seule, six au plus, sans journaux de pods. Les invites ne citent aucune entreprise ni aucune personne.

- [ ] **Étape 1 : tests de rendu en échec** : `one_modelconfig_and_one_agent_per_entry` ; `each_agent_has_its_own_audience` ; `agent_without_tools_has_no_tools_block` ; `harness_points_at_the_default_worker_pool` ; `controller_accepts_only_ui_gateway_and_egress` ; `ui_accepts_only_the_portal` ; schéma : nom d'outil vide refusé.
- [ ] **Étape 2 : tests Terraform en échec** : `kagent_is_pinned_and_in_trusted_proxy_mode` ; `kagent_tools_are_read_only` ; `third_party_harnesses_are_not_rendered` (`harnesses.enabled` faux) ; `agents_use_the_published_medium_model` (`gpt-medium-foundry` avec les défauts) ; `agents_follow_kagent_gateway_and_models` ; `default_agents_are_two`.
- [ ] **Étape 3 :** ils échouent.
- [ ] **Étape 4 : implémenter.**
- [ ] **Étape 5 :** `helm lint`, helm-unittest, `kubeconform`, `terraform test`, contrôle `git grep` verts.
- [ ] **Étape 6 : commit** « Installe kagent et deux agents d'exemple ».

### Task 6: agents dans LibreChat

**Fichiers :**
- Modifier : `terraform/platform/files/librechat.yaml.tftpl`, `terraform/platform/librechat.tf`, `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Consomme : `var.kagent_enabled`, `local.gateway_name`, `local.gateway_namespace`, `helm_release.agents`.

Quand `kagent_enabled`, `librechat.yaml` reçoit le bloc de `plan3-facts.md` (C.4) : `mcpSettings.allowedAddresses` avec `ai-gateway.agentgateway-system.svc.cluster.local:80`, et `mcpServers.kagent` (`type: streamable-http`, URL `http://…/mcp`, en-tête `Authorization: "Bearer {{LIBRECHAT_OPENID_ACCESS_TOKEN}}"`, `timeout: 300000`, `serverInstructions` d'une phrase en français). La release `librechat` dépend de `helm_release.agents`.

- [ ] **Étape 1 : tests en échec** : `librechat_reaches_the_agents_through_the_gateway` (URL, en-tête, délai, adresse autorisée) ; `librechat_has_no_mcp_server_when_kagent_is_disabled` ; `the_mcp_url_is_never_the_kagent_service` (la chaîne `kagent-controller` est absente du fichier rendu).
- [ ] **Étape 2 :** ils échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 :** `terraform test` vert.
- [ ] **Étape 5 : commit** « Donne les agents à LibreChat comme outils ».

### Task 7: interface kagent derrière Entra ID

**Fichiers :**
- Créer : `charts/portal/` (`Chart.yaml` 0.1.0, `values.yaml`, `values.schema.json`, `templates/serviceaccount.yaml`, `templates/secretstore.yaml`, `templates/externalsecret.yaml`, `templates/httproute.yaml`, `ci/values.yaml`, `tests/`), `terraform/platform/portal.tf`
- Modifier : `terraform/platform/gateway.tf` (`public.kagentHost`), `terraform/platform/tests/platform.tftest.hcl`

**Interfaces :**
- Consomme : `local.kagent_host`, sorties de phase 1 `portal_client_id`, `tenant_id`, `workload_identities.portal.client_id`, `key_vault_uri` ; listener `https-kagent`.
- Produit : `kubernetes_namespace_v1.portal` (label `agentic.io/public = "true"`), `helm_release.portal`, `helm_release.oauth2_proxy_kagent`, toutes en `count` = 1 seulement si `kagent_enabled` et `kagent_host != null`.
- Produit, valeur du chart `portal` : `uis`, map nom → `{ host, cookieSecretName, listener, service }` ; le plan 4 y ajoutera Grafana et le registre.

Chart `portal` : ServiceAccount `oauth2-proxy` annoté avec l'identifiant client de l'**identité managée** `portal` ; SecretStore ; par interface, un ExternalSecret → Secret `oauth2-proxy-<nom>` (clés `cookie-secret`, lue dans Key Vault, et `client-id`, valeur littérale = identifiant de l'application « portail ») et une HTTPRoute `<nom>` vers le Service `oauth2-proxy-<nom>:80`, `sectionName` du listener, en-tête `X-Forwarded-Proto: https`.

Release `oauth2-proxy-kagent` : valeurs de `plan3-facts.md` (D.2), avec `serviceAccount.enabled = false`, `serviceAccount.name = "oauth2-proxy"`, `config.existingSecret = "oauth2-proxy-kagent"`, `config.requiredSecretKeys = [client-id, cookie-secret]`, `cookie-expire = "55m"`, `pass-authorization-header`, `api-route = "^/(api|a2a|mcp)"`, amont `http://kagent-ui.kagent.svc.cluster.local:8080`. Vérifier dans le chart 10.7.4 lequel de l'argument `upstream` ou de `config.upstreams` l'emporte, et n'en garder qu'un. Fixer `trusted-proxy-ip` au CIDR des pods lu dans la source de données du cluster. Demandes `10m` / `64Mi`.

- [ ] **Étape 1 : tests de rendu en échec** : `service_account_carries_the_managed_identity` ; `secret_has_cookie_and_client_id_only` (aucune clé `client-secret`) ; `route_targets_the_listener_of_its_ui` ; `route_forces_https_forwarding`.
- [ ] **Étape 2 : tests Terraform en échec** : `no_portal_without_a_public_host` ; `no_portal_when_kagent_is_disabled` ; `oauth2_proxy_is_pinned` (`10.7.4`) ; `oauth2_proxy_uses_federated_auth_and_no_secret` ; `oauth2_proxy_passes_the_id_token` ; `cookie_lives_55_minutes` ; `redirect_url_is_the_kagent_host`.
- [ ] **Étape 3 :** ils échouent.
- [ ] **Étape 4 : implémenter.**
- [ ] **Étape 5 :** `helm lint`, helm-unittest, `kubeconform`, `terraform test` verts.
- [ ] **Étape 6 : commit** « Publie l'interface kagent derrière Entra ID ».

### Task 8: scripts

**Fichiers :**
- Modifier : `scripts/Test-Platform.ps1`, `scripts/preflight.ps1`, `scripts/destroy-platform.ps1`, `scripts/tests/Scripts.Tests.ps1`

**Interfaces :**
- Consomme : sorties `agents`, `published_models`, `gateway_base_url` de `terraform/platform`.

`Test-Platform.ps1`, trois contrôles de plus quand la sortie `agents` n'est pas vide, par le même transfert de port vers la Gateway interne :
1. `/mcp` sans jeton répond 401.
2. Avec le jeton de l'utilisateur, `tools/list` renvoie exactement `list_agents` et `invoke_agent`.
3. `invoke_agent` sur `platform-guide` avec la question « Réponds par le mot OUI. » renvoie un texte non vide (délai 120 s). Le contrôle ne cherche aucun texte d'erreur de modèle : seul le résultat de l'appel compte.

Quand la sortie est vide, les trois lignes n'apparaissent pas. `preflight.ps1` ajoute `github.com` à ses avertissements de joignabilité, avec le même message que les registres. `destroy-platform.ps1` rappelle, avant la confirmation, que le volume `rustfs-data` et les autorités de certification disparaissent avec la plateforme.

- [ ] **Étape 1 : tests Pester en échec** : un par contrôle (OUI et NON), `les contrôles d'agents sont absents sans agent`, `le jeton n'apparaît dans aucun message`, `preflight avertit pour github.com`, `destroy-platform annonce la perte des snapshots`.
- [ ] **Étape 2 :** ils échouent.
- [ ] **Étape 3 : implémenter.**
- [ ] **Étape 4 :** Pester et PSScriptAnalyzer verts.
- [ ] **Étape 5 : commit** « Contrôle les agents depuis Test-Platform ».

### Task 9: documentation et conception

**Fichiers :**
- Modifier : `README.md`, `SECURITY.md`, `charts/README.md`, `docs/superpowers/specs/2026-12-23-aks-agentic-platform-design.md`

README, en anglais : ce que le plan ajoute ; `kagent_enabled` et le déploiement en deux temps (plateforme seule, puis agents, puis exposition publique) ; la variable `agents` avec un exemple ; comment appeler un agent depuis LibreChat ; l'interface `kagent.<base>` et sa session de 55 minutes ; les contrôles après déploiement, avec les commandes exactes vérifiées dans les sources (Jobs terminés, `kubectl -n kagent get agents`, `externalsecrets`, état des politiques, veille et reprise dans les journaux d'atelet) ; la liste « non vérifié » de ce plan, dans l'ordre du risque, avec pour chaque point la commande qui le constate ; les autorités qui expirent après 365 jours et la procédure amont de rotation (`helm/README.md` de kagent).

SECURITY.md : mode `trusted-proxy` et ce qui le protège ; audience des agents comme étiquette de quota ; clés RustFS visibles dans `ate-system` ; pods workers privilégiés ; téléchargement d'un binaire épinglé par empreinte ; les deux outils MCP autorisés.

Conception : remplacer les lignes contredites (jeton de ServiceAccount, en-têtes d'oauth2-proxy, image de l'outil, estimation de 2 vCPU, emplacement du backend MCP) par les huit écarts de l'en-tête de ce plan.

- [ ] **Étape 1 :** rédiger, puis vérifier chaque commande, nom d'objet et valeur contre le code.
- [ ] **Étape 2 :** liens et blocs de code valides ; contrôle `git grep` vide.
- [ ] **Étape 3 : commit** « Documente kagent et les agents ».

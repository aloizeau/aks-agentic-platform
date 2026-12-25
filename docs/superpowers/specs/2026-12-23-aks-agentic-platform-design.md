# aks-agentic-platform — conception

Date : 23 décembre 2026. Statut : validé par Antoine le 23 décembre 2026.

## Intention

Dépôt compagnon du talk « Agents IA : du POC à la prod, sans perdre sa souveraineté » (Paris, 2 février 2027). Il illustre l'étape 3 (alternative sur AKS avec la stack Solo.io open source) et l'étape 5 (LLM local avec KAITO). Le deck ne prévoit pas de démo live : le dépôt doit avant tout être lisible, déployable et destructible par quelqu'un qui le découvre, et rester fidèle à la slide 12.

Il remplace le dépôt de Genève (`agentic-ai-azure-and-beyond-geneve-2026`) pour ce talk. Les parties Azure en sont reprises ; tout ce qui touche à Solo.io est réécrit à partir des versions actuelles.

## Objectifs

- Tout se déploie avec Terraform, en deux phases, depuis un poste Windows (PowerShell).
- Les utilisateurs entrent par LibreChat sur `events.shift-cloud.io`, avec connexion Entra ID.
- Tous les appels aux modèles et aux outils MCP passent par agentgateway : identité, limites, traces, coût.
- Deux familles de modèles derrière la gateway : Microsoft Foundry (sans clé) et un modèle local servi par KAITO.
- Le sélecteur LibreChat montre les deux familles côte à côte, avec un suffixe qui dit où tourne le modèle.
- Les agents kagent 1.x sont utilisables depuis LibreChat comme outils MCP.
- Changer de fournisseur de modèle revient à changer une route (exemple : Scaleway).
- Le GPU ne coûte que lorsqu'on l'allume.

## Hors périmètre

- Solo Enterprise, et toute licence.
- Hub réseau, private endpoints généralisés (le deck les montre, le dépôt non : un seul réseau, Foundry et Key Vault en accès public protégés par Entra ID et RBAC). Seul PostgreSQL est privé.
- Les démos A à E de Genève, l'onboarding d'équipes « Agent Ready », NeMo Guardrails, les slides.
- La découverte Foundry / Copilot Studio d'agentregistry (elle exige un secret client).
- Le pilotage de kagent par agentregistry (incompatible avec kagent 1.x, voir Contraintes).
- `terraform apply` en CI.

## Anti-objectifs

- Une bascule silencieuse du modèle local vers Foundry : l'utilisateur doit pouvoir se fier au suffixe.
- Un secret dans le dépôt, ou une interface exposée sans Entra ID devant.
- Le nom d'un client, ou des données de salarié, même fictives.
- Une ressource payante créée sans l'accord explicite d'Antoine.

## Contraintes vérifiées (lecture des dépôts aux tags, 23 décembre 2026)

| Brique | Version épinglée | Charts |
|---|---|---|
| AKS | Kubernetes 1.37, Azure Linux 3, Azure CNI overlay + Cilium | — |
| KAITO | module géré AKS (0.6.0 sur 1.37, avec gpu-provisioner 0.3.5) | — |
| Gateway API | 1.7.0 (CRD à installer à part) | — |
| agentgateway | 1.8.1 | `agentgateway-crds`, `agentgateway` (registre OCI à confirmer : `cr.agentgateway.dev/charts` ou `ghcr.io/agentgateway/charts`) |
| kagent | 1.1.1 | `oci://ghcr.io/kagent-dev/kagent/helm/{kagent-crds,kagent}` |
| Agent Substrate | 1.1.0 | `oci://ghcr.io/kagent-dev/substrate/helm/{substrate-crds,substrate-podcert,substrate-atelet,substrate}` |
| agentregistry | 0.5.0, image fixée aussi par empreinte | `oci://ghcr.io/agentregistry-dev/agentregistry/charts/agentregistry` |
| kube-prometheus-stack | 96.9.5 (Prometheus 3.17.0, Grafana 13.4.1, prometheus-operator 0.96.0) | `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack` |

- **kagent 1.x n'expose les agents qu'en A2A et par un point `/mcp`** (contrôleur, port 8083). Pas d'API compatible OpenAI.
- **Substrate** : les pods workers exigent le niveau Pod Security `privileged` dans le namespace `kagent` (capacités SYS_ADMIN, NET_ADMIN, seccomp non confiné, hostPath). Chaque nœud télécharge gVisor depuis Google Cloud Storage : il faut cette sortie réseau. Les snapshots mémoire dépendent du CPU : tous les nœuds qui portent des agents ont la même taille de VM. Essayé le 24 décembre 2026 avec Cilium et Azure Linux 3 : `atelet` démarre et Cilium ne refuse aucun paquet de Substrate (`spike/RESULTATS.md`).
- **Installation kagent hors Helm** : cinq pools d'autorités de certification et un pool JWT (Secrets Kubernetes), une copie du certificat d'une autorité (`actor-id-ca-certs`), une ConfigMap d'authentification de l'API Substrate (émetteur OIDC du cluster), et deux scripts SQL `psql` (rôles, utilisateurs, schémas). Les autorités expirent après 365 jours et rien ne les renouvelle. Aucune image publiée ne contient l'outil qui les crée (`kubectl-ate`), distribué seulement en binaire sur GitHub.
- **PostgreSQL** : une base, deux schémas (`kagent`, `substrate`), quatre utilisateurs à mot de passe. Pas d'authentification Entra côté kagent ni Substrate.
- **Snapshots** : stockage S3 uniquement, pas Azure Blob. RustFS embarqué sur disque Azure ; le chart `substrate` n'accepte ses deux clés qu'en valeurs claires.
- **Interface kagent** : mode `insecure` par défaut. Le mode `trusted-proxy` ne lit aucun en-tête `X-*` : il lit l'utilisateur dans `Authorization: Bearer <JWT>`, sans vérifier la signature. oauth2-proxy et la passerelle doivent donc lui transmettre le jeton, et des NetworkPolicies sont la seule protection du contrôleur. Aucun rôle : tout utilisateur connecté peut créer ou modifier un agent.
- **Agents** : des acteurs Substrate dans des pods partagés, sans jeton de ServiceAccount. Le `sub` de leur jeton Substrate change à chaque session.
- **agentregistry** : aucune authentification ni mode lecture seule, écriture anonyme possible. Catalogue seulement avec kagent 1.x. Un « Model » n'y est accepté qu'avec le fournisseur `bedrock`. Par défaut, le chart crée un ClusterRole qui peut écrire tous les Secrets. L'API, l'interface, `/metrics` et `/docs` partagent un port. Le serveur a besoin de 9 connexions PostgreSQL pour démarrer (mesuré en local).
- **KAITO** : il ne choisit pas l'OS du nœud, qui est donc Ubuntu ; le pilote de la carte A10 ne prend pas en charge Azure Linux. Le composant qui crée le pool n'indique pas de sous-réseau, alors que le cluster a le sien : issue inconnue. Le code amont supprime le pool, mais après la disparition du Workspace ; la documentation Microsoft du module géré demande de le faire à la main. Aucun nœud GPU n'a encore été créé : l'essai n'a validé le Workspace qu'à blanc.
- **agentgateway** : pas de connexion navigateur Entra en mode Kubernetes ; pas de budget en dollars dans les CRD, seulement des limites de jetons avec clé CEL ; `/v1/models` servi par la gateway ; un modèle concret n'a qu'un fournisseur, donc aucune bascule sans `virtualModel` ; un Service sans endpoint renvoie 503 ; référence vers un autre namespace = `ReferenceGrant`.
- **gpt-6.2-sol** : les appels d'outils ne sont disponibles que par l'API Responses. LibreChat et kagent utilisent Chat Completions.
- **Famille GPT-6** : certains niveaux de quota exigent une demande préalable.

## Approches

**Organisation Terraform**

1. *Une racine, deux phases (`deploy_platform`)* — écartée. Elle reprenait la mécanique de Genève et gardait tout dans un seul état.
2. *Deux racines et deux états (infra, plateforme), manifestes Solo.io dans des charts Helm locaux* — retenue, pour trois raisons. Le cluster est arrêté par défaut : avec un seul état, tout `plan`, même limité à Azure, interroge l'API Kubernetes et échoue. Avec un seul état, relancer la phase 1 sans `deploy_platform=true` détruit toute la plateforme. La documentation du provider Kubernetes déconseille de créer le cluster et ses ressources dans la même configuration. Coût : deux `apply` à enchaîner et un ordre de destruction à respecter, portés par les scripts. Les charts locaux évitent `kubectl apply` en `local-exec` et le problème des CRD absentes au `plan`.
3. *Terraform pour Azure, Flux pour le cluster* — écartée : sort du « tout en Terraform » demandé.

**Agents kagent depuis LibreChat**

1. *Outils MCP via la gateway* — retenue par Antoine. LibreChat → agentgateway (backend MCP, dans le chart `gateway`) → `kagent-controller:8083/mcp`. L'essai a prouvé la liste des outils à travers la passerelle, sans authentification ; l'appel avec le jeton de l'utilisateur reste à constater sur le cluster.
2. *Pas de lien, agents pilotés depuis l'interface kagent* — repli si l'essai échoue.
3. *Adaptateur A2A vers OpenAI* — écartée : code maison à maintenir.

**Étapes kagent hors Helm**

1. *Jobs Kubernetes dans le cluster* — retenue. Les clés privées ne quittent pas le cluster ni n'entrent dans l'état. Le Job des autorités télécharge `kubectl-ate` depuis GitHub et vérifie son empreinte épinglée ; le Job SQL se connecte avec l'identité managée qui administre PostgreSQL.
2. *Provider `tls` de Terraform* — écartée : clés dans l'état, JWKS malcommode à produire.
3. *CLI `kagent install` en `local-exec`* — écartée : aucune image ne fournit l'outil, mais le Job peut télécharger le binaire.

## Décisions d'Antoine

- Éditions open source uniquement.
- Zone `shift-cloud.io`, sous-domaine `events`, enregistrements A en « DNS only », certificats Let's Encrypt (HTTP-01).
- Agents kagent exposés à LibreChat comme outils MCP.
- Azure Database for PostgreSQL flexible server, accès privé, plus petite instance Burstable.
- Secrets dans Key Vault, lus par identité managée avec RBAC au plus juste.
- Nœuds Azure Linux, dernière version. Exception assumée : le nœud GPU, sous Ubuntu (voir Contraintes, KAITO).
- Nom du dépôt : `aks-agentic-platform`.
- Trois modèles GPT dans LibreChat sous les alias `gpt-high`, `gpt-medium`, `gpt-light`.
- Interfaces exposées derrière Entra ID : Grafana, kagent, agentregistry (en lecture seule). Pas d'API publique.
- Route Scaleway incluse, désactivée par défaut.
- Phi-4-mini pour le chat local ; les agents utilisent Foundry.
- GPU allumé à la demande.
- Scripts PowerShell.
- Pas de bascule silencieuse du modèle local.
- `gpt-high` pointe sur `gpt-6-sol` (outils disponibles en Chat Completions).
- Régions : France Central pour le cluster et le reste de la plateforme, Sweden Central pour Foundry seulement (variable `ai_location`). Choix initial « Sweden Central pour tout » abandonné après l'essai du 24 décembre 2026 : Azure refusait la création de clusters AKS en Sweden Central (`AKSCapacityHeavyUsage`). Les appels du cluster vers les modèles traversent donc deux régions de l'Union européenne.
- Utilisateurs : Antoine, Alexandre et quelques testeurs affectés à la main, dans le seul tenant d'Antoine. La plateforme n'a pas à tourner le jour du talk.
- Le cluster est arrêté par défaut entre deux séances : `stop.ps1` et `start.ps1` sont des chemins de premier rang, et Terraform doit tolérer un cluster et une base arrêtés (phase 2 non rafraîchie).
- Commits au nom d'Antoine LOIZEAU ; versions épinglées ; aucun `apply` sans accord.

## Architecture

### Azure (phase 1)

- **Réseau** : un VNet `10.40.0.0/16`, sous-réseau AKS `10.40.0.0/20`, sous-réseau délégué PostgreSQL `10.40.16.0/28`, zone DNS privée PostgreSQL.
- **AKS** : 1.37 épinglé (plus dans `ignore_changes`), Azure Linux 3, Cilium, OIDC et Workload Identity, module KAITO, tier Free si KAITO l'accepte (à vérifier, sinon Standard). Pool système : 3 × `Standard_D4as_v5`, variable. Substrate et kagent ajoutent environ 1 vCPU et 3 Gio de demandes (somme lue dans les charts, sans les pods workers : 250m et 512 Mio chacun) : ce pool suffit.
- **PostgreSQL flexible server** : `B_Standard_B1ms`, version 17, accès privé. Administrateur Entra uniquement (une identité managée dédiée au Job de préparation) ; l'authentification par mot de passe reste active pour les quatre utilisateurs kagent/Substrate et celui d'agentregistry. Bases : `kagent`, `agentregistry`. L'identité administratrice a deux identifiants fédérés, un par Job de préparation (`kagent/db-prep` et `agentregistry/db-prep`) : le second a demandé un nouveau passage de `deploy.ps1`. Le rôle d'agentregistry reçoit `CREATE` sur sa base, exigé par ses migrations, et une limite de 10 connexions : ce serveur n'en offre que 35, à partager avec kagent et Substrate. Conséquence : deux pods du registre ne tiennent pas côte à côte, il faut le mettre à zéro réplique avant une mise à jour.
- **Key Vault** : mode RBAC, accès public. Valeurs générées par des ressources `ephemeral` et écrites en attributs write-only, donc absentes de l'état (Terraform ≥ 1.11).
- **Foundry** : module `ai` de Genève, authentification locale désactivée.
- **ACR, IP publique statique, Log Analytics** : repris de Genève.
- **Entra ID** : application API de la gateway (scope `agents.invoke`), application LibreChat, application « portail » pour oauth2-proxy.
- **Cloudflare** : `events` et `*.events` en A, non proxifiés.
- **Budget** : `azurerm_consumption_budget_subscription`, filtré sur les deux groupes de ressources de la plateforme (`rg-<préfixe>` et `rg-<préfixe>-nodes`, où sont facturés les nœuds AKS, leurs disques et le load balancer), avec alerte par e-mail, montant en variable (80 € par mois par défaut, fixé par Antoine ; le montant s'exprime dans la devise de facturation de l'abonnement).

### Secrets

| Secret | Origine | Où il vit |
|---|---|---|
| 4 mots de passe PostgreSQL kagent/Substrate, 1 agentregistry | générés par Terraform (éphémères) | Key Vault |
| Secrets de cookie oauth2-proxy, clés LibreChat (CREDS, JWT, Meili) | générés par Terraform (éphémères) | Key Vault |
| Clés RustFS | générées par Terraform dans la racine plateforme | état Terraform de la plateforme ; en clair dans `ate-system` (specs de pods et de Job, Secrets) |
| Secret client Entra de LibreChat | `azuread_application_password` | Key Vault, et état Terraform (inévitable) |
| Clé d'API Scaleway | saisie par Antoine (`az keyvault secret set`) | Key Vault |
| Pools d'AC et JWT de Substrate | générés par un Job dans le cluster | Secrets Kubernetes seulement |

- oauth2-proxy s'authentifie auprès d'Entra par identité fédérée (Workload Identity), sans secret client : la version épinglée (7.15.6) le permet.
- Clés RustFS : une lecture éphémère de Key Vault ne peut pas être simulée par `terraform test`, d'où leur présence dans l'état. Les secrets `rustfs-access-key` et `rustfs-secret-key` créés en phase 1 ne servent plus.
- Synchronisation vers le cluster par External Secrets Operator (chart épinglé) : un `SecretStore` par namespace, une identité managée par namespace, rôle `Key Vault Secrets User` attribué secret par secret.
- L'état distant est dans un compte de stockage en authentification Entra (script `bootstrap-state` de Genève).

### Cluster (phase 2)

Ordre des releases Helm, chacune épinglée :

1. cert-manager, External Secrets Operator, chart local `monitoring-support` (NetworkPolicies de Grafana et de Prometheus), kube-prometheus-stack (release `kps`), chart local `dashboards`.
2. CRD Gateway API (chart local), `agentgateway-crds`, `agentgateway`.
3. Chart local `gateway` : Gateway interne (écouteur modèles + MCP), backend et route MCP vers kagent (`/mcp`), Gateway publique (80/443), `AgentgatewayParameters` (Workload Identity, catalogue de prix), policies, `ClusterIssuer`.
4. Chart local `models` : un `AgentgatewayModel` par modèle.
5. Namespaces (ressources Terraform), `kagent-crds`, `substrate-crds`, chart local `kagent-bootstrap` (Job AC/JWT, Job SQL, Secrets de connexion, NetworkPolicies de kagent), `substrate-podcert`, `substrate-atelet`, `substrate`, `kagent` (avec son serveur d'outils, en lecture seule sur trois namespaces).
6. Chart local `agents` : `Harness`, puis un `ModelConfig` et un `Agent` par agent ; deux agents d'exemple.
7. LibreChat, chart local `portal` et oauth2-proxy (un par interface), chart local `registry-support` (Job SQL, Secrets de connexion, NetworkPolicy), agentregistry sans droits sur le cluster (`rbac.enabled = false`), chart local `registry-catalog` (Job d'alimentation du catalogue).
8. Chart local `local-model` (Workspace KAITO, NetworkPolicy, PodMonitor), seulement si `gpu_enabled`. Son namespace est une ressource Terraform, présente dès que `kaito_model` est renseigné.

Les releases `gateway` et `models` passent en fait après `substrate`, qui publie les clés de signature des jetons des agents, et LibreChat après `agents`. agentgateway attend `kps`, dont il lui faut les CRD : un échec de la supervision bloque la suite. Le portail n'attend pas le registre.

Trois interrupteurs, vrais par défaut : `kagent_enabled` retire les étapes 5 et 6 et l'interface kagent ; `monitoring_enabled` retire Prometheus, Grafana et les tableaux de bord ; `registry_enabled` retire agentregistry et son catalogue, mais garde sa base. Le premier déploiement se fait sans, puis en les ajoutant un par un.

Le catalogue contient les agents de `var.agents` et le serveur MCP de kagent, pas les modèles. Il n'est jamais purgé : un agent retiré ou renommé y reste jusqu'à sa suppression par l'API.

### Modèles

| Nom vu dans LibreChat | Modèle | Déploiement |
|---|---|---|
| `gpt-high-foundry` | `gpt-6-sol` | GlobalStandard |
| `gpt-medium-foundry` | `gpt-6.1-terra` | DataZoneStandard si disponible |
| `gpt-light-foundry` | `gpt-6-luna` | DataZoneStandard si disponible |
| `Phi-4-mini-local-gpu` | `phi-4-mini-instruct` (vLLM, KAITO) | nœud `Standard_NV36ads_A10_v5` |
| `<modèle>-scaleway` | à choisir, désactivé par défaut | API Scaleway, Paris |

- Les alias découplent LibreChat de la version : changer de modèle, c'est changer une ligne de variable.
- Repli si le quota GPT-6 manque : `gpt-5.6-sol` / `-terra` / `-luna`, par la même variable.
- Choix du propriétaire : des identifiants simples, sans espace ni parenthèse.
- LibreChat : un seul endpoint personnalisé vers `/v1` de la gateway, liste des modèles lue sur `/v1/models`, jeton Entra de l'utilisateur transmis.
- `gpt-6-sol` est préféré à `gpt-6.2-sol`, plus récent, parce que ce dernier n'accepte les appels d'outils que par l'API Responses.
- Les agents kagent utilisent `gpt-medium`.
- Le modèle local (`kaito_model`) reste publié en permanence, et donc visible dans LibreChat même éteint. Nœud GPU arrêté : une `directResponse` conditionnelle de la gateway répond 503 avec le code `local_model_stopped` et un message. Essayée sur le programme agentgateway 1.8.1 seul, pas sur un cluster. Pendant le démarrage du GPU, la réponse est un 503 brut. `kaito_model = null` retire le modèle ; il le faut pour publier son propre serveur (`local_model`).
- Prix : le catalogue intégré de la gateway tarife déjà les trois modèles Foundry. `model_prices` le complète par une ConfigMap, par fournisseur (`azure`, ou `openai` pour Scaleway). Le modèle local n'a pas de prix au jeton : il apparaît « non tarifé », avec une note dans le tableau de bord.

### Identité et limites

- La gateway valide le jeton Entra (JWKS distant, audience de l'application API).
- Limite de jetons par utilisateur (`jwt.oid`) sur l'écouteur des modèles ; valeurs en variables.
- Les agents kagent appellent la gateway avec un jeton signé par Substrate (`ModelConfig.spec.actorJwt`, émetteur `https://idp.ate-system.svc`), sans secret. Une audience par agent (`agent-<nom>`) ; limite indexée sur cette audience. La gateway refuse un jeton qui n'est pas celui d'un acteur ou qui porte plusieurs audiences. L'audience est une étiquette de quota choisie par qui écrit le `ModelConfig`, pas une preuve d'identité.
- LibreChat appelle `/mcp` avec le jeton de l'utilisateur : même contrôle, limite de requêtes par utilisateur, puis transmission du jeton à kagent. La gateway ne laisse passer que `list_agents` et `invoke_agent`.
- Dans kagent, l'utilisateur est identifié par la revendication `oid`, identique depuis LibreChat et depuis l'interface.
- Métriques : attribut `user` ajouté : pour un utilisateur, la revendication `preferred_username` (à défaut `oid`) ; pour un agent, son audience ; option désactivable pour la cardinalité. Avec la supervision, deux attributs bornés de plus : `model` (nom publié, sinon `other`) et `family` (`foundry`, `local-gpu`, `scaleway`, sinon `other`). L'agent appelé par `invoke_agent` n'est pas une étiquette.

### Exposition

| Hôte | Cible | Protection |
|---|---|---|
| `events.shift-cloud.io` | LibreChat | connexion Entra native de LibreChat |
| `grafana.events.shift-cloud.io` | oauth2-proxy → Grafana | Entra, `auth.proxy`, tous les utilisateurs `Viewer` |
| `kagent.events.shift-cloud.io` | oauth2-proxy → interface kagent | Entra, mode `trusted-proxy`, jeton d'identité transmis, session de 55 minutes |
| `registry.events.shift-cloud.io` | oauth2-proxy → agentregistry | Entra, route limitée à `GET` et `HEAD` ; seul un Job du cluster écrit le catalogue |

NetworkPolicies : Grafana n'accepte que son oauth2-proxy et Prometheus ; agentregistry, que son oauth2-proxy et le Job du catalogue ; Prometheus, que Grafana ; le modèle local, que la gateway interne et Prometheus. L'interface kagent n'accepte que son oauth2-proxy, et non tout le namespace `portal` ; le contrôleur, que l'interface, la gateway interne et le proxy de sortie de Substrate ; le serveur d'outils, que le contrôleur et ce proxy. Les applications Entra exigent une affectation d'utilisateur.

### GPU à la demande et arrêt

- `gpu_enabled` et `gpu_instance_type` sont des variables de `terraform/platform/`, pas de la phase 1. Les scripts GPU écrivent `gpu_enabled` dans `terraform/platform/gpu.auto.tfvars`, ignoré par git, et lui rendent son contenu si rien n'a changé.
- `gpu-start.ps1` : contrôle l'offre et les quotas, passe `gpu_enabled` à `true`, demande confirmation en nommant la taille de VM, applique ; attend que le modèle soit prêt, 45 minutes au plus. C'est le seul script qui crée le nœud GPU : `deploy-platform.ps1` refuse de créer la release du modèle local, et de la modifier.
- `gpu-stop.ps1` : supprime le Workspace, attend que KAITO supprime le pool, le supprime lui-même après 15 minutes. Il ne réussit que s'il ne reste ni Workspace, ni NodeClaim, ni pool GPU ; sinon il prévient que le GPU est peut-être encore facturé. Il refuse un plan qui crée quoi que ce soit, ou qui détruit autre chose que le modèle local ; il applique les autres modifications en attente. Quand il ne peut pas conclure, il donne les commandes pour supprimer le nœud à la main, dans l'ordre.
- `stop.ps1` : arrêt du GPU, puis `az aks stop` et arrêt de PostgreSQL. `start.ps1` : l'inverse, sans jamais allumer le GPU ; il prévient si un nœud GPU redémarre avec le cluster.
- `deploy-platform.ps1` refuse un plan qui crée le nœud GPU. GPU allumé, il refuse aussi un plan qui modifie ou remplace la release du modèle local : un nouveau nom demanderait à KAITO un second nœud facturé, sans contrôle de quota, et les autres champs ne se changent pas. Il faut éteindre, déployer, rallumer. Un plan qui n'y touche pas passe, avec un rappel de la facturation. `destroy-platform.ps1` refuse tant que le GPU est allumé.
- Repli si le pool GPU ne se crée pas : un pool créé par Terraform, que KAITO adopte. Il n'est pas écrit.
- `preflight.ps1` : outils, quotas vCPU et GPU, offre de la taille GPU, quota et région des modèles GPT-6, disponibilité de 1.37, API `certificates.k8s.io/v1`.
- `deploy.ps1`, `destroy.ps1`, `bootstrap-state.ps1` : repris de Genève et simplifiés.

### Observabilité

- Scrape des proxies agentgateway (PodMonitor du chart) et de vLLM. Pas de scrape du registre (son port de métriques est aussi son API d'écriture), de LibreChat (secret supplémentaire) ni du contrôleur kagent (métriques internes seulement, TLS et droits supplémentaires ; reporté).
- Prometheus garde 15 jours sur un volume de 20 Gio, facturé même cluster arrêté : l'historique survit à `stop.ps1`. Il ne survit ni à `destroy-platform.ps1` ni à `monitoring_enabled = false` : le volume part avec son namespace, que Terraform gère. Le plan 4 annonçait le contraire pour la destruction.
- Prometheus n'a pas d'authentification et porte l'usage de chaque utilisateur : une NetworkPolicy n'admet que Grafana. Le plan 4 le laissait ouvert à tout le cluster.
- Alertmanager désactivé : aucun destinataire n'est défini. Les tableaux de bord ne changent que par git.
- Les tableaux de bord donnent des ordres de grandeur, pas une facture : Prometheus ne compte pas la première valeur d'une nouvelle série, et le délai du premier jeton n'est mesuré que sur les réponses en continu.
- Deux tableaux de bord Grafana refaits sur les métriques 1.8 : usage et coût par modèle, famille et utilisateur ; appels MCP et agents.
- Traces OTel de la gateway et de kagent vers un collecteur, si le temps le permet (laissé au constructeur) : non fait.

## Déroulé

0. **Essai jetable Substrate** dans l'abonnement MCT d'Antoine, lancé par lui avec un script fourni : AKS 1.37, Azure Linux 3, Cilium, un pool. Il doit répondre à : les API de certificats sont-elles servies ; atelet télécharge-t-il gVisor ; un agent démarre-t-il et reprend-il après mise en veille ; Cilium bloque-t-il le trafic Substrate ; kagent `/mcp` est-il appelable à travers agentgateway ; KAITO accepte-t-il le tier Free. Le résultat peut modifier cette conception. Si Substrate ne fonctionne pas sur Azure Linux 3 avec Cilium, l'ordre de repli proposé (à confirmer) est : d'abord un pool de nœuds Ubuntu 24.04 réservé aux agents, Cilium conservé ; si cela échoue encore, retour vers Antoine avant de toucher au réseau ou à la version de kagent.
1. Phase 1 Azure, validée par `terraform validate` et un `plan`.
2. Gateway, modèles, LibreChat.
3. kagent et agents.
4. agentregistry, tableaux de bord, scripts GPU.
5. README (anglais, comme à Genève — choix par défaut, à confirmer), schémas, `SECURITY.md`.

Chaque étape après la 0 se termine par un `plan` relu par Antoine avant tout `apply`.

## Vérification

- CI GitHub Actions, sans accès Azure : `terraform fmt -check`, `terraform validate`, `tflint`, `helm lint` et `helm template | kubeconform` sur les charts locaux avec les schémas des CRD épinglées.
- Fichier `.terraform.lock.hcl` versionné (il ne l'était pas à Genève).
- Liste de contrôle manuelle après déploiement dans le README.

## Portabilité (choix par défaut, à confirmer)

La zone DNS et le sous-domaine sont des variables, comme à Genève ; Cloudflare reste le seul fournisseur DNS pris en charge. Le jeton `CLOUDFLARE_API_TOKEN` (Zone:Read, DNS:Edit) n'existe que dans l'environnement du poste qui déploie : ni dans le dépôt, ni dans Key Vault, ni dans les fichiers de variables.

## Laissé au constructeur

- Découpage exact des fichiers Terraform et des charts locaux.
- Images des Jobs (choisies : `alpine/k8s` et `postgres`, épinglées par empreinte ; le Job du catalogue utilise la première).
- Version précise de chaque chart non Solo.io (dernière stable au moment d'écrire, épinglée).
- Contenu des agents d'exemple et du catalogue agentregistry (génériques, sans donnée personnelle).
- Mise en forme des tableaux de bord.

## Après le dépôt

Le deck renvoie encore à Genève (slide 13, QR code, sources). La slide 12 dit « LibreChat appelle les agents kagent » : à reformuler en « comme outils ». Les slides kagent décrivent la 0.10.

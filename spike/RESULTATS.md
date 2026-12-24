# Résultats de l'essai Substrate

Essai du 24 décembre 2026 : AKS 1.37, Azure Linux 3, Cilium, deux nœuds `Standard_D4as_v5`, tier Free, région France Central. kagent 1.1.1, Agent Substrate 1.1.0, agentgateway 1.8.1.

Premier lancement en Sweden Central refusé par Azure avant toute création de cluster : `AKSCapacityHeavyUsage` (création de clusters indisponible dans la région). Conséquence : la plateforme passe en France Central, Foundry reste en Sweden Central.

| Question | Résultat (oui/non/partiel) | Preuve (commande et sortie) | Conséquence |
| --- | --- | --- | --- |
| 1. `PodCertificateRequest` et `ClusterTrustBundle` sont-ils servis en `v1` ? | oui | `kubectl api-resources` liste `clustertrustbundles` et `podcertificaterequests` en `certificates.k8s.io/v1` | Substrate peut émettre ses certificats de pod sans réglage du plan de contrôle. |
| 2. `atelet` démarre-t-il sur Azure Linux, avec gVisor téléchargé ? | oui | `daemon set "atelet" successfully rolled out` ; nœuds `Microsoft Azure Linux 3.0` ; journal `gVisor release download complete`, `gs://gvisor/releases/release/20261207.3/x86_64/gvisor.tar.zstd`, 1,7 s | Azure Linux convient : pas de pool Ubuntu de repli. Le cluster doit pouvoir joindre le stockage Google où gVisor est publié. |
| 3. Un `Agent` minimal devient-il prêt et publie-t-il sa carte A2A ? | oui | `agent.api.kagent.dev/spike-agent condition met` ; carte A2A en version de protocole 1.0, interfaces JSONRPC et GRPC sur `kagent-controller.kagent.svc.cluster.local:8083` | Le chemin A2A de kagent 1.x fonctionne tel que lu dans le code. |
| 4. L'agent reprend-il après sa mise en veille ? | oui (le script a répondu NON à tort) | `atelet` : `Checkpoint timing breakdown` à 11:03:50 (0,14 s) puis `Restore timing breakdown` à 11:05:20 (0,21 s) pour le même acteur `03deef3a-…`, sans `error.type` ; même `contextId` aux deux appels ; les deux appels atteignent le modèle et reçoivent `OpenAI API error: 401 Unauthorized` (clé factice) | Mise en veille et reprise fonctionnent sur AKS. Le script cherchait `api.openai.com` dans le texte de l'erreur, que kagent n'expose pas : faux négatif du contrôle, pas de Substrate. |
| 5. Cilium laisse-t-il passer tous les paquets Substrate ? | oui | 2 nœuds surveillés, 2 paquets refusés, dont 0 pour Substrate | Pas de règle Cilium particulière à prévoir pour Substrate. |
| 6. Le MCP de kagent est-il appelable à travers agentgateway ? | oui | `tools/list` à travers la passerelle : 27 outils, dont `invoke_agent`, `list_agents`, `create_session` | Les agents kagent peuvent être exposés à LibreChat comme outils MCP via la passerelle, comme prévu. |
| 7. Un `Workspace` KAITO est-il accepté en tier Free ? | oui | `workspace.kaito.sh/spike-workspace created (server dry run)` | Le tier Free suffit pour le module KAITO. La création réelle d'un nœud GPU reste à vérifier. |

## Reste à relever

- Le registre du chart agentgateway affiché par `Start-Spike.ps1` (`cr.agentgateway.dev/charts` ou `ghcr.io/agentgateway/charts`) n'a pas été noté.
- Les deux paquets refusés par Cilium hors Substrate n'ont pas été identifiés.

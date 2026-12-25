# Local Helm charts

The manifests that `terraform/platform` installs. Terraform sets the values; the defaults only let the charts be tested on their own.

| Chart | Purpose |
|---|---|
| `gateway-api-crds` | Gateway API 1.7.0 CRDs, standard channel: the upstream `standard-install.yaml`, unmodified |
| `gateway` | Internal agentgateway: the `ai-gateway` Gateway, the route that serves the models, Entra ID authentication, per-user limits, user, model and family labels on metrics, model prices. With `agents.enabled`: the agents of kagent as callers, by a token that Agent Substrate signs, with a limit per agent. With `kagentMcp.enabled`: the MCP endpoint of kagent under `/mcp`, for users, with its own authentication and limit. With `public.enabled`: the `public-gateway` Gateway on the static public IP with one HTTPS listener per interface that has a host (LibreChat, kagent, Grafana, registry), and the `letsencrypt` ClusterIssuer |
| `models` | The models the `models` route of `gateway` serves, one `AgentgatewayModel` each: the Foundry deployments (keyless), optionally a self-hosted model and a Scaleway model whose API key External Secrets reads from Key Vault. With `local.stopped`: the 503 answer of the gateway in place of the self-hosted model, whose GPU is off |
| `local-model` | The model KAITO serves on a GPU node: the `Workspace`, whose creation starts the billing of the node, the NetworkPolicy that lets only the internal gateway and Prometheus reach it, optionally the length of its context and the PodMonitor. Installed only while the GPU is on |
| `kagent-bootstrap` | What the kagent CLI does outside Helm: a Job that creates the certificate authorities and signing key of Agent Substrate, a Job that creates the PostgreSQL roles, the ExternalSecrets that build the connection strings, and the NetworkPolicies that say who may reach the kagent controller, UI and tools. It installs into `kagent`, `ate-system`, `podcertificate-controller-system` and `agentgateway-system`, which must exist |
| `agents` | The agents published with kagent, one `ModelConfig` and one `Agent` each, calling the internal gateway with a token that Agent Substrate signs, and the `Harness` that runs them |
| `librechat-support` | What the official LibreChat chart needs next to it: the ServiceAccount and SecretStore that read Key Vault, the three ExternalSecrets that fill its Secrets (application, Meilisearch, MongoDB) and, with `chatHost`, the route on `public-gateway` |
| `monitoring-support` | What kube-prometheus-stack needs next to it: the NetworkPolicies that let only the oauth2-proxy of Grafana and Prometheus reach Grafana, and only Grafana reach Prometheus |
| `dashboards` | The two Grafana dashboards, in French, one ConfigMap per file of `files/`: usage and cost, agents and MCP. The sidecar of Grafana loads them into the folder `folder` |
| `registry-support` | What agentregistry needs next to it: the ServiceAccounts and SecretStores that read Key Vault, the ExternalSecret that builds its connection string, a Job that creates its PostgreSQL role, and the NetworkPolicy that lets only its oauth2-proxy and the catalogue Job reach it |
| `registry-catalog` | The content of agentregistry, one `Agent` per agent of kagent and the MCP server that calls them, and the Job that writes it. The Job fails if the registry refuses one entry |
| `portal` | What oauth2-proxy needs in front of the admin UIs: the ServiceAccount it runs under, which also reads Key Vault, and per entry of `uis` a Secret (cookie secret and client ID, no client secret) and a route on `public-gateway`, limited to the HTTP `methods` of the entry when it lists some |

## Change a chart

Bump `version` in its `Chart.yaml` and in the matching `helm_release` of `terraform/platform`. Terraform compares the version and the values, not the templates: without the bump, it does not see the change.

### `kagent-bootstrap`

The new version also runs both Jobs again, because their names carry it (`substrate-pki-<version>` in `ate-system`, `db-prep-<version>` in `kagent`). The certificate Job creates only what is missing: it never replaces an authority. It replaces one object, the ConfigMap `substrate-service-dns-ca` in `agentgateway-system`, when it differs from the authority it copies. The SQL Job sets the passwords again from the Secret `db-prep-passwords`.

**The images, `kubectlAte`, `postgres.host` and `postgres.adminUser` are part of the Jobs, which Kubernetes does not let change.** Changing one of them without a new version makes the Helm upgrade fail. If a Job fails, Helm removes it with its logs: follow them [during the apply](../README.md#follow-the-installation-of-kagent).

The two SQL files are unmodified copies: do not edit them.

| File | Source | SHA-256 |
|---|---|---|
| `files/kagent-setup.sql` | [kagent v1.1.1](https://github.com/kagent-dev/kagent/blob/v1.1.1/go/core/pkg/postgressetup/setup.sql), `go/core/pkg/postgressetup/setup.sql` | `ed02e38bd6ae05c6ac9b374610d3728bdb9c8749e238e358b92a146cd1184f59` |
| `files/substrate-setup.sql` | [Agent Substrate v1.1.0](https://github.com/kagent-dev/substrate/blob/v1.1.0/pkg/postgressetup/setup.sql), `pkg/postgressetup/setup.sql` | `609aa9900dcee152a9e8cc75b9fd6ec57f37e70ed9dfd73c820cf2e2bf310a09` |

For a new Substrate version, change `kubectlAte` in `values.yaml` too: the checksum is in `kubectl-ate-linux-amd64.sha256`, next to the binary in the release.

#### Replace the certificate authorities

They expire 365 days after they were created, and nothing renews them. This follows the procedure of kagent (`helm/README.md`). The ConfigMap that this repository adds, `substrate-service-dns-ca`, needs no step of its own: the Job of step 2 refreshes it. It has not been tried. The agents are unavailable in the meantime.

1. Delete the authorities, and the copy kept in `ate-system`:

   ```powershell
   kubectl -n ate-system delete secret actor-id-ca-pool actor-id-ca-certs egress-mitm-ca-pool
   kubectl -n podcertificate-controller-system delete secret service-dns-ca-pool pod-identity-ca-pool postgres-ca-pool
   ```

2. Bump the version of `kagent-bootstrap`, then run `deploy-platform.ps1`: the certificate Job creates them again, and replaces the copy that the gateway reads.
3. Restart Agent Substrate, then kagent:

   ```powershell
   kubectl -n podcertificate-controller-system rollout restart deployment
   kubectl -n ate-system rollout restart deployment
   kubectl -n ate-system rollout restart daemonset
   kubectl -n kagent rollout restart deployment
   ```

#### Change the PostgreSQL passwords

After new values in Key Vault, for example with a new `secret_version` (see [SECURITY.md](../SECURITY.md#regenerating-secrets)), the order matters: External Secrets reads the vault every hour, and the SQL Job would apply the old passwords. This has not been tried.

1. Make External Secrets read the vault now, and check that `LAST SYNC` is recent:

   ```powershell
   kubectl -n kagent annotate externalsecret --all "force-sync=$(Get-Date -UFormat %s)" --overwrite
   kubectl -n ate-system annotate externalsecret --all "force-sync=$(Get-Date -UFormat %s)" --overwrite
   kubectl get externalsecret -A
   ```

2. Bump the version of `kagent-bootstrap`, then run `deploy-platform.ps1`: the SQL Job sets the new passwords.
3. Restart the two programs that read them when they start:

   ```powershell
   kubectl -n ate-system rollout restart deployment/ate-api-server
   kubectl -n kagent rollout restart deployment/kagent-controller
   ```

### `dashboards`

Grafana does not let anyone save these dashboards: change `files/*.json`, then the version. A metric that is not in `tests/metrics.txt` fails the tests: add it there from the documentation of its exporter, not from memory.

### `local-model`

Change it with the GPU off (`gpu-stop.ps1`), then turn the GPU on again: KAITO does not change the VM size nor the preset of a `Workspace` that exists, and the upgrade would be rolled back. `deploy-platform.ps1` refuses it while the GPU is on, a new version included. The name of the ConfigMap carries the context length, because KAITO does not restart the model when only the content of the ConfigMap changes. Helm knows nothing about a `Workspace`: a successful release does not mean that the model answers, and `atomic` never removes a node that is slow to start.

### `portal`

A new interface needs an entry in `local.uis` of `terraform/platform/portal.tf`, a listener of `gateway` and a NetworkPolicy in front of the application. An interface that signs nobody in must list its `methods` if users may only read.

### `registry-support`

As for `kagent-bootstrap`, the Job carries the version (`registry-db-prep-<version>`), cannot change without a new one, and sets the password again from its Secret. `files/token.sh` is a copy of the one of `kagent-bootstrap`: change both, a test compares them.

After a new password in Key Vault, make External Secrets read it (`kubectl -n agentregistry annotate externalsecret --all "force-sync=$(Get-Date -UFormat %s)" --overwrite`), bump the version, run `deploy-platform.ps1`, then restart the server as below: it reads its Secret only when it starts. This has not been tried on a cluster.

#### Restart or upgrade agentregistry

**Stop the server before another one starts: `rollout restart` and a plain upgrade do not.** Its PostgreSQL role is limited to 10 connections, because the smallest Azure server has 35 for everyone. Measured with v0.5.0 on a local PostgreSQL 16:

- a server needs 9 connections to start;
- it then holds 6 at rest, up to 9 after some use, and keeps idle ones for 30 minutes;
- a second pod next to the first fails with `too many connections for role "agentregistry"`. The first one keeps serving, and Terraform rolls the upgrade back when it times out.

The chart always starts the new pod first. The steps below have not been tried on a cluster.

1. Stop the server. The registry is unavailable from here on, its content stays in PostgreSQL:

   ```powershell
   kubectl -n agentregistry scale deployment agentregistry --replicas 0
   kubectl -n agentregistry wait pod -l app.kubernetes.io/name=agentregistry --for=delete --timeout=60s
   ```

2. For an upgrade, change `version` and `image.digest` in `terraform/platform/registry.tf`, then run `deploy-platform.ps1`: the upgrade sets the replica back to 1. For a restart, or if the Deployment is still at 0 afterwards:

   ```powershell
   kubectl -n agentregistry scale deployment agentregistry --replicas 1
   ```

### `registry-catalog`

The name of the Job carries the version and a hash of the content: a change of `agents` in `terraform/platform` writes the catalogue again. **Nothing is ever deleted**: an agent removed or renamed stays in the registry until someone deletes it through its API.

## Tests

The `charts` job of [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs, for each chart:

1. `helm lint` and `helm unittest` (helm-unittest plugin, tests in `tests/`);
2. `helm template` piped to kubeconform, with the default values, then with each `ci/*.yaml` of the chart, which turns optional parts on;
3. every `tests/*_test.sh`: for `kagent-bootstrap`, the scripts of the chart with fake commands; for `registry-support` and `registry-catalog`, theirs in the same way; for `models`, the JSON of its 503 answer, which needs `jq`; for `gateway`, a byte-for-byte comparison of the render without its kagent options with the files of `tests/golden/`; for `dashboards`, the JSON model, the PromQL syntax and the metric names. That one needs `jq` and `promtool`, at the version the workflow pins.

To run `helm lint` and `helm unittest` locally:

```sh
helm lint charts/gateway
helm unittest charts/gateway
```

Regenerate `charts/gateway/tests/golden/` only when a change to that default render is intended, and review its diff:

```sh
helm template gateway charts/gateway --namespace agentgateway-system > charts/gateway/tests/golden/default.yaml
helm template gateway charts/gateway --namespace agentgateway-system \
  --values charts/gateway/tests/golden/public.values.yaml > charts/gateway/tests/golden/public.yaml
```

kubeconform checks the custom resources against the schemas in [`.schemas`](.schemas/README.md). Some of them are generated and not committed: that page says how. The CRDs themselves are not validated, as they have no published schema.

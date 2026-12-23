# Substrate spike

Throwaway scripts that check whether kagent 1.1.1 and Agent Substrate work on AKS 1.37, Azure Linux and Cilium. This directory is deleted once [RESULTATS.md](RESULTATS.md) is filled in and used.

## Cost

Two `Standard_D4as_v5` nodes cost about 0.37 USD per hour, and they are billed until the resource group is deleted. **Run `Remove-Spike.ps1` the same day.** No GPU node is created.

## Prerequisites

- Windows. `Start-Spike.ps1` installs the kagent CLI with `get-kagent.ps1`, which only supports Windows.
- PowerShell 7.4 or later.
- `az`, `kubectl` and `helm` on the `PATH`, and an `az login` on the right tenant.
- The right to create a resource group and an AKS cluster, and quota for 8 vCPUs of the Dasv5 family in the region.
- Local ports 18080 and 18083 free.

## Run

From the root of the repository:

```powershell
./spike/Start-Spike.ps1 -SubscriptionId <subscription-id>
./spike/Test-Spike.ps1 -SubscriptionId <subscription-id> | Tee-Object spike-output.txt
./spike/Remove-Spike.ps1 -SubscriptionId <subscription-id>
```

`Start-Spike.ps1` and `Remove-Spike.ps1` show the subscription name and ask for confirmation. Add `-WhatIf` to see what they would do. All three scripts select the subscription in `az`, including with `-WhatIf`.

The scripts also accept `-Location` (default `swedencentral`) and `-Prefix` (default `agtspk`). Pass the same prefix to all three. They only touch `rg-<Prefix>-spike`, plus the node resource group that AKS manages for the cluster.

`Start-Spike.ps1` can be run again after a failure. It makes the spike cluster the current `kubectl` context.

`Test-Spike.ps1` prints one `OUI` or `NON` line per question, followed by the evidence. Copy it into `RESULTATS.md`, with the agentgateway chart registry that `Start-Spike.ps1` reported. `spike-output.txt` contains IP addresses and must not be committed.

## Choices made for the spike

- **Placeholder model key.** `kagent install` refuses to run without `OPENAI_API_KEY` for its default provider. The script always passes `spike-placeholder`, even if a real key is set. Agent turns therefore end in `TASK_STATE_FAILED` with an authentication error from the model. That is expected.
- **Question 4** does not need a model answer. `atelet` must report a successful checkpoint and then a successful restore of the same actor, with no Substrate failure in between, and both turns must reach OpenAI and get its 401 error. kagent suspends the runtime when a turn ends, so the default wait between the two calls is 90 seconds. Change it with `-IdleSeconds`.
- **Question 5** watches every Cilium agent, because `exec ds/cilium` would only see one of the two nodes. The answer is NON ("Non concluant") when questions 3 and 4 did not produce traffic. Only drops that involve the IP of a pod in `ate-system`, `kagent` or `podcertificate-controller-system` count.
- **The MCP gateway is a `ClusterIP`.** The default is a public load balancer, and the kagent API has no authentication in this install.

## Not verified before the first run

The scripts were tested with simulated tools only. Flags, fields, charts and log messages come from the source code of kagent 1.1.1, Substrate 1.1.0 and agentgateway 1.8.1. These points can only be checked on the real cluster:

- AKS offers 1.37 in the region and accepts this combination of options on the Free tier.
- Which registry serves the agentgateway charts.
- The managed Cilium agent includes `cilium-dbg` and allows `kubectl exec`.
- The KAITO version of the managed add-on serves `kaito.sh/v1beta1` and knows the `phi-4-mini-instruct` preset.
- The turn that fails on the placeholder key still triggers the suspension.
- The A2A status contains OpenAI's 401 error. If it hides it, question 4 answers NON: read the printed evidence and record `partiel`.

## When a question answers NON

```powershell
kubectl get pods -A
kubectl -n kagent describe agents.api.kagent.dev/spike-agent
kubectl -n kagent logs deployment/kagent-controller
kubectl -n ate-system logs daemonset/atelet -c atelet
kubectl -n agentgateway-system describe gateway,httproute,agentgatewaybackend
```

## Tests of the scripts

```powershell
Invoke-Pester spike
Invoke-ScriptAnalyzer -Path spike -Recurse -Severity Warning
```

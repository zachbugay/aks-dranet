# Prove the DRANET traffic paths

The demo sends Service Bus messages and requests `https://api.ipify.org` every five seconds.

| Traffic | Expected path |
|---|---|
| DNS | Primary pod interface to cluster DNS |
| Service Bus, TCP 5671 | Primary pod interface to worker node to private endpoint |
| Public HTTPS, including ipify, Entra authentication, and telemetry | DRANET secondary interface to `secondaryegress` to firewall to internet |

Use evidence from the same deployment and time window. The commands below are read-only; they do not deploy resources, change routes, or install tools.

## 1. Identify the current deployment

List the existing clusters in your Azure CLI subscription. If the demo is in a different subscription, set `$subscription` to that subscription ID.

```powershell
$subscription = az account show --query id -o tsv
az aks list --query '[].{cluster:name,resourceGroup:resourceGroup}' -o table
```

Replace `<resource-group-from-list>` below with the group of the cluster you want to review. Do not use the Network Watcher's group or cached `azd` outputs from a deleted deployment.

Run this block in PowerShell 7.3 or later. Native command failures stop the block instead of passing an empty NIC ID to the next command.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$group = azd env get-value resource_group_name
$aks = az aks list -g $group --query '[0].name' -o tsv
$prefix = $aks -replace '^aks-', ''
$applicationInsights = "appi-$prefix"
$serviceBus = az servicebus namespace list -g $group --query '[0].name' -o tsv
$firewall = "fw-$prefix"

$firewallPublicIp = az network public-ip show -g $group -n "pip-$prefix-firewall" --query ipAddress -o tsv
echo $firewallPublicIp

$endpointNic = az network private-endpoint show -g $group -n "pe-$prefix-servicebus" --query 'networkInterfaces[0].id' -o tsv
$endpointIp = az network nic show --ids $endpointNic --query 'ipConfigurations[0].privateIPAddress' -o tsv
echo $endpointIp
```

Record the firewall public IP and Service Bus private endpoint IP. Do not compare a new deployment with an old firewall or namespace.

Use the last hour initially. When saving evidence, record the UTC interval so application, firewall, and Service Bus results can be compared.

## 2. Confirm the pod has the claimed NIC

Use the Kubernetes context for `$cluster`.

```powershell
az aks get-credentials -g $group -n $aks
kubectl get pods -n dranet-demo -l app=dranet-demo -o wide
kubectl get nodes -o wide
kubectl get resourceclaims -n dranet-demo -o yaml

$pod = kubectl get pods -n dranet-demo -l app=dranet-demo -o jsonpath='{.items[0].metadata.name}'
kubectl get pod $pod -n dranet-demo -o yaml
kubectl exec -n dranet-demo $pod -c application -- cat /proc/net/dev
kubectl exec -n dranet-demo $pod -c application -- cat /proc/net/fib_trie
```

Confirm:

- The pod and application container reference the NIC claim.
- The generated ResourceClaim has an allocation from `dra.net`, requested through `standard-secondary-nic`.
- The pod has its primary interface and an additional interface. Do not assume the secondary interface is named `eth1`.
- The local IPv4 addresses include the primary pod address in `10.244.0.0/16` and a secondary address in `10.40.3.0/24`. In `fib_trie`, local addresses are marked `/32 host LOCAL`.

Record the **exact secondary private IP** and the hosting worker's **INTERNAL-IP**, normally `10.40.1.x`.

The application image does not include `iproute2`; these commands use existing tools. The proc files show interfaces and addresses, not the installed policy-routing rules. A claim's route configuration alone is not proof that traffic followed it.

## 3. Check application success and the public IP

Open **Azure Portal > Application Insights > the resource named by `$applicationInsights` > Logs**.

| Query file | Purpose |
|---|---|
| [requests.kql](requests.kql) | Authentication, messaging, and public-IP log messages |
| [results.kql](results.kql) | Per-cycle result, public IP, run ID, and trace ID |
| [spans.kql](spans.kql) | Root and operation spans with success and duration |

Run the files in this resource scope. They use `traces`, `requests`, and `dependencies`; workspace queries use different names such as `AppTraces`.

Find a cycle with:

- `DEMO_RESULT success`.
- A successful Service Bus send.
- A successful `public-ip.get`.
- A returned public IP equal to `$firewallPublicIp`.

Save its run ID, trace ID, timestamp, and public IP. A successful HTTP request or matching public IP alone does **not** prove use of the secondary NIC: primary node egress also routes through the firewall.

## 4. Prove HTTPS reaches the firewall from the secondary NIC

Open **Azure Portal > Azure Firewall > `$firewall` > Logs**, scoped to that firewall.

Run [firewall-egress.kql](firewall-egress.kql). It selects HTTPS traffic with a source in `10.40.3.0/24`.

For the selected application interval, confirm:

- `SourceIp` matches the pod's **exact secondary private IP** from step 2.
- `DestinationPort` is `443`.
- `Action` is `Allow`.

`SourceIp` is the original private source before firewall translation. Together with the application's returned public IP, this establishes secondary-interface traffic entering the firewall and internet traffic leaving through its public IP.

To inspect all traffic or denials:

```kusto
AZFWNetworkRule
| where TimeGenerated > ago(1h)
| project TimeGenerated, SourceIp, SourcePort, DestinationIp,
          DestinationPort, Protocol, Action, ActionReason, RuleCollection, Rule
| order by TimeGenerated desc
```

Add `| where Action =~ "Deny"` before `project` to select firewall denials.

The secondary HTTPS records also include authentication and telemetry. Network-rule logs contain destination IPs, not URLs. To identify ipify specifically, compare the destination IP with the pod's DNS answers during the same interval:

```powershell
kubectl exec -n dranet-demo $pod -c application -- getent ahostsv4 api.ipify.org
```

DNS answers can change. Matching destination IPs and timestamps is supporting correlation, not a shared application trace ID or proof that a later DNS answer was used by an earlier request.

## 5. Prove Service Bus uses private access

Open **Azure Portal > Service Bus namespace > `$serviceBus` > Monitoring > Logs**, scoped to that namespace.

```kusto
AZMSRunTimeAuditLogs
| where TimeGenerated > ago(1h)
| project TimeGenerated, ActivityName, NetworkType, ClientIp,
          Protocol, AuthType, Status, Count
| order by TimeGenerated desc
```

For the application's sending interval, look for:

| Field | Expected evidence |
|---|---|
| `ActivityName` | Send operations |
| `NetworkType` | `Private` |
| `ClientIp` | Hosting worker's primary private IP from step 2 |
| `Protocol` | AMQP |
| `AuthType` | Microsoft Entra authentication |
| `Status` | Success |
| `Count` | Operations aggregated over one minute |

With Azure CNI Overlay, primary pod traffic leaving the overlay is translated to the worker's IP. Therefore, Service Bus normally sees `10.40.1.x`, not the pod's `10.244.x.x`.

Runtime audit logs are aggregated; do not expect one record per message or a trace-ID match with Application Insights.

### Check errors and other Service Bus logs

```kusto
union isfuzzy=true withsource=LogTable AZMS*, AzureDiagnostics
| where TimeGenerated > ago(1h)
| order by TimeGenerated desc
| take 100
```

Use `AZMSDiagnosticErrorLogs` for diagnostic errors. For network-filter events:

```kusto
AzureDiagnostics
| where TimeGenerated > ago(1h)
| where Category == "VNetAndIPFilteringLogs"
| order by TimeGenerated desc
```

Operational logs concern management operations, not individual message sends. For message volume, open **Metrics > Incoming Messages**, filter `EntityName` to `messages`, and select **Sum**.

## 6. Confirm private messaging bypasses the firewall

Review the Azure route table:

```powershell
az network route-table route list -g $group --route-table-name "rt-$prefix-workload" --query '[].{destination:addressPrefix,nextHop:nextHopType,nextHopIp:nextHopIpAddress}' -o table
az network vnet subnet show -g $group --vnet-name "vnet-$prefix-workload" -n privateendpoints --query privateEndpointNetworkPolicies -o tsv
```

The custom table should contain only `0.0.0.0/0` pointing to the firewall, and private endpoint network policies should be `Disabled`. Azure's more-specific private endpoint/local routes take precedence over that default route.

In the firewall's Logs scope, search the same interval for the endpoint IP recorded in step 1:

```kusto
AZFWNetworkRule
| where TimeGenerated > ago(1h)
| where DestinationIp == "<replace-with-endpointIp>"
| project TimeGenerated, SourceIp, DestinationIp, DestinationPort, Action
| order by TimeGenerated desc
```

Expect no Service Bus connection records here while Service Bus audit logs show successful private sends.

**Neither `NetworkType = Private` nor an empty firewall query alone proves bypass.** A firewall can forward private traffic without changing the client IP. Use the routing configuration, successful private audit records, and absence of endpoint traffic in an actively logging firewall together.

## 7. Save the evidence

Keep the results for the same deployment and interval:

| Claim | Evidence to retain |
|---|---|
| DRANET attached the NIC | Pod claim reference, allocated ResourceClaim, local secondary IP |
| Application operations succeeded | Run ID, trace ID, successful spans, and `DEMO_RESULT success` |
| Secondary HTTPS traversed the firewall | Firewall record with the exact secondary source IP and `Allow` |
| Internet exit used the expected IP | ipify result equal to the current firewall public IP |
| Service Bus used the primary/private path | Successful private runtime audit records, worker client IP, and route configuration |
| Service Bus bypassed the firewall | Endpoint query has no corresponding traffic while firewall HTTPS records are present |

These are combined application, allocation, network, and service observations. Application and firewall/service logs do not share a guaranteed end-to-end trace ID.

## If results are missing

- Check resource scope and time window; repeated deployments use different names.
- Diagnostic collection must be enabled and target the intended workspace. Allow for ingestion delay; logs do not backfill earlier traffic.
- `allLogs` is a category group, not a table. Some tables appear only after matching events arrive.
- NSG and Kubernetes NetworkPolicy drops occur before the destination service and will not appear as firewall or Service Bus rejections.
- In workspace scope, filter `_ResourceId` to the current firewall or namespace. Do not mix deployments.

## Documentation

- [DRANET interface routes and rules](https://dranet.sigs.k8s.io/docs/user/interface-configuration/)
- [Azure Firewall monitoring](https://learn.microsoft.com/en-us/azure/firewall/monitor-firewall)
- [Firewall network-rule fields](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/tables/azfwnetworkrule)
- [Service Bus monitoring](https://learn.microsoft.com/en-us/azure/service-bus-messaging/monitor-service-bus-reference)
- [Service Bus runtime audit fields](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/tables/azmsruntimeauditlogs)

#requires -Version 7.3
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot -Parent

$group = azd env get-value resource_group_name
$cluster = azd env get-value cluster_name
$namespace = azd env get-value servicebus_namespace
$connectionString = azd env get-value APPLICATIONINSIGHTS_CONNECTION_STRING
az account set --subscription $env:AZURE_SUBSCRIPTION_ID

$registry = az acr list -g $group --query '[0].name' -o tsv
$server = az acr show -n $registry --query loginServer -o tsv
$tag = [guid]::NewGuid().ToString('N')
az acr build --registry $registry --image "dranet-demo:$tag" --target application --file .\src\DranetDemo\Dockerfile .

$applicationImage = "$server/dranet-demo:$tag"

$clientId = az identity list -g $group --query "[?ends_with(name, '-workload')].clientId | [0]" -o tsv
$endpointNic = az network private-endpoint list -g $group --query '[0].networkInterfaces[0].id' -o tsv
$endpointIp = az network nic show --ids $endpointNic --query 'ipConfigurations[0].privateIPAddress' -o tsv
$dnsIp = az aks show -g $group -n $cluster --query networkProfile.dnsServiceIp -o tsv
$monitorCidrs = az network list-service-tags --location $env:AZURE_LOCATION --query "values[?name=='AzureMonitor'].properties.addressPrefixes[]" -o tsv
az aks get-credentials -g $group -n $cluster --overwrite-existing

$replacements = @{
    '__WORKLOAD_CLIENT_ID__' = $clientId
    '__DNS_IP__' = $dnsIp
    '__PRIVATE_ENDPOINT_IP__' = $endpointIp
    '__SERVICEBUS_NAMESPACE__' = $namespace
    '__APPLICATION_IMAGE__' = $applicationImage
    '__APPLICATIONINSIGHTS_CONNECTION_STRING__' = $connectionString
    '__AZURE_MONITOR_RULES__' = ($monitorCidrs | ForEach-Object { "    - ipBlock:`n        cidr: $_" }) -join "`n"
}

$rendered = Join-Path $root '.demo'
$null = New-Item -ItemType Directory -Path $rendered -Force
foreach ($file in 'namespace-serviceaccount.yaml', 'resource-claim-template.yaml', 'network-policy.yaml', 'demo-job.yaml') {
    $content = Get-Content (Join-Path $root "k8s\$file") -Raw
    foreach ($replacement in $replacements.GetEnumerator()) {
        $content = $content.Replace($replacement.Key, $replacement.Value)
    }
    if ($file -eq 'demo-job.yaml') {
        foreach ($scenario in 'success', 'wrong-auth') {
            $content.Replace('__SCENARIO__', $scenario) | Set-Content (Join-Path $rendered "$scenario.yaml")
        }
    } else {
        $path = Join-Path $rendered $file
        $content | Set-Content $path
        kubectl apply -f $path
    }
}

& (Join-Path $root 'scripts\Test-Demo.ps1')

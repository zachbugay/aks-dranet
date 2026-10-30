#requires -Version 7.3
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot -Parent

kubectl delete job dranet-success dranet-wrong-auth dranet-wrong-servicebus -n dranet-demo --ignore-not-found --wait=true --timeout=120s
foreach ($scenario in 'success', 'wrong-auth') {
    Write-Host "`n--- $scenario ---"
    kubectl apply -f (Join-Path $root ".demo\$scenario.yaml")
    try {
        kubectl wait "job/dranet-$scenario" -n dranet-demo --for=condition=complete --timeout=330s
    } finally {
        kubectl logs "job/dranet-$scenario" -n dranet-demo -c application
    }
    kubectl delete job "dranet-$scenario" -n dranet-demo --wait=true --timeout=120s
}

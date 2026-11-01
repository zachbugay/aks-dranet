#!/usr/bin/env bash

set -euo pipefail

missing=0

_require_env() {
  if [ -z "$2" ]; then
    echo "Missing required environment variable: $1" >&2
    missing=1
  fi
}

_require_env AKS_RESOURCE_GROUP "${AKS_RESOURCE_GROUP:-}"
_require_env AKS_CLUSTER_NAME "${AKS_CLUSTER_NAME:-}"
_require_env AKS_DNS_IP "${AKS_DNS_IP:-}"
_require_env ACR_NAME "${ACR_NAME:-}"
_require_env ACR_LOGIN_SERVER "${ACR_LOGIN_SERVER:-}"
_require_env APPLICATIONINSIGHTS_CONNECTION_STRING "${APPLICATIONINSIGHTS_CONNECTION_STRING:-}"
_require_env DEPLOYMENT_TOKEN "${DEPLOYMENT_TOKEN:-}"
_require_env GITHUB_USERNAME "${GITHUB_USERNAME:-}"
_require_env GITHUB_REPO_NAME "${GITHUB_REPO_NAME:-}"
_require_env GITHUB_TOKEN "${GITHUB_TOKEN:-}"
_require_env SERVICEBUS_NAMESPACE "${SERVICEBUS_NAMESPACE:-}"
_require_env SERVICEBUS_PRIVATE_ENDPOINT_IP "${SERVICEBUS_PRIVATE_ENDPOINT_IP:-}"
_require_env WORKLOAD_CLIENT_ID "${WORKLOAD_CLIENT_ID:-}"

if [ "$missing" -ne 0 ]; then
  echo "Set them with: azd env set <NAME> <value>" >&2
  echo "GITHUB_TOKEN must be a PAT with 'repo' scope:" >&2
  echo "https://fluxcd.io/flux/installation/bootstrap/github/#github-pat" >&2
  exit 1
fi

# az acr build --registry "$ACR_NAME" \
#   --image "dranet-demo:${DEPLOYMENT_TOKEN}" \
#   --target application \
#   --file './src/DranetDemo/Dockerfile' .

APPLICATION_IMAGE="${ACR_LOGIN_SERVER}/dranet-demo:${DEPLOYMENT_TOKEN}"

az aks get-credentials \
  --resource-group "$AKS_RESOURCE_GROUP" \
  --name "$AKS_CLUSTER_NAME" \
  --overwrite-existing

if kubectl get gitrepository flux-system -n flux-system >/dev/null 2>&1; then
  echo "Flux is already bootstrapped on '$AKS_CLUSTER_NAME'; skipping bootstrap."
  echo "Applying config map..."
  kubectl -n flux-system create configmap demo-vars \
  --from-literal="AKS_DNS_IP=$AKS_DNS_IP" \
  --from-literal="APPLICATION_IMAGE=$APPLICATION_IMAGE" \
  --from-literal="APPLICATIONINSIGHTS_CONNECTION_STRING=$APPLICATIONINSIGHTS_CONNECTION_STRING" \
  --from-literal="SERVICEBUS_PRIVATE_ENDPOINT_IP=$SERVICEBUS_PRIVATE_ENDPOINT_IP" \
  --from-literal="SERVICEBUS_NAMESPACE=$SERVICEBUS_NAMESPACE" \
  --from-literal="WORKLOAD_CLIENT_ID=$WORKLOAD_CLIENT_ID" \
  --dry-run=client -o yaml > .demo/demo-vars.yaml
  
  kubectl apply -f .demo/demo-vars.yaml

  echo "Done!"
  exit 0
fi

echo "Bootstrapping Flux on '$AKS_CLUSTER_NAME'..."
flux bootstrap github \
  --components-extra=source-watcher \
  --context="$AKS_CLUSTER_NAME" \
  --owner="$GITHUB_USERNAME" \
  --repository="$GITHUB_REPO_NAME" \
  --branch=main \
  --personal \
  --token-auth \
  --path=k8s/clusters/demo-cluster

#!/usr/bin/env bash
# Creates rg-{client}-{env} for each client. Safe to re-run.

set -euo pipefail

usage() {
  echo "Usage: $0 --clients <c1,c2> --env-name <env> [--location <region>] [--dry-run]"
  exit 1
}

CLIENTS="" ENV_NAME="" LOCATION="centralindia" DRY_RUN=false
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--dry-run" ]]; then DRY_RUN=true; shift; continue; fi
  [[ $# -ge 2 ]] || usage
  case "$1" in
    --clients)  CLIENTS=$2 ;;
    --env-name) ENV_NAME=$2 ;;
    --location) LOCATION=$2 ;;
    *) echo "Unknown argument: $1"; usage ;;
  esac
  shift 2
done
[[ -n "$CLIENTS" && -n "$ENV_NAME" ]] || usage

# Sign in with the client secret if set; otherwise use the current session
# (GitHub Actions federated login through azure/login, or your own "az login")
if [[ -n "${AZURE_CLIENT_SECRET:-}" ]]; then
  az login --service-principal -u "${AZURE_CLIENT_ID:?not set}" \
    -p "$AZURE_CLIENT_SECRET" --tenant "${AZURE_TENANT_ID:?not set}" -o none
fi
if [[ -n "${AZURE_SUBSCRIPTION_ID:-}" ]]; then
  az account set --subscription "$AZURE_SUBSCRIPTION_ID"
fi
echo "Subscription: $(az account show --query name -o tsv)"

for CLIENT in $(printf '%s' "$CLIENTS" | tr ',\r' '  '); do
  RG="rg-${CLIENT}-${ENV_NAME}"
  if [[ "$(az group exists --name "$RG")" == "true" ]]; then
    echo "Skipped (exists): $RG"
  elif $DRY_RUN; then
    echo "Would create: $RG in $LOCATION"
  else
    az group create --name "$RG" --location "$LOCATION" \
      --tags client="$CLIENT" environment="$ENV_NAME" -o none
    echo "Created: $RG"
  fi
done

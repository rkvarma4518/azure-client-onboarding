#!/usr/bin/env bash
# One-time setup, run by an admin with their own "az login". Safe to re-run.
# Creates the deployer service principal, its GitHub federated credential and roles.

set -euo pipefail

usage() {
  echo "Usage: $0 --app-name <name> --subscription <id>"
  echo "          --gh-org <org> --gh-repo <repo> --gh-env <env>"
  echo "          [--github-org-id <id> --github-repo-id <id>]"
  exit 1
}

APP_NAME="" SUB="" GH_ORG="" GH_REPO="" GH_ENV="" ORG_ID="" REPO_ID=""
while [[ $# -gt 0 ]]; do
  [[ $# -ge 2 ]] || usage
  case "$1" in
    --app-name)     APP_NAME=$2 ;;
    --subscription) SUB=$2 ;;
    --gh-org)         GH_ORG=$2 ;;
    --gh-repo)        GH_REPO=$2 ;;
    --gh-env)         GH_ENV=$2 ;;
    --github-org-id)  ORG_ID=$2 ;;
    --github-repo-id) REPO_ID=$2 ;;
    *) echo "Unknown argument: $1"; usage ;;
  esac
  shift 2
done

[[ -n "$APP_NAME" && -n "$SUB" && -n "$GH_ORG" && -n "$GH_REPO" && -n "$GH_ENV" ]] || usage
az account set --subscription "$SUB"
SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
SCOPE="/subscriptions/$SUB_ID"
echo "Subscription: $(az account show --query name -o tsv) ($SUB_ID)"

APP_ID=$(az ad app list --filter "displayName eq '$APP_NAME'" --query "[0].appId" -o tsv)
if [[ -z "$APP_ID" ]]; then
  APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
  echo "Created app registration"
fi

SP_ID=$(az ad sp list --filter "appId eq '$APP_ID'" --query "[0].id" -o tsv)
if [[ -z "$SP_ID" ]]; then
  SP_ID=$(az ad sp create --id "$APP_ID" --query id -o tsv)
  echo "Created service principal"
fi

# GitHub federated credential (replaces the client secret)
add_fic() { # name subject
  local found attempt
  found=$(az ad app federated-credential list --id "$APP_ID" \
            --query "[?subject=='$2'].name" -o tsv)
  if [[ -n "$found" ]]; then echo "Skipped credential: $found"; return; fi
  for attempt in 1 2 3 4 5; do
    if az ad app federated-credential create --id "$APP_ID" --parameters \
         "{\"name\":\"$1\",\"issuer\":\"https://token.actions.githubusercontent.com\",\"subject\":\"$2\",\"audiences\":[\"api://AzureADTokenExchange\"]}" -o none; then
      echo "Created credential: $1"; return
    fi
    echo "Retrying ($attempt/5)..."; sleep 10
  done
  echo "Could not create credential: $1" >&2; exit 1
}
add_fic "github-$GH_ENV" "repo:$GH_ORG/$GH_REPO:environment:$GH_ENV"
if [[ -n "$ORG_ID" && -n "$REPO_ID" ]]; then
  add_fic "github-$GH_ENV-immut" "repo:$GH_ORG@$ORG_ID/$GH_REPO@$REPO_ID:environment:$GH_ENV"
fi

assign_role() { # role [extra args]
  local role=$1 count attempt; shift
  count=$(az role assignment list --scope "$SCOPE" \
    --query "length([?principalId=='$SP_ID' && roleDefinitionName=='$role'])" -o tsv)
  if [[ "$count" != "0" ]]; then echo "Skipped role: $role"; return; fi
  for attempt in 1 2 3 4 5; do
    if az role assignment create --assignee-object-id "$SP_ID" \
         --assignee-principal-type ServicePrincipal --role "$role" \
         --scope "$SCOPE" "$@" --only-show-errors -o none; then
      echo "Assigned role: $role"; return
    fi
    echo "Retrying ($attempt/5)..."; sleep 15
  done
  echo "Could not assign role: $role" >&2; exit 1
}

# The deployer may only assign or remove: Contributor, RBAC Administrator,
# Storage Blob Data Contributor (what script 02 needs)
ALLOWED="b24988ac-6180-42a0-ab88-20f7382dd24c, f58310d9-a9f6-439a-9e8d-f62e7b41a168, ba92f5b4-2d11-453d-a403-e96b0029c9fe"
CONDITION="((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$ALLOWED})) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$ALLOWED}))"

assign_role "Contributor"
# assign_role "Role Based Access Control Administrator" --condition "$CONDITION" --condition-version "2.0"
assign_role "Role Based Access Control Administrator"

# Microsoft Graph permission so script 02 can create app registrations
GRAPH_SP_ID=$(az ad sp show --id 00000003-0000-0000-c000-000000000000 --query id -o tsv)
PERMISSION_ID="1bfefb4e-e0b5-418b-a88f-73c46d2cc8e9"   # Application.ReadWrite.All
URL="https://graph.microsoft.com/v1.0/servicePrincipals/$SP_ID/appRoleAssignments"
HAS=$(az rest --method get --url "$URL" --query "length(value[?appRoleId=='$PERMISSION_ID'])" -o tsv)
if [[ "$HAS" != "0" ]]; then
  echo "Skipped Graph permission"
else
  az rest --method post --url "$URL" --headers "Content-Type=application/json" --body \
    "{\"principalId\":\"$SP_ID\",\"resourceId\":\"$GRAPH_SP_ID\",\"appRoleId\":\"$PERMISSION_ID\"}" -o none
  echo "Granted Graph permission: Application.ReadWrite.All"
fi

echo
echo "AZURE_CLIENT_ID=$APP_ID"
echo "AZURE_TENANT_ID=$TENANT_ID"
echo "AZURE_SUBSCRIPTION_ID=$SUB_ID"
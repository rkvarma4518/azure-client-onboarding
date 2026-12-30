# Azure client onboarding (`scripts-sp`)

| Script | Run by | Purpose |
|---|---|---|
| `00-create-deployer-federated-sp.sh` | Admin, once | Creates the deployer service principal, GitHub federated credential, subscription roles and Graph permission |
| `01-create-resource-groups.sh` | Deployer or you | Creates `rg-{client}-{env}` |
| `02-create-federated-identity.sh` | Deployer or you | Creates one app registration with a federated credential and roles on each client resource group |

Existing resources are skipped, so the scripts are safe to re-run.

## Requirements
- Azure CLI and Bash
- For `00`: Owner on the subscription, plus Global Administrator or Privileged Role Administrator in Entra ID

## 1. Admin setup (once)
```bash
az login
bash scripts-sp/00-create-deployer-federated-sp.sh \
  --app-name sp-client-deployer \
  --subscription <subscription-id> \
  --gh-org <org> --gh-repo <repo-that-runs-the-workflow> --gh-env dev \
  --github-org-id <org-id> --github-repo-id <repo-id>
```
Get the IDs with `gh api repos/<org>/<repo> --jq '"\(.owner.id) \(.id)"'`.

## 2. GitHub setup
In the `dev` environment, add these **secrets** from the output of `00`:
`AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`

Add this repository **variable**:
`CLIENTS` = `contoso,fabrikam`

No client secret is needed.

## 3. Run the pipeline
Go to **Actions → Onboard clients → Run workflow** (`.github/workflows/onboard.yml`).

| Input | Meaning | Default |
|---|---|---|
| `app_name` | App registration to create or reuse | none |
| `env_name` | Used in `rg-{client}-{env}` and as the new identity's GitHub environment | `dev` |
| `location` | Azure region | `eastus` |
| `gh_org`, `gh_repo` | Repo that will use the new identity | `rkvarma4518`, `client-data-platform-iac` |
| `github_org_id`, `github_repo_id` | IDs of that owner and repo | preset |
| `dry_run` | Previews resource groups and skips `02` | ticked |

## Run locally
Use your own account. The deployer can sign in only from GitHub Actions.
```bash
az login
az account set --subscription <subscription-id>

bash scripts-sp/01-create-resource-groups.sh \
  --clients "contoso,fabrikam" --env-name dev --location eastus --dry-run

bash scripts-sp/02-create-federated-identity.sh \
  --app-name <app-name> --clients "contoso,fabrikam" --env-name dev \
  --gh-org <org> --gh-repo <repo> --gh-env dev \
  --github-org-id <org-id> --github-repo-id <repo-id>
```
Remove `--dry-run` to create the groups. Run `01` before `02`.

## Permissions and security
The deployer has:
- **Contributor** and **Role Based Access Control Administrator** (without a condition) on the subscription
- **Application.ReadWrite.All** in Microsoft Graph

This lets it assign any Azure role and change any app registration in the tenant. Require reviewers on the `dev` environment and restrict it to your main branch.

The identity created by `02` gets **Contributor** on each client resource group, and can assign only **Storage Blob Data Contributor** there.

## Troubleshooting
| Message | What to do |
|---|---|
| `does not exist or one of its queried reference-property objects` | Entra ID is still replicating; run again |
| `Insufficient privileges` or `must in the local tenant` | Check the signed-in account and that `Application.ReadWrite.All` is granted |
| `Resource group not found` | Run `01` first, with the same `--env-name` |
| Federated login fails in Actions | The repo and environment must match those given to `00` |

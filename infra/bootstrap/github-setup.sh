#!/usr/bin/env bash
# After `terraform apply` in infra/bootstrap: hand its outputs to GitHub.
#   - repository variables (tenant, subscription, registry, state storage, plan/build identities)
#   - the "azure-staging" and "azure-production" environments, each with the identity that deploys it,
#     both limited to the main branch, and production waiting for your approval
# Nothing here is secret: the identities only work from this repository's workflows (OIDC).
#
#   cd infra/bootstrap && ./github-setup.sh [owner/repo]
set -euo pipefail
cd "$(dirname "$0")"

REPO="${1:-milad665/Yas-Games}"
OUT=$(terraform output -json)

echo "Repository variables for $REPO:"
echo "$OUT" | jq -r '.github_variables.value | to_entries[] | "\(.key)\t\(.value)"' |
  while IFS=$'\t' read -r key value; do
    gh variable set "$key" --repo "$REPO" --body "$value"
    echo "  $key"
  done

ME=$(gh api user --jq .id)
for ENV in staging production; do
  GH_ENV="azure-$ENV"
  if [ "$ENV" = production ]; then
    # every production deploy waits for you to approve it (your own pushes included)
    gh api -X PUT "repos/$REPO/environments/$GH_ENV" --input - >/dev/null <<JSON
{"reviewers":[{"type":"User","id":$ME}],"prevent_self_review":false,
 "deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
JSON
  else
    gh api -X PUT "repos/$REPO/environments/$GH_ENV" --input - >/dev/null <<JSON
{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
JSON
  fi
  # only workflows running on main may deploy (the Azure side checks the environment name too)
  if ! gh api "repos/$REPO/environments/$GH_ENV/deployment-branch-policies" --jq '.branch_policies[].name' | grep -qx main; then
    gh api -X POST "repos/$REPO/environments/$GH_ENV/deployment-branch-policies" -f name=main -f type=branch >/dev/null
  fi
  CLIENT_ID=$(echo "$OUT" | jq -r ".github_environment_variables.value.$ENV.AZURE_DEPLOY_CLIENT_ID")
  gh variable set AZURE_DEPLOY_CLIENT_ID --repo "$REPO" --env "$GH_ENV" --body "$CLIENT_ID"
  echo "Environment $GH_ENV: AZURE_DEPLOY_CLIENT_ID set"
done

echo "Done. Push to main (or run the Azure workflow by hand) to build and deploy."

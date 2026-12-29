# Little Sparks on Azure

The public edition runs on **Azure Container Apps**, built and deployed by
[`.github/workflows/azure.yml`](../.github/workflows/azure.yml) with Terraform. It runs next to
`deploy.yml`, which keeps deploying the homelabs and Firebase: `kids.studioaices.com` stays on
Firebase until Little Sparks Plus is ready, then moves with one DNS change (see the end).

## How the pipeline works

```
pull request ──► Terraform fmt + validate
             ├─► build the image, run it, smoke-test it (not pushed)
             └─► terraform plan for staging and production, posted on the pull request

push to main ──► build once ─► push sha-<commit> to the registry
                                   │
                                   ▼
                 staging: plan + apply that image ─► smoke test the live URL
                                   │
                                   ▼   (waits for your approval in GitHub)
                 production: plan + apply the same image ─► smoke test
```

- **One image, promoted.** Production runs exactly the image staging was tested with.
- **Rollback:** Actions → Azure → *Run workflow*, with `image_tag` set to an older `sha-<commit>`.
  It goes through staging and your approval, like any deploy.
- **No secrets anywhere.** GitHub signs in to Azure with OIDC. There are four identities, each
  allowed to do only its own job:

  | Identity | Used by | May |
  | --- | --- | --- |
  | `github-littlesparks-plan` | pull requests | read both environments and their state (and list the container apps' secrets, which Terraform needs to plan; the apps have none) |
  | `github-littlesparks-build` | pushes to main | push images to the registry |
  | `github-littlesparks-staging` | GitHub environment `azure-staging` | change the staging resource group |
  | `github-littlesparks-production` | GitHub environment `azure-production` | change the production resource group |

  The GitHub environments are called `azure-…` because `production` is already the homelab's.
  The identities trust GitHub's *immutable* token subjects, which include the owner and
  repository IDs (`repo:milad665@6799112/Yas-Games@1422462718:…`), so a renamed or re-created
  repository can't use them (`github_subject_prefix` in `bootstrap/variables.tf`).
- **Plans before applies.** Every deploy plans, shows the plan in the run summary, and applies
  exactly that plan.

## What's in Azure

| Resource group | What |
| --- | --- |
| `rg-littlesparks-shared` | Terraform state (storage account, Entra ID only, versioned) and the container registry (Basic) |
| `rg-littlesparks-staging` | Container Apps environment + app (sleeps when unused: `min_replicas = 0`), logs |
| `rg-littlesparks-production` | the same, with one copy always awake (`min_replicas = 1`) |

All in **Azure subscription 1**, region Germany West Central (West Europe refuses new resources for this subscription). Roughly: the registry is about €5 a month,
production's always-awake copy is about €5–15 (less when it's idle), and logs are capped at 0.5 GB a day per environment.
Staging costs close to nothing while it sleeps.

| Folder | What |
| --- | --- |
| `bootstrap/` | run **once by hand**: state storage, registry, resource groups, app identities, GitHub identities |
| `app/` | one environment; `env/staging.tfvars` and `env/production.tfvars` say what differs |

## One-time setup

You need the Azure CLI signed in to the account that owns Azure subscription 1, plus `terraform`,
`gh` (signed in to GitHub) and `jq`.

```bash
az login
```

```bash
cd infra/bootstrap && terraform init
```

```bash
terraform apply -var subscription_id=57bbb4e7-13db-473f-8e19-a0722e29660d
```

Then hand the results to GitHub (repository variables, and the `azure-staging` and
`azure-production` environments, with production waiting for your approval):

```bash
./github-setup.sh
```

That's it: the next push to main that touches the site deploys it (or run the **Azure** workflow
by hand). The first run shows the two addresses, like
`https://ca-littlesparks-staging.<random>.germanywestcentral.azurecontainerapps.io`.

The bootstrap keeps its state in `infra/bootstrap/terraform.tfstate` on your Mac (it's
git-ignored). Keep it: you need it to change the bootstrap later. If it's lost, the resources are
fine, but you'd have to `terraform import` them.

**Optional repository variables** (used by the image build, as for Firebase): `PUBLIC_SITE_URL`
and `STRIPE_DONATE_URL`.

## Working on the infrastructure

Change something in `app/`, open a pull request, and read the plans the pipeline posts. To plan on
your Mac instead (you have read and write access to the state):

```bash
cd infra/app && terraform init -backend-config="resource_group_name=rg-littlesparks-shared" -backend-config="storage_account_name=<TFSTATE_STORAGE_ACCOUNT>" -backend-config="container_name=tfstate" -backend-config="key=staging.tfstate"
```

```bash
terraform plan -var-file=env/staging.tfvars -var acr_login_server=<ACR_LOGIN_SERVER> -var image="$(terraform output -raw image)"
```

(`<TFSTATE_STORAGE_ACCOUNT>` and `<ACR_LOGIN_SERVER>` are in `terraform output` in `bootstrap/`.)
Applying is the pipeline's job; don't apply from your Mac unless something is stuck.

## Later: moving kids.studioaices.com to Azure

When Plus is ready: add the custom domain and its free managed certificate to the production app
(Terraform, `azurerm_container_app_custom_domain`), add the DNS records Azure asks for, check it
works, then remove the domain from Firebase and the `public` job from `deploy.yml`.

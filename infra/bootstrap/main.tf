# One-time setup, run by hand (see infra/README.md). Creates what the pipeline itself needs:
#   - a storage account for the Terraform state of every environment
#   - the container registry that every environment pulls the same image from
#   - one resource group per environment, with the identity its container app uses to pull images
#   - four GitHub identities (OIDC, no secrets), each allowed to do only its own job:
#       plan       pull requests: read the environments and their state, change nothing
#                  (plus listing container app secrets, which a plan needs; see plan_app_secrets)
#       build      pushes to main: push images to the registry
#       staging    the "azure-staging" GitHub environment: change the staging resource group
#       production the "azure-production" GitHub environment: change the production resource group
#   (not "production": the homelab deploy in deploy.yml already uses that GitHub environment)

terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
    azuread = { source = "hashicorp/azuread", version = "~> 3.0" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "azurerm" {
  subscription_id                 = var.subscription_id
  resource_provider_registrations = "none" # Microsoft.App and friends are already registered
  storage_use_azuread             = true   # the state account has no access keys
  features {}
}

provider "azuread" {}

data "azurerm_client_config" "me" {}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  tags = { project = "little-sparks", managed_by = "terraform-bootstrap" }
  # what each GitHub identity may run as: the OIDC subject GitHub puts in its token
  github_subjects = {
    plan       = "${var.github_subject_prefix}:pull_request"
    build      = "${var.github_subject_prefix}:ref:refs/heads/main"
    staging    = "${var.github_subject_prefix}:environment:azure-staging"
    production = "${var.github_subject_prefix}:environment:azure-production"
  }
}

# ---------------- shared: Terraform state and the image registry ----------------

resource "azurerm_resource_group" "shared" {
  name     = "rg-${var.name}-shared"
  location = var.location
  tags     = local.tags
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "st${replace(var.name, "-", "")}tf${random_string.suffix.result}"
  resource_group_name             = azurerm_resource_group.shared.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false # Entra ID only: the pipeline never holds a storage key
  default_to_oauth_authentication = true
  tags                            = local.tags

  blob_properties {
    versioning_enabled = true # every state change can be rolled back
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }
}

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
}

# you (whoever runs this) can read and write the state too, e.g. for `terraform plan` on your Mac
resource "azurerm_role_assignment" "me_state" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.me.object_id
}

resource "azurerm_container_registry" "acr" {
  name                = "cr${replace(var.name, "-", "")}${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.shared.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false # pulls and pushes use Entra identities, never a password
  tags                = local.tags
}

# ---------------- one resource group per environment ----------------

resource "azurerm_resource_group" "env" {
  for_each = toset(var.environments)
  name     = "rg-${var.name}-${each.key}"
  location = var.location
  tags     = merge(local.tags, { environment = each.key })
}

# the identity the container app runs as; it may pull images and nothing else
resource "azurerm_user_assigned_identity" "app" {
  for_each            = toset(var.environments)
  name                = "id-${var.name}-${each.key}"
  resource_group_name = azurerm_resource_group.env[each.key].name
  location            = var.location
  tags                = azurerm_resource_group.env[each.key].tags
}

resource "azurerm_role_assignment" "app_pull" {
  for_each             = toset(var.environments)
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.app[each.key].principal_id
}

# ---------------- GitHub identities (OIDC federation) ----------------

resource "azuread_application" "github" {
  for_each     = local.github_subjects
  display_name = "github-${var.name}-${each.key}"
  owners       = [data.azurerm_client_config.me.object_id]
}

resource "azuread_service_principal" "github" {
  for_each  = local.github_subjects
  client_id = azuread_application.github[each.key].client_id
  owners    = [data.azurerm_client_config.me.object_id]
}

resource "azuread_application_federated_identity_credential" "github" {
  for_each       = local.github_subjects
  application_id = azuread_application.github[each.key].id
  display_name   = "github-${each.key}"
  issuer         = "https://token.actions.githubusercontent.com"
  audiences      = ["api://AzureADTokenExchange"]
  subject        = each.value
}

# plan: read every environment and its state (plans run with -lock=false, so reading is enough)
resource "azurerm_role_assignment" "plan_read_env" {
  for_each             = toset(var.environments)
  scope                = azurerm_resource_group.env[each.key].id
  role_definition_name = "Reader"
  principal_id         = azuread_service_principal.github["plan"].object_id
}

# Reader is not quite enough: to refresh a container app, Terraform also asks Azure for the app's
# secrets, and Reader may not. The apps have no secrets (they pull images with their identity),
# so this lets the plan read nothing new; without it every plan fails with a 403 once the app exists.
resource "azurerm_role_definition" "plan_app_secrets" {
  name        = "${var.name}-plan-list-container-app-secrets"
  scope       = "/subscriptions/${var.subscription_id}"
  description = "Lets the Terraform plan identity refresh container apps (list their secrets)."

  permissions {
    actions = ["Microsoft.App/containerApps/listSecrets/action"]
  }

  assignable_scopes = ["/subscriptions/${var.subscription_id}"]
}

resource "azurerm_role_assignment" "plan_app_secrets" {
  for_each           = toset(var.environments)
  scope              = azurerm_resource_group.env[each.key].id
  role_definition_id = azurerm_role_definition.plan_app_secrets.role_definition_resource_id
  principal_id       = azuread_service_principal.github["plan"].object_id
}

resource "azurerm_role_assignment" "plan_read_state" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azuread_service_principal.github["plan"].object_id
}

# build: push images
resource "azurerm_role_assignment" "build_push" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.github["build"].object_id
}

# staging / production: change only their own resource group, and write the state
resource "azurerm_role_assignment" "deploy_env" {
  for_each             = toset(var.environments)
  scope                = azurerm_resource_group.env[each.key].id
  role_definition_name = "Contributor"
  principal_id         = azuread_service_principal.github[each.key].object_id
}

resource "azurerm_role_assignment" "deploy_state" {
  for_each             = toset(var.environments)
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azuread_service_principal.github[each.key].object_id
}

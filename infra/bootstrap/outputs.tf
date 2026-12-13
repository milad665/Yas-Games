# Everything the pipeline needs, as GitHub variables (none of it is secret). github-setup.sh sets them.

output "github_variables" {
  description = "Repository-wide GitHub Actions variables."
  value = {
    AZURE_TENANT_ID         = data.azurerm_client_config.me.tenant_id
    AZURE_SUBSCRIPTION_ID   = var.subscription_id
    AZURE_PLAN_CLIENT_ID    = azuread_application.github["plan"].client_id
    AZURE_BUILD_CLIENT_ID   = azuread_application.github["build"].client_id
    ACR_NAME                = azurerm_container_registry.acr.name
    ACR_LOGIN_SERVER        = azurerm_container_registry.acr.login_server
    TFSTATE_RESOURCE_GROUP  = azurerm_resource_group.shared.name
    TFSTATE_STORAGE_ACCOUNT = azurerm_storage_account.tfstate.name
    TFSTATE_CONTAINER       = azurerm_storage_container.tfstate.name
  }
}

output "github_environment_variables" {
  description = "Per GitHub environment: the identity that deploys it."
  value = {
    for env in var.environments : env => {
      AZURE_DEPLOY_CLIENT_ID = azuread_application.github[env].client_id
    }
  }
}

output "app_identities" {
  description = "Per environment: the resource group and the identity its container app pulls images with."
  value = {
    for env in var.environments : env => {
      resource_group = azurerm_resource_group.env[env].name
      identity_name  = azurerm_user_assigned_identity.app[env].name
    }
  }
}

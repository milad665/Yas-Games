# One environment of Little Sparks on Azure Container Apps. The same code runs staging and
# production; env/<environment>.tfvars holds what differs and each has its own state file.
# The resource group and the app's pull identity come from infra/bootstrap.

terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
  }
  # filled in by `terraform init -backend-config=...` (see infra/README.md and the pipeline)
  backend "azurerm" {
    use_azuread_auth = true
  }
}

provider "azurerm" {
  # the GitHub identities may only touch their own resource group, so never register providers
  resource_provider_registrations = "none"
  storage_use_azuread             = true
  features {}
}

data "azurerm_resource_group" "env" {
  name = "rg-${var.name}-${var.environment}"
}

data "azurerm_user_assigned_identity" "app" {
  name                = "id-${var.name}-${var.environment}"
  resource_group_name = data.azurerm_resource_group.env.name
}

locals {
  # the resource group comes from infra/bootstrap; what this config creates is managed by infra/app
  tags = merge(data.azurerm_resource_group.env.tags, { environment = var.environment, managed_by = "terraform-app" })
  # before the pipeline has pushed anything, start with Microsoft's hello-world image (it also listens on 80)
  image         = var.image != "" ? var.image : "mcr.microsoft.com/k8se/quickstart:latest"
  from_registry = var.image != ""
}

resource "azurerm_log_analytics_workspace" "logs" {
  name                = "log-${var.name}-${var.environment}"
  resource_group_name = data.azurerm_resource_group.env.name
  location            = data.azurerm_resource_group.env.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = var.log_daily_quota_gb
  tags                = local.tags
}

resource "azurerm_container_app_environment" "env" {
  name                       = "cae-${var.name}-${var.environment}"
  resource_group_name        = data.azurerm_resource_group.env.name
  location                   = data.azurerm_resource_group.env.location
  log_analytics_workspace_id = azurerm_log_analytics_workspace.logs.id
  tags                       = local.tags
}

resource "azurerm_container_app" "site" {
  name                         = "ca-${var.name}-${var.environment}"
  resource_group_name          = data.azurerm_resource_group.env.name
  container_app_environment_id = azurerm_container_app_environment.env.id
  revision_mode                = "Single"
  tags                         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.app.id]
  }

  dynamic "registry" {
    for_each = local.from_registry ? [1] : []
    content {
      server   = var.acr_login_server
      identity = data.azurerm_user_assigned_identity.app.id
    }
  }

  ingress {
    external_enabled = true
    target_port      = 80
    transport        = "auto"
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    http_scale_rule {
      name                = "http"
      concurrent_requests = "50"
    }

    container {
      name   = "web"
      image  = local.image
      cpu    = var.cpu
      memory = var.memory

      dynamic "liveness_probe" {
        for_each = local.from_registry ? [1] : []
        content {
          transport = "HTTP"
          path      = "/healthz"
          port      = 80
        }
      }

      dynamic "readiness_probe" {
        for_each = local.from_registry ? [1] : []
        content {
          transport = "HTTP"
          path      = "/healthz"
          port      = 80
        }
      }
    }
  }
}

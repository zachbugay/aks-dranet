provider "azurerm" {
  resource_provider_registrations = "none"
  storage_use_azuread             = true
  use_oidc                        = true
  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
    key_vault {
      purge_soft_delete_on_destroy = true
    }
    log_analytics_workspace {
      permanently_delete_on_destroy = true
    }
  }
}

data "azurerm_subscription" "current" {}
data "azurerm_client_config" "current" {}
data "http" "current_ip" {
  url = "https://ipv4.icanhazip.com"
}

resource "random_string" "deployment" {
  length  = 4
  special = false
  upper   = false
}

locals {
  prefix             = "dra${random_string.deployment.result}"
  location           = var.location
  kubernetes_version = "1.35"
  root               = dirname(abspath(path.module))
}

resource "azurerm_resource_group" "demo" {
  name     = "rg-${local.prefix}-dranet"
  location = local.location
  tags = {
    demo       = "aks-dranet"
    demoPrefix = local.prefix
  }
}

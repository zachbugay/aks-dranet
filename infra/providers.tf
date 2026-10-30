terraform {
  required_version = ">= 1.7"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.12.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.13.0"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.6.3"
    }
    # kubectl = {
    #   source  = "alekc/kubectl"
    #   version = "~> 2.4.1"
    # }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.9.1"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9.1"
    }
  }
}

provider "azapi" {
  use_oidc = true
}

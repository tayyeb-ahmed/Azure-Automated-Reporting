terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 3.117, < 4.16"
      //version = ">= 3.11, < 3.49.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.3.2"
    }
    azapi = {
      source  = "azure/azapi"
      version = "1.14.0"
    }
  }
}
locals {
  default_tags = {
    created-by   = "terraform"
    environment  = var.env
    created-date = formatdate("YYYYMMDD", timestamp())
  }
}

# Creating the storage account. This is a barebones configuration for sandbox/testing environments.
# For Production, we would probably want to use a more advanced configuration, defining encryption, network rules, etc.
resource "azurerm_storage_account" "storage_account" {
  name                              = var.sa_name
  resource_group_name               = var.rg_name
  location                          = var.location
  account_tier                      = var.sa_tier
  account_replication_type          = var.sa_replication_type
  infrastructure_encryption_enabled = true
  https_traffic_only_enabled        = true
  public_network_access_enabled     = true
  tags                              = var.tags
  min_tls_version                   = var.min_tls_version

  blob_properties {
    delete_retention_policy {
      days = var.soft_delete_retention_days
    }
    versioning_enabled = true
  }
  network_rules {
    default_action = "Deny"
    ip_rules       = ["173.205.104.0/26", "69.7.228.128/26"]
    bypass         = ["AzureServices"]
  }

}

# Here we are creating the containers for the storage account.
# We are using azapi to create the containers because when using the azurerm provider, we run into
# issues with container creation due to network configuration. 

resource "azapi_resource" "containers" {
  for_each  = { for container in var.containers : container.name => container }
  type      = "Microsoft.Storage/storageAccounts/blobServices/containers@2023-01-01"
  name      = each.value.name
  parent_id = "${azurerm_storage_account.storage_account.id}/blobServices/default"
  body = {
    properties = {
      publicAccess = "None"
      metadata     = {}
    }
  }
}
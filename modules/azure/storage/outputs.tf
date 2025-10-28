output "storage_account_id" {
  description = "The ID of the storage account."
  value       = azurerm_storage_account.storage_account.id
}

output "storage_account_name" {
  description = "Name of the created storage account"
  value       = azurerm_storage_account.storage_account.name
}

output "container_names" {
  description = "Map of created container names"
  value = {
    for k, v in azapi_resource.containers : k => v.name
  }
}
output "base_config" {
  description = "base module output"
  value = {
    "rg_name" : azurerm_resource_group.rg.name,
    "resource_grp_id" : azurerm_resource_group.rg.id
  }
}

#===========================================================================
# Output variables to be used in compliance testing. Add/modify as necessery
#===========================================================================

output "rg_name" {
  description = "Resource group name output to be used for compliance testing"
  value       = azurerm_resource_group.rg.name
}
output "automation_account_id" {
  description = "The ID of the Automation Account"
  value       = azurerm_automation_account.automation_account.id
}

output "automation_account_name" {
  description = "The name of the Automation Account"
  value       = azurerm_automation_account.automation_account.name
}

output "automation_identity_id" {
  description = "The ID of the user-assigned managed identity"
  value       = azurerm_user_assigned_identity.automation_identity.id
}

output "automation_identity_principal_id" {
  description = "The Principal ID of the user-assigned managed identity"
  value       = azurerm_user_assigned_identity.automation_identity.principal_id
}

output "automation_identity_client_id" {
  description = "The Client ID of the user-assigned managed identity"
  value       = azurerm_user_assigned_identity.automation_identity.client_id
}

output "runbook_ids" {
  description = "Map of runbook names to their IDs"
  value = {
    for name, runbook in azurerm_automation_runbook.powershell_runbooks : name => runbook.id
  }
}

output "schedule_ids" {
  description = "Map of schedule names to their IDs"
  value = {
    for name, schedule in azurerm_automation_schedule.runbook_schedules : name => schedule.id
  }
}

output "scheduled_runbooks" {
  description = "List of runbook names that have schedules configured"
  value = [
    for name, schedule in azurerm_automation_schedule.runbook_schedules : name
  ]
}

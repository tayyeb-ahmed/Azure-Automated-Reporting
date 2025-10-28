locals {
  location        = var.location
  resource_group  = var.rg_name
  base_name       = var.base_name
  automation_name = var.automation_account_name
  runbooks        = var.runbooks
}

# Azure Automation Account
resource "azurerm_automation_account" "automation_account" {
  name                = local.automation_name
  location            = local.location
  resource_group_name = local.resource_group
  sku_name            = var.sku_name
  tags                = var.tags

  identity {
    type = "UserAssigned"
    identity_ids = [
      azurerm_user_assigned_identity.automation_identity.id
    ]
  }
}

# User-assigned managed identity for the Automation Account
resource "azurerm_user_assigned_identity" "automation_identity" {
  name                = "rpt-automation-runbook-identity-${var.env}"
  resource_group_name = local.resource_group
  location            = local.location
  tags                = var.tags
}

# PowerShell Runbooks
resource "azurerm_automation_runbook" "powershell_runbooks" {
  for_each = {
    for runbook in local.runbooks : runbook.name => runbook
  }

  name                    = each.value.name
  location                = local.location
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  log_verbose             = each.value.log_verbose
  log_progress            = each.value.log_progress
  description             = each.value.description
  runbook_type            = "PowerShell"
  content                 = file(each.value.content_file)
  tags                    = var.tags
}

# Create runbook-specific automation variables for each parameter
# This allows runbooks to read their specific configuration values
resource "azurerm_automation_variable_string" "runbook_parameters" {
  for_each = merge([
    for runbook in local.runbooks : {
      for param_key, param_value in coalesce(runbook.parameters, {}) :
      "${runbook.name}_${param_key}" => {
        runbook_name = runbook.name
        param_key    = param_key
        param_value  = tostring(param_value)
      }
    }
  ]...)

  name                    = "${each.value.runbook_name}_${each.value.param_key}"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = each.value.param_value
  encrypted               = false
  description             = "Parameter ${each.value.param_key} for runbook ${each.value.runbook_name}"
}

# Create individual automation variables for common parameters
# These will be used as defaults when runbooks are run manually from the console
resource "azurerm_automation_variable_string" "managed_identity_id" {
  name                    = "ManagedIdentityId"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = azurerm_user_assigned_identity.automation_identity.client_id
  encrypted               = false
  description             = "Managed Identity Client ID for runbooks"
}

resource "azurerm_automation_variable_string" "storage_account_name" {
  count                   = var.storage_account_name != null ? 1 : 0
  name                    = "StorageAccountName"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = var.storage_account_name
  encrypted               = false
  description             = "Storage account name for report storage"
}

resource "azurerm_automation_variable_string" "automation_account_name" {
  name                    = "AutomationAccountName"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = local.automation_name
  encrypted               = false
  description             = "Name of this automation account"
}

resource "azurerm_automation_variable_string" "resource_group_name" {
  name                    = "ResourceGroupName"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = local.resource_group
  encrypted               = false
  description             = "Resource group containing the automation account"
}

resource "azurerm_automation_variable_string" "automation_subscription_id" {
  count                   = var.automation_subscription_id != null ? 1 : 0
  name                    = "AutomationSubscriptionId"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  value                   = var.automation_subscription_id
  encrypted               = false
  description             = "Subscription ID where automation account resides"
}


# Role assignments for the automation identity
resource "azurerm_role_assignment" "automation_roles" {
  for_each = {
    for role in var.role_assignments : "${role.role_name}-${role.scope_id}" => role
  }

  scope                = each.value.scope_id
  role_definition_name = each.value.role_name
  principal_id         = azurerm_user_assigned_identity.automation_identity.principal_id
  description          = "Managed by Terraform - Role for Automation Account Identity"
}

# Automation Schedules for runbooks
resource "azurerm_automation_schedule" "runbook_schedules" {
  for_each = {
    for runbook in local.runbooks : runbook.name => runbook
    if runbook.schedule != null
  }

  name                    = "${each.value.name}-schedule"
  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  frequency               = each.value.schedule.frequency
  interval                = each.value.schedule.interval
  timezone                = coalesce(each.value.schedule.timezone, "UTC")
  start_time              = each.value.schedule.start_time != null ? each.value.schedule.start_time : timeadd(timestamp(), "5m")
  description             = coalesce(each.value.schedule.description, "Schedule for ${each.value.name}")

  # Optional expiry time
  expiry_time = each.value.schedule.expiry_time

  # Week days (for weekly schedules)
  week_days = each.value.schedule.week_days

  # Month days (for monthly schedules)
  month_days = each.value.schedule.month_days

  # Monthly occurrence (alternative to month_days)
  dynamic "monthly_occurrence" {
    for_each = each.value.schedule.monthly_occurrence != null ? [each.value.schedule.monthly_occurrence] : []
    content {
      day        = monthly_occurrence.value.day
      occurrence = monthly_occurrence.value.occurrence
    }
  }

  lifecycle {
    ignore_changes = [start_time]
  }
}

# Link schedules to runbooks
resource "azurerm_automation_job_schedule" "runbook_job_schedules" {
  for_each = {
    for runbook in local.runbooks : runbook.name => runbook
    if runbook.schedule != null
  }

  resource_group_name     = local.resource_group
  automation_account_name = azurerm_automation_account.automation_account.name
  schedule_name           = azurerm_automation_schedule.runbook_schedules[each.key].name
  runbook_name            = azurerm_automation_runbook.powershell_runbooks[each.key].name

  # Pass runbook parameters to the scheduled job
  # Convert all parameter keys to lowercase due to Azure bug: https://github.com/Azure/azure-sdk-for-go/issues/4780
  parameters = each.value.parameters != null ? {
    for key, value in each.value.parameters : lower(key) => value
  } : {}

  depends_on = [
    azurerm_automation_runbook.powershell_runbooks,
    azurerm_automation_schedule.runbook_schedules
  ]
}

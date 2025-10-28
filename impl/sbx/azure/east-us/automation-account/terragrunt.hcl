# ---------------------------------------------------------------------------------------------------------------------
# TERRAGRUNT CONFIGURATION
# This is the configuration for Terragrunt, a thin wrapper for Terraform that helps keep your code DRY and
# maintainable: https://github.com/gruntwork-io/terragrunt
# ---------------------------------------------------------------------------------------------------------------------

# ---------------------------------------------------------------------------------------------------------------------
# Include configurations that are common used across multiple environments.
# ---------------------------------------------------------------------------------------------------------------------

# Include the root `terragrunt.hcl` configuration. The root configuration contains settings that are common across all
# components and environments, such as how to configure remote state.
include "root" {
  path = find_in_parent_folders()
}

# Include the envcommon configuration for the component. The envcommon configuration contains settings that are common
# for the component across all environments.
include "envcommon" {
  path   = "${dirname(find_in_parent_folders())}/_common/automation-account.hcl"
  expose = true
}

dependencies {
  paths = ["../base"]
}

locals {
  # Automatically load environment-level variables
  # ------------------------------------------------------
  environment_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  env              = local.environment_vars.locals.environment
  subscription_id  = local.environment_vars.locals.subscription_id
  rg_name          = local.environment_vars.locals.rg_name

  # PowerShell Runbook directory - we'll use this later for adding actual runbooks
  ps_runbooks_dir = "${get_repo_root()}/runbooks"

  # Environment-specific configuration values
  storage_account_name    = "azautomatedreportssbx"
  automation_account_name = "aa-rpt-automation-sbx"

  # Management group IDs for permissions
  management_group_ids = [
    "input-mg-name",
  ]
}

# Dependencies


dependency "base" {
  config_path = "../base"
  mock_outputs = {
    base_config = {
      rg_name           = local.rg_name
      resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg"
    }
  }
  mock_outputs_merge_strategy_with_state  = "shallow"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "state"]
}


dependency "storage" {
  config_path = "../storage"
  mock_outputs = {
    storage_account_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.Storage/storageAccounts/mockstorageaccount"
    storage_account_name = "mockstorageaccount"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "state"]
  mock_outputs_merge_strategy_with_state  = "shallow"
}

# ---------------------------------------------------------------------------------------------------------------------
# Override parameters for this environment
# ---------------------------------------------------------------------------------------------------------------------

# These inputs get merged with the common inputs from the root and the envcommon terragrunt.hcl

inputs = {
  # Use the local rg_name as fallback if base is not applied yet
  rg_name = local.rg_name

  # Environment-specific values for automation variables (shared across all runbooks)
  storage_account_name       = local.storage_account_name
  automation_subscription_id = local.subscription_id


  # Add runbooks for automated reports
  runbooks = [
    {
      name         = "Get-PostgreSQLServerAdmins"
      description  = "Retrieves all flexible PostgreSQL servers and their EntraID administrators"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-PostgreSQLServerAdmins.ps1"
      parameters = {
        # No runbook-specific parameters for this runbook
      }
      # Schedule: Run quarterly on the 1st at 9:00 AM Eastern Time
      schedule = {
        frequency   = "Month"
        interval    = 3
        start_time  = "2025-11-01T13:00:00Z" # 9:00 AM ET = 13:00 UTC (14:00 UTC in winter)
        timezone    = "America/New_York"
        month_days  = [1]
        description = "Quarterly PostgreSQL Server Admins report on the 1st at 9:00 AM ET"
      }
    },
    {
      name         = "Get-AppRegistrationExpiringSecrets"
      description  = "Retrieves all app registrations with secrets expiring within 60 days or already expired"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-AppRegistrationExpiringSecrets.ps1"
      parameters = {
      }
      # Schedule: Run daily at 9:00 AM Eastern Time
      schedule = {
        frequency   = "Day"
        interval    = 1
        start_time  = "2025-11-01T13:00:00Z" # 9:00 AM ET = 13:00 UTC (14:00 UTC in winter)
        timezone    = "America/New_York"
        description = "Daily App Registration w/ Expiring Secrets report at 9:00 AM ET"
      }
    },
    {
      name         = "Get-PublicIPAddresses"
      description  = "Retrieves all public IP addresses across subscriptions and sends individual emails to owners"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-PublicIPAddresses.ps1"
      parameters = {
        Recipients   = "testrecipient@test.com"
        CcRecipients = "testrecipient@test.com"
      }
      # Schedule: Run monthly on the 1st at 9:00 AM Eastern Time
      schedule = {
        frequency   = "Month"
        interval    = 1
        start_time  = "2025-11-01T13:00:00Z" # 9:00 AM ET = 13:00 UTC (14:00 UTC in winter)
        timezone    = "America/New_York"
        month_days  = [1]
        description = "Monthly Public IP report on the 1st at 9:00 AM ET"
      }
    },
    {
      name         = "Get-KeyVaultAccessPolicies"
      description  = "Retrieves all Key Vaults using access policies and sends individual emails to owners"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-KeyVaultAccessPolicies.ps1"
      parameters = {
      }
      # Schedule: Run quarterly on the 1st at 9:00 AM Eastern Time
      schedule = {
        frequency   = "Month"
        interval    = 3
        start_time  = "2025-11-01T13:00:00Z" # 9:00 AM ET = 13:00 UTC (14:00 UTC in winter)
        timezone    = "America/New_York"
        month_days  = [1]
        description = "Quarterly Key Vaults with Access Policies report on the 1st at 9:00 AM ET"
      }
    },
    {
      name         = "Get-AllVirtualMachines"
      description  = "Retrieves all Virtual Machines across subscriptions, including VM Scale Set instances and Azure Arc machines"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Get-AllVirtualMachines.ps1"
      parameters = {
        Recipients   = "testrecipient@test.com"
        CcRecipients = "testrecipient@test.com"
      }
      # Schedule: Run monthly on the 1st at 9:00 AM Eastern Time
      schedule = {
        frequency   = "Month"
        interval    = 1
        start_time  = "2025-11-01T13:00:00Z" # 9:00 AM ET = 13:00 UTC (14:00 UTC in winter)
        timezone    = "America/New_York"
        month_days  = [1]
        description = "Monthly Virtual Machines report on the 1st at 9:00 AM ET"
      }
    },
    {
      name         = "Send-UniversalReportEmail"
      description  = "Universal email sender runbook that can be called by other runbooks with parameters"
      log_verbose  = true
      log_progress = true
      content_file = "${local.ps_runbooks_dir}/Send-UniversalReportEmail.ps1"
      parameters = {
        # No runbook-specific parameters - all passed dynamically when called
      }
    }
  ]

  # Role assignments for the automation account identity
  ## Use the management role assignment if you have management groups, otherwise use the subscription assignment
  role_assignments = concat(
    [
      for mg_id in local.management_group_ids : {
        role_name = "Reader"
        scope_id  = "/providers/Microsoft.Management/managementGroups/${mg_id}"
      }
    ],
    # Specific subscription permissions
    [{
      role_name = "Reader"
      scope_id  = "/subscriptions/your-subscription-id-here"
    }],
    # Storage access for the automation account identity to save reports
    [{
      role_name = "Storage Blob Data Contributor"
      scope_id  = dependency.storage.outputs.storage_account_id
    }]
  )
}

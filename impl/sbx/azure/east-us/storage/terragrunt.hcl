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
  path   = "${dirname(find_in_parent_folders())}/_common/storage.hcl"
  expose = true
}
dependencies {
  paths = ["../base"]
}
locals {
  environment_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))
  env              = local.environment_vars.locals.environment
  subscription_id  = local.environment_vars.locals.subscription_id
  rg_name          = local.environment_vars.locals.rg_name

}


dependency "base" {
  config_path = "../base"
  mock_outputs = {
    base_config = {
      rg_name           = local.rg_name
      resource_grp_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg"
    }
  }
  mock_outputs_merge_strategy_with_state  = "shallow"
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan", "import", "state"]
}

# ---------------------------------------------------------------------------------------------------------------------
# Override parameters for this environment
# ---------------------------------------------------------------------------------------------------------------------

# These inputs get merged with the common inputs from the root and the envcommon terragrunt.hcl.
# Here we are defining the configuration for the storage account for this environment.
inputs = {

  # -----------------------------------------------------------
  # Storage Account Input Parameters
  # -----------------------------------------------------------
  sa_kind                    = "StorageV2"
  sa_tier                    = "Standard"
  sa_name                    = "azautomatedreportssbx"
  location                   = "eastus"
  container_required         = false
  container_type             = "blob"
  min_tls_version            = "TLS1_2"
  sa_replication_type        = "LRS"
  soft_delete_retention_days = "7"
  containers = [
    { name = "public-ips" },
    { name = "keyvault-access-policies" },
    { name = "postgresql-admins" },
    { name = "app-registration-secrets" }
  ]
}

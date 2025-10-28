# ---------------------------------------------------------------------------------------------------------------------
# COMMON TERRAGRUNT CONFIGURATION
# This is the common component configuration for automation-account. The common variables for each environment to
# deploy automation-account are defined here. This configuration will be merged into the environment configuration
# via an include block.
# ---------------------------------------------------------------------------------------------------------------------

# Terragrunt will copy the Terraform configurations specified by the source parameter, along with any files in the
# working directory, into a temporary folder, and execute your Terraform commands in that folder. If any environment
# needs to deploy a different module version, it should redefine this block with a different ref to override the
# deployed version.
terraform {
  source = "${get_path_to_repo_root()}/modules/azure/automation-account"
}

# ---------------------------------------------------------------------------------------------------------------------
# Locals are named constants that are reusable within the configuration.
# ---------------------------------------------------------------------------------------------------------------------
locals {
  # Automatically load environment-level variables
  # ------------------------------------------------------
  region_vars      = read_terragrunt_config(find_in_parent_folders("region.hcl"))
  environment_vars = read_terragrunt_config(find_in_parent_folders("env.hcl"))

  # Extract out common variables for reuse
  # ------------------------------------------------------
  env         = local.environment_vars.locals.environment
  application = local.environment_vars.locals.application
  region      = local.region_vars.locals.region
  tags        = local.environment_vars.locals.tags
  rg_name     = local.environment_vars.locals.rg_name
  base_name   = "rpt-automation-${local.env}"
}

# ---------------------------------------------------------------------------------------------------------------------
# MODULE PARAMETERS
# These are the variables we have to pass in to use the module. This defines the parameters that are common across all
# environments.
# ---------------------------------------------------------------------------------------------------------------------
inputs = {
  rg_name                 = local.rg_name
  env                     = local.env
  base_name               = local.base_name
  location                = local.region
  automation_account_name = "aa-${local.base_name}"
  sku_name                = "Basic"

  # Runbooks to be defined in the environment-specific terragrunt.hcl
  runbooks = []

  # Role assignments to be defined in the environment-specific terragrunt.hcl
  role_assignments = []

  tags = local.tags
}

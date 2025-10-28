# Set common variables for the environment. This is automatically pulled in in the root terragrunt.hcl configuration to
# feed forward to the child modules.
locals {

  #----------------------------------------------------------
  # ASSEMBLE THE NAMES OF THINGS
  #----------------------------------------------------------

  application_name                       = "az-automated-reporting"
  environment                            = "prd"
  rev                                    = "00"
  application                            = "az-automated-reporting"
  subscription_id                        = "prd-subscription-id"
  tenant_id                              = "tenant"
  deployment_storage_resource_group_name = "rg-az-automated-reporting-prd"
  deployment_storage_account_name        = "azautomatedreportingprd"
  deployment_storage_container_name      = "az-automated-reporting-tfstate"
  git_branch_tmp                         = run_cmd("git", "rev-parse", "--abbrev-ref", "HEAD")
  git_branch                             = local.git_branch_tmp == "HEAD" ? get_env("BRANCH_NAME") : local.git_branch_tmp
  base_name                              = "az-automated-reporting-${local.environment}"
  rg_name                                = "rg-${local.base_name}"

  # Tagging
  
  tags = {
    application      = "az-automated-reporting"
    created-by       = "terraform"
    environment      = local.environment
  }
}

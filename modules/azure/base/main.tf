locals {
  default_tags = {
    created-by   = "terraform"
    environment  = var.env
    created-date = formatdate("YYYYMMDD", timestamp())
  }
  all_tags   = merge(local.default_tags, var.tags == {} ? null : var.tags)
  rg_name    = var.rg_name
  location   = var.location
  git_branch = var.git_branch
}

#-----------------------------------------------------
# Create RG
#-----------------------------------------------------

resource "azurerm_resource_group" "rg" {
  name     = local.rg_name
  location = local.location
  tags     = local.all_tags
  lifecycle {
    ignore_changes = [tags["created-date"]]
  }
}
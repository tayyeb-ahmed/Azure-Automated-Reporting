variable "location" {
  description = "The location of the vnet to create."
  type        = string
  nullable    = false
}

variable "env" {
  description = "The environment name/identifier for what is being provisioned."
  type        = string
}

variable "rg_name" {
  description = "The Name of the Resource Group"
  type        = string
}

variable "tags" {
  description = "A mapping of tags which should be assigned to all resources"
  type        = map(any)
}

variable "git_branch" {
  description = "Git branch name. This is used to generate a random string for resource group name."
  type        = string
  nullable    = false
}

variable "use_for_each" {
  type    = bool
  default = true
}
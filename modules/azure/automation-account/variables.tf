variable "env" {
  description = "The environment name/identifier for what is being provisioned."
  type        = string
}

variable "tags" {
  description = "A mapping of tags which should be assigned to all resources"
  type        = map(any)
}

variable "rg_name" {
  type        = string
  description = "The name of the Azure Resource Group."
}

variable "location" {
  description = "The location of the workspace to create."
  type        = string
  nullable    = false
}

variable "base_name" {
  type        = string
  description = "Base name to be used for resource naming"
}

variable "automation_account_name" {
  type        = string
  description = "The name of the Azure Automation Account."
}

variable "sku_name" {
  type        = string
  description = "The SKU of the Automation Account. Possible values are Basic and Free."
  default     = "Basic"
}

variable "runbooks" {
  description = "List of PowerShell runbooks to create"
  type = list(object({
    name         = string
    description  = string
    log_verbose  = bool
    log_progress = bool
    content_file = string
    parameters   = optional(map(string))
    schedule = optional(object({
      frequency   = string           # Possible values: OneTime, Day, Hour, Week, Month
      interval    = optional(number) # Required for Day, Hour, Week, Month (e.g., 1 = every day, 2 = every 2 days)
      start_time  = optional(string) # ISO 8601 format (e.g., "2025-01-01T09:00:00Z"). Defaults to 5 minutes from now if not specified
      expiry_time = optional(string) # ISO 8601 format (e.g., "2026-01-01T09:00:00Z"). Optional
      description = optional(string)
      timezone    = optional(string)         # Timezone (e.g., "America/New_York", "UTC"). Defaults to "UTC"
      week_days   = optional(list(string))   # Required for Week frequency (e.g., ["Monday", "Wednesday", "Friday"])
      month_days  = optional(list(number))   # Required for Month frequency (e.g., [1, 15] for 1st and 15th)
      monthly_occurrence = optional(object({ # Alternative to month_days for Month frequency
        day        = string                  # Day of week (e.g., "Monday")
        occurrence = number                  # Which occurrence (1-5, or -1 for last)
      }))
    }))
  }))
  default = []
}

variable "role_assignments" {
  description = "List of role assignments for the automation identity"
  type = list(object({
    role_name = string
    scope_id  = string
  }))
  default = []
}

variable "storage_account_name" {
  description = "Storage account name for report storage (optional, used to create automation variable)"
  type        = string
  default     = null
}

variable "automation_subscription_id" {
  type        = string
  description = "Subscription ID where the automation account resides"
  default     = null
}

variable "recipients" {
  type        = string
  description = "Comma-separated list of email recipients for reports"
  default     = null
}

variable "cc_recipients" {
  type        = string
  description = "Comma-separated list of CC email recipients for reports"
  default     = null
}

variable "env" {
  description = "The environment name/identifier for what is being provisioned."
  type        = string
}
variable "tags" {
  description = "A mapping of tags which should be assigned to all resources"
  type        = map(any)
}

variable "sa_name" {
  description = "Name of the storage account"
  type        = string
}

variable "rg_name" {
  type        = string
  description = "The name of the Resource Group."
}

variable "location" {
  type        = string
  description = "The Azure Region of the resources."
}

variable "sa_tier" {
  type        = string
  description = "The tier of the storage account."
  default     = "Standard"
}

variable "min_tls_version" {
  type        = string
  description = "The minimum TLS version for the storage account."
  default     = "TLS1_2"
}

variable "sa_kind" {
  type        = string
  description = "The kind of the storage account."
  default     = "StorageV2"
}

variable "sa_replication_type" {
  type        = string
  description = "The replication type of the storage account."
  default     = "LRS"
}

variable "soft_delete_retention_days" {
  description = "Number of days to retain deleted blobs"
  type        = number
  default     = 7
}

variable "containers" {
  description = "List of storage containers to create"
  type = list(object({
    name = string
  }))
  default = []
}
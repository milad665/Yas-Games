variable "subscription_id" {
  description = "The Azure subscription everything goes into (Azure subscription 1)."
  type        = string
}

variable "github_repo" {
  description = "owner/name of the GitHub repository whose workflows may deploy."
  type        = string
  default     = "milad665/Yas-Games"
}

variable "name" {
  description = "Short name used in every resource name."
  type        = string
  default     = "littlesparks"
  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.name))
    error_message = "3 to 12 lower-case letters or digits (it ends up in storage and registry names)."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "germanywestcentral" # West Europe refuses new resources for this subscription
}

variable "environments" {
  description = "The environments; each gets a resource group, an app identity and a GitHub identity."
  type        = list(string)
  default     = ["staging", "production"]
  validation {
    condition     = toset(var.environments) == toset(["staging", "production"])
    error_message = "The pipeline expects exactly staging and production."
  }
}

variable "subscription_id" {
  description = "The Azure subscription everything goes into (Azure subscription 1)."
  type        = string
}

variable "github_subject_prefix" {
  description = <<-EOT
    How GitHub names this repository in its OIDC tokens. The repository uses immutable subjects,
    which include the owner and repository IDs (so a renamed or re-created repository can't take
    over the identities). Look it up with:
      gh api repos/milad665/Yas-Games/actions/oidc/customization/sub --jq .sub_claim_prefix
  EOT
  type        = string
  default     = "repo:milad665@6799112/Yas-Games@1422462718"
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

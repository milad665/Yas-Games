variable "environment" {
  description = "staging or production."
  type        = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "staging or production."
  }
}

variable "name" {
  description = "The short name used by infra/bootstrap."
  type        = string
  default     = "littlesparks"
}

variable "acr_login_server" {
  description = "The registry the image comes from (ACR_LOGIN_SERVER from infra/bootstrap)."
  type        = string
}

variable "image" {
  description = "Full image reference to run, e.g. <registry>/little-sparks:sha-<commit>. Empty: a placeholder image."
  type        = string
  default     = ""
}

variable "min_replicas" {
  description = "0 lets the app sleep when nobody visits (the first visit then takes a few seconds)."
  type        = number
}

variable "max_replicas" {
  type    = number
  default = 3
}

variable "cpu" {
  type    = number
  default = 0.25
}

variable "memory" {
  type    = string
  default = "0.5Gi"
}

variable "log_daily_quota_gb" {
  description = "A cap on log ingestion so a runaway log never runs up the bill."
  type        = number
  default     = 0.5
}

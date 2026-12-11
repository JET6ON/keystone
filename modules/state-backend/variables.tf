variable "bucket_name" {
  description = "Globally unique name for the Terraform state bucket."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket_name))
    error_message = "Must be a valid S3 bucket name: 3-63 chars, lowercase letters, digits, dots, hyphens."
  }
}

variable "noncurrent_version_expiration_days" {
  description = "Days to keep old state versions before deleting them."
  type        = number
  default     = 90
}

variable "github_repo" {
  description = "GitHub repository allowed to assume the roles, as owner/name."
  type        = string
  default     = "JET6ON/keystone"
}

variable "apply_branch" {
  description = "Only this branch may assume the apply role."
  type        = string
  default     = "main"
}

variable "state_bucket_arn" {
  description = "ARN of the Terraform state bucket (from state-backend)."
  type        = string
}

variable "state_kms_key_arn" {
  description = "ARN of the KMS key encrypting state (from state-backend)."
  type        = string
}

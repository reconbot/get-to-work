variable "create_github_oidc_provider" {
  description = "Set to false when the account already has the GitHub Actions OIDC provider."
  type        = bool
  default     = true
}

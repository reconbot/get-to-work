variable "client_key_ids" {
  description = "One client key is generated per ID, and every listed key is accepted. To rotate: add an ID, ship an app release with its key, then remove the old ID."
  type        = set(string)
  default     = ["2026-12"]

  validation {
    condition     = length(var.client_key_ids) > 0
    error_message = "With no client key, every request is refused."
  }
}

output "mirror_host" {
  description = "Repository variable MIRROR_HOST."
  value       = aws_cloudfront_distribution.mirror.domain_name
}

output "client_keys" {
  description = "Repository secret MIRROR_CLIENT_KEY is the newest of these."
  value       = { for id, key in random_password.client_key : id => key.result }
  sensitive   = true
}

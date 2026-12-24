# Each output is a GitHub Actions repository variable of the same name (docs/mirror-setup.md).

output "TF_STATE_BUCKET" {
  value = aws_s3_bucket.state.id
}

output "AWS_PLAN_ROLE_ARN" {
  value = aws_iam_role.ci["plan"].arn
}

output "AWS_APPLY_ROLE_ARN" {
  value = aws_iam_role.ci["apply"].arn
}

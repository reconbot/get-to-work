data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # infra/bootstrap grants CI access to this name.
  bucket = "gettowork-mirror-${local.account_id}"
}

resource "aws_s3_bucket" "mirror" {
  bucket = local.bucket
  # Everything in it is a copy the Lambdas can fetch again.
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "mirror" {
  bucket                  = aws_s3_bucket.mirror.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "aws_iam_policy_document" "bucket" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.mirror.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.mirror.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "mirror" {
  bucket     = aws_s3_bucket.mirror.id
  policy     = data.aws_iam_policy_document.bucket.json
  depends_on = [aws_s3_bucket_public_access_block.mirror]
}

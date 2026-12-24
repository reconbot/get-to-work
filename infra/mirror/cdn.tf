resource "random_password" "client_key" {
  for_each = var.client_key_ids
  length   = 40
  special  = false
}

resource "aws_cloudfront_function" "client_key" {
  name    = "gettowork-client-key"
  runtime = "cloudfront-js-2.0"
  publish = true
  code = templatefile("${path.module}/client-key.js.tftpl", {
    client_keys = [for id in sort(var.client_key_ids) : random_password.client_key[id].result]
  })
}

resource "aws_cloudfront_origin_access_control" "mirror" {
  name                              = "gettowork-mirror"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# AWS-managed CachingOptimized: honors the Cache-Control each Lambda sets.
data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_cloudfront_distribution" "mirror" {
  comment         = "get-to-work mirror of the MTA Metro-North feeds"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"

  origin {
    origin_id                = "mirror"
    domain_name              = aws_s3_bucket.mirror.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.mirror.id
  }

  default_cache_behavior {
    target_origin_id       = "mirror"
    viewer_protocol_policy = "https-only"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.client_key.arn
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

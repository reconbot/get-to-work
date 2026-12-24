locals {
  boundary_arn = "arn:aws:iam::${local.account_id}:policy/gettowork-boundary"

  lambdas = {
    realtime = {
      feed_url = "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/mnr%2Fgtfs-mnr"
      schedule = "rate(1 minute)"
      # Under a minute, so an old run can't overwrite a newer run's copy.
      timeout = 55
      memory  = 128
    }
    static = {
      feed_url = "https://rrgtfsfeeds.s3.amazonaws.com/gtfsmnr.zip"
      # The MTA publishes after 07:30, and has been seen to again in the evening.
      schedule = "cron(45 1,7,13,19 * * ? *)"
      timeout  = 55
      memory   = 256
    }
  }
}

data "archive_file" "lambda" {
  for_each    = local.lambdas
  type        = "zip"
  source_file = "${path.module}/../lambdas/dist/${each.key}/index.mjs"
  output_path = "${path.module}/.terraform/${each.key}.zip"
}

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.lambdas
  name              = "/aws/lambda/gettowork-mirror-${each.key}"
  retention_in_days = 14
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name                 = "gettowork-mirror-lambda"
  assume_role_policy   = data.aws_iam_policy_document.lambda_trust.json
  permissions_boundary = local.boundary_arn
}

data "aws_iam_policy_document" "lambda" {
  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.mirror.arn}/*"]
  }

  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [for group in aws_cloudwatch_log_group.lambda : "${group.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "mirror"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

resource "aws_lambda_function" "mirror" {
  for_each         = local.lambdas
  function_name    = "gettowork-mirror-${each.key}"
  role             = aws_iam_role.lambda.arn
  runtime          = "nodejs24.x"
  architectures    = ["arm64"]
  handler          = "index.handler"
  filename         = data.archive_file.lambda[each.key].output_path
  source_code_hash = data.archive_file.lambda[each.key].output_base64sha256
  timeout          = each.value.timeout
  memory_size      = each.value.memory

  environment {
    variables = {
      BUCKET   = aws_s3_bucket.mirror.id
      FEED_URL = each.value.feed_url
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda, aws_iam_role_policy.lambda]
}

# The next scheduled run is the retry; a late one could overwrite a newer copy.
resource "aws_lambda_function_event_invoke_config" "mirror" {
  for_each                     = local.lambdas
  function_name                = aws_lambda_function.mirror[each.key].function_name
  maximum_retry_attempts       = 0
  maximum_event_age_in_seconds = 60
}

data "aws_iam_policy_document" "scheduler_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  name                 = "gettowork-mirror-scheduler"
  assume_role_policy   = data.aws_iam_policy_document.scheduler_trust.json
  permissions_boundary = local.boundary_arn
}

data "aws_iam_policy_document" "scheduler" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [for lambda in aws_lambda_function.mirror : lambda.arn]
  }
}

resource "aws_iam_role_policy" "scheduler" {
  name   = "invoke"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler.json
}

resource "aws_scheduler_schedule" "mirror" {
  for_each                     = local.lambdas
  name                         = "gettowork-mirror-${each.key}"
  schedule_expression          = each.value.schedule
  schedule_expression_timezone = "America/New_York"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.mirror[each.key].arn
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = 0
      maximum_event_age_in_seconds = 60
    }
  }

  depends_on = [aws_iam_role_policy.scheduler]
}

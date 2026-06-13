resource "aws_secretsmanager_secret" "rds_credentials" {
  name                    = "${var.cluster_name}/rds-credentials"
  recovery_window_in_days = 7

  tags = {
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_secretsmanager_secret_version" "rds_credentials" {
  secret_id = aws_secretsmanager_secret.rds_credentials.id

  secret_string = jsonencode({
    host     = var.aurora_writer_endpoint
    port     = 5432
    dbname   = var.database_name
    username = var.database_username
    password = var.database_password
  })

  lifecycle {
    ignore_changes = [secret_string]  # rotation will update this
  }
}

# Automatic rotation using AWS-managed Lambda rotator
resource "aws_secretsmanager_secret_rotation" "rds_credentials" {
  secret_id           = aws_secretsmanager_secret.rds_credentials.id
  rotate_immediately  = false

  rotation_rules {
    automatically_after_days = 30
    duration                 = "2h"
  }

  rotation_lambda_arn = aws_lambda_function.rds_rotator.arn
}

# Use the AWS-provided SecretsManager rotation Lambda
data "aws_lambda_function" "rotation_lambda_template" {
  function_name = "SecretsManagerRDSPostgreSQLRotationSingleUser"
}

resource "aws_lambda_function" "rds_rotator" {
  function_name = "${var.cluster_name}-rds-rotator"
  role          = aws_iam_role.lambda_rotation.arn
  handler       = "lambda_function.lambda_handler"
  runtime       = "python3.12"
  timeout       = 30

  environment {
    variables = {
      SECRETS_MANAGER_ENDPOINT = "https://secretsmanager.${var.aws_region}.amazonaws.com"
    }
  }

  # Reference the pre-packaged AWS rotation Lambda layer
  layers = ["arn:aws:lambda:${var.aws_region}:580247275435:layer:LambdaInsightsExtension:38"]

  filename         = data.archive_file.rotation_lambda.output_path
  source_code_hash = data.archive_file.rotation_lambda.output_base64sha256
}

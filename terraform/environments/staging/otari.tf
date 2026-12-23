# Otari's own database password on the shared staging Aurora cluster. The otari chart's set-up job makes the login and
# database with it, so nobody handles it. Letters and digits only.
locals {
  otari_database_secret_name = "${var.env}/${var.org}/otari/database"
}

resource "random_password" "otari_db" {
  length  = 40
  special = false
}

resource "aws_secretsmanager_secret" "otari_db" {
  name                    = local.otari_database_secret_name
  description             = "Terraform-generated password of Otari's own database login (${var.env})"
  recovery_window_in_days = 0

  tags = {
    Name        = "${var.env}-${var.org}-otari-database"
    Environment = var.env
  }
}

resource "aws_secretsmanager_secret_version" "otari_db" {
  secret_id     = aws_secretsmanager_secret.otari_db.id
  secret_string = jsonencode({ password = random_password.otari_db.result })
}

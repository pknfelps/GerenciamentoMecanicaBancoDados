locals {
  application_users = { api = "mecanica_api", auth = "mecanica_auth" }
  service_databases = {
    for service in ["atendimento", "os", "catalogo-estoque"] :
    service => "mecanica_${replace(service, "-", "_")}"
  }
  service_credentials = merge(
    { for service, db in local.service_databases : service => { database = db, username = "${db}_app" } },
    { for service, db in local.service_databases : "${service}-init" => { database = db, username = "${db}_init" } }
  )
  database_credentials = merge(
    {
      api  = { database = aws_db_instance.database.db_name, username = local.application_users.api }
      auth = { database = local.identity_database_name, username = local.application_users.auth }
    },
    local.service_credentials
  )
}

resource "aws_secretsmanager_secret" "application" {
  for_each                = local.database_credentials
  name                    = "/mecanica/${var.environment}/database/${each.key}"
  recovery_window_in_days = 0
}

ephemeral "random_password" "application" {
  for_each    = local.database_credentials
  length      = 40
  special     = false
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
}

resource "aws_secretsmanager_secret_version" "application" {
  for_each                 = local.database_credentials
  secret_id                = aws_secretsmanager_secret.application[each.key].id
  secret_string_wo_version = 1
  # A revisao fixa preserva a versao existente e evita rotacao em cada execucao.
  secret_string_wo = jsonencode({
    engine   = "postgres"
    host     = aws_db_instance.database.address
    port     = aws_db_instance.database.port
    dbname   = each.value.database
    username = each.value.username
    password = ephemeral.random_password.application[each.key].result
  })
}

ephemeral "aws_secretsmanager_secret_version" "application" {
  for_each      = local.database_credentials
  secret_id     = aws_secretsmanager_secret.application[each.key].arn
  version_stage = "AWSCURRENT"
  # Lê a senha persistida, inclusive depois de criar o secret em ambiente novo.
  depends_on = [aws_secretsmanager_secret_version.application]
}

ephemeral "aws_secretsmanager_secret_version" "admin" {
  secret_id     = aws_db_instance.database.master_user_secret[0].secret_arn
  version_stage = "AWSCURRENT"
}

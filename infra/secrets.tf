# Credenciales de la base en Secrets Manager (nada en el código ni en Git)
resource "aws_secretsmanager_secret" "db" {
  name                    = "${local.name}/db"
  description             = "Credenciales PostgreSQL de Chaparral"
  recovery_window_in_days = 0 # borrado inmediato: permite recrear con el mismo nombre tras destroy
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({
    username = aws_db_instance.main.username
    password = random_password.db.result
    host     = aws_db_instance.main.address
    port     = tostring(aws_db_instance.main.port)
    dbname   = aws_db_instance.main.db_name
  })
}

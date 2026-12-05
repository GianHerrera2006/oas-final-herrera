# Límite mensual de referencia para evitar dejar recursos de la práctica activos.
# AWS Budgets puede generar cargos mínimos por sus propias notificaciones; mantener
# activa la alerta de facturación en la cuenta además de esta alerta del proyecto.
resource "aws_budgets_budget" "ap10_monthly" {
  name         = "${local.name}-ap10-mensual"
  budget_type  = "COST"
  limit_amount = "10"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}

# ---------- SNS ----------
resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alertas"
}

resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Tema de eventos de negocio (reserva confirmada/cancelada): comunicación asíncrona (bonus)
resource "aws_sns_topic" "events" {
  name = "${local.name}-eventos-reservas"
}

resource "aws_sns_topic_subscription" "events_email" {
  topic_arn = aws_sns_topic.events.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---------- Alarmas de CloudWatch ----------
resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name          = "${local.name}-rds-cpu-alta"
  alarm_description   = "CPU de RDS por encima del umbral"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  dimensions          = { DBInstanceIdentifier = aws_db_instance.main.identifier }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 2
  threshold           = var.rds_cpu_threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "rds_memory" {
  alarm_name          = "${local.name}-rds-memoria-baja"
  alarm_description   = "Memoria libre de RDS menor a 100 MB"
  namespace           = "AWS/RDS"
  metric_name         = "FreeableMemory"
  dimensions          = { DBInstanceIdentifier = aws_db_instance.main.identifier }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 3
  threshold           = 100 * 1024 * 1024
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# El ALB lo crea el Ingress (nombre fijo "chaparral-alb"), por eso esta alarma existe solo en la fase 2
data "aws_lb" "alb" {
  count = local.has_alb ? 1 : 0
  name  = "${local.name}-alb"
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  count               = local.has_alb ? 1 : 0
  alarm_name          = "${local.name}-alb-errores-5xx"
  alarm_description   = "El ALB devuelve errores 5XX"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  dimensions          = { LoadBalancer = data.aws_lb.alb[0].arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

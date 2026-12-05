output "region" { value = var.region }
output "cluster_name" { value = module.eks.cluster_name }
output "ecr_registry" { value = "${data.aws_caller_identity.me.account_id}.dkr.ecr.${var.region}.amazonaws.com" }
output "ecr_repositories" { value = { for k, r in aws_ecr_repository.svc : k => r.repository_url } }
output "frontend_bucket" { value = aws_s3_bucket.frontend.id }
output "cloudfront_domain" { value = aws_cloudfront_distribution.cdn.domain_name }
output "cloudfront_id" { value = aws_cloudfront_distribution.cdn.id }
output "rds_endpoint" { value = aws_db_instance.main.address }
output "db_secret_name" { value = aws_secretsmanager_secret.db.name }
output "github_role_arn" { value = aws_iam_role.github_actions.arn }
output "reservas_role_arn" { value = module.irsa_reservas.iam_role_arn }
output "sns_events_arn" { value = aws_sns_topic.events.arn }
output "alerts_topic_arn" { value = aws_sns_topic.alerts.arn }

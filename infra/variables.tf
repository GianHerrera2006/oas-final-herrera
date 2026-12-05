variable "region" {
  type    = string
  default = "us-east-1"
}

variable "alumno" {
  description = "Etiqueta Alumno=<apellido-nombre>"
  type        = string
  default     = "herrera-saavedra"
}

variable "project" {
  type    = string
  default = "chaparral"
}

variable "alert_email" {
  description = "Correo que recibe las alarmas (SNS). Debe confirmarse la suscripción."
  type        = string
}

variable "github_repo" {
  description = "Repositorio GitHub autorizado para OIDC, formato usuario/repo"
  type        = string
}

variable "create_github_oidc_provider" {
  description = "false si la cuenta ya tiene el proveedor OIDC de GitHub (solo puede haber uno)"
  type        = bool
  default     = true
}

variable "node_instance_type" {
  description = "t3.small por defecto; c7i-flex.large si falta memoria"
  type        = string
  default     = "t3.small"
}

variable "node_count" {
  type    = number
  default = 2
}

variable "kubernetes_version" {
  type    = string
  default = "1.35"
}

variable "services" {
  description = "Un repositorio ECR por microservicio"
  type        = list(string)
  default     = ["canchas-service", "clientes-service", "reservas-service"]
}

variable "alb_dns_name" {
  description = "DNS del ALB creado por el Ingress. Vacío en la fase 1; scripts/up.sh lo completa en la fase 2."
  type        = string
  default     = ""
}

variable "rds_cpu_threshold" {
  type    = number
  default = 70
}

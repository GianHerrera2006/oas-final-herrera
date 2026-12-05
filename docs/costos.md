# Registro de créditos y costos

> Completar **durante** el trabajo: una fila por cada sesión en AWS. Los valores de créditos se leen en
> *Billing and Cost Management → Credits* al iniciar y al terminar cada sesión.

## Registro de sesiones

| Sesión | Fecha | Hora inicio | Hora fin | Horas encendido | Créditos al inicio (USD) | Créditos al final (USD) | Consumo (USD) | Observaciones |
|---|---|---|---|---|---|---|---|---|
| 1 | | | | | | | | |
| 2 | | | | | | | | |
| 3 | | | | | | | | |
| **Total** | | | | | | | | |

**Tiempo que tardó `make up` hasta tener todo listo:** ____ min (anotar para el informe).

## Estimación mensual 24/7 (referencia — confirmar en AWS Pricing Calculator, us-east-1)

| Componente | Detalle | USD/mes aprox. |
|---|---|---|
| EKS (plano de control) | 1 clúster · 0.10 USD/h | 73 |
| EC2 nodos | 2 × t3.small · ~0.021 USD/h c/u | 30 |
| NAT Gateway | 1 unidad · ~0.045 USD/h (+ datos procesados) | 33 |
| Application Load Balancer | 1 ALB · ~0.0225 USD/h + LCU | 17 |
| RDS PostgreSQL | db.t4g.micro Single-AZ · ~0.016 USD/h | 12 |
| Almacenamiento RDS | 20 GB gp3 | 2.5 |
| Secrets Manager | 1 secreto | 0.4 |
| CloudFront, S3, ECR, SNS, CloudWatch | Tráfico y almacenamiento mínimos | 1–3 |
| **Total aproximado** | | **≈ 170 (≈ 5.5 USD/día)** |

Coincide con la referencia de la guía (≈ 5.5 USD/día con t3.small). Por eso la infraestructura se levanta
**solo en sesiones cortas** (2–3 jornadas de máximo 4 h, ≈ 1–1.5 USD por sesión) y se destruye con `make down`.

## Controles de costo aplicados

- AWS Budget mensual de USD 10 creado por Terraform, con notificación al 80 % del costo real y al 100 % del pronóstico. El correo de alertas debe confirmarse en SNS.
- Todos los recursos etiquetados `Proyecto=AP10` y `Alumno=herrera-saavedra` (`default_tags` de Terraform).
- Un solo NAT Gateway, RDS Single-AZ sin backups ni snapshots finales, ECR con `force_delete`.
- `make down` verifica ALB, NAT, EBS, snapshots RDS, EKS, CloudFront y ECR al final.

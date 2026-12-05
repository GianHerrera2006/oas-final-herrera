# oas-final-herrera · Chaparral — Reservas de canchas en AWS

**Curso:** OAS – Orquestadores y Automatización de Software · **S13 · AP10** (práctica calificada final)
**Alumno:** Gian Herrera Saavedra
**Caso:** Chaparral, complejo deportivo en Malvinas, Imperial, Cañete: cuatro canchas de fútbol, una de vóley, restaurante pequeño y bar. Reemplaza las reservas por llamada o en persona por una web con
microservicios en contenedores sobre **Amazon EKS**, base de datos en **Amazon RDS** y entrega con **CloudFront + S3**.

![Arquitectura](docs/arquitectura.png)

## Estructura

```
oas-final-herrera/
├── services/            canchas-service · clientes-service · reservas-service (código + Dockerfile multi-stage sin root)
├── frontend/            interfaz web estática (S3 + CloudFront)
├── docker-compose.yml   entorno local completo (PostgreSQL + 3 servicios + frontend)
├── infra/               Terraform (VPC, EKS, RDS, ECR, S3, CloudFront, SNS, IAM, Helm)  ·  infra/bootstrap = bucket del estado
├── k8s/                 manifiestos (namespace, servicios, HPA, PDB, Ingress, ExternalSecret)
├── scripts/             up.sh · down.sh · kind.sh
├── .github/workflows/   deploy-services · deploy-frontend · validate
└── docs/                caso.md · costos.md · arquitectura.drawio/.png · adr/ · informe.pdf
```

## Requisitos

AWS CLI v2 (con sesión iniciada: `aws sts get-caller-identity`), Terraform ≥ 1.10, Docker, kubectl, `envsubst`
(paquete `gettext`), `curl`. Opcionales: `kind` (pruebas locales), `gh` (configura solas las variables de GitHub Actions), `k6`/`hey` (carga).

## 1) Desarrollar en local (sin costo)

```bash
make local          # Docker Compose  ->  http://localhost:8080
docker compose ps   # evidencia de la Fase 2
make local-down

make kind           # los mismos manifiestos de k8s/services en un clúster kind
```

Prueba rápida de un caso de uso (reserva que pasa por 2 microservicios):

```bash
curl -s localhost:8080/api/canchas
curl -s -X POST localhost:8080/api/clientes -H 'Content-Type: application/json' -d '{"nombre":"Juan Pérez","telefono":"999111222"}'
curl -s -X POST localhost:8080/api/reservas  -H 'Content-Type: application/json' \
     -d '{"cancha_id":1,"cliente_id":1,"fecha":"2026-12-20","hora_inicio":18,"horas":2}'
curl -s "localhost:8080/api/disponibilidad?cancha_id=1&fecha=2026-12-20"
```

## 2) Crear TODO en AWS con un solo comando

```bash
export ALERT_EMAIL="tu-correo@ejemplo.com"           # recibirá las alarmas (hay que confirmar la suscripción SNS)
export GITHUB_REPO="TU-USUARIO/oas-final-herrera"
# export CREATE_GITHUB_OIDC=false                    # si tu cuenta ya tiene el proveedor OIDC de GitHub
# export ALUMNO="herrera-saavedra"                   # valor de la etiqueta Alumno
bash ./deploy.sh
```

`bash ./deploy.sh` (≈ 25–35 min la primera vez) ejecuta en orden. En Windows, ejecútalo desde Git Bash con Bash, AWS CLI, Docker Desktop y Terraform disponibles en el `PATH`:

1. Crea (una sola vez) el bucket S3 del estado remoto (versionado y cifrado, `use_lockfile`).
2. `terraform apply` **fase 1**: VPC (2 AZ), EKS + node group, RDS privado, ECR, S3 + CloudFront (OAC), SNS, IAM/IRSA/OIDC, y por Helm: AWS Load Balancer Controller, External Secrets Operator y metrics-server.
3. Construye las imágenes y las sube a ECR (`v1.0.0`).
4. Aplica los manifiestos: ExternalSecret (Secrets Manager → Secret), Deployments, Services, HPA, PDB e Ingress (ALB).
5. Espera el ALB y ejecuta `terraform apply` **fase 2**: agrega el origen `/api/*` a CloudFront y la alarma 5XX del ALB.
6. Sube el frontend a S3, invalida CloudFront y (si hay `gh`) configura las variables del repositorio.
7. Imprime la URL `https://xxxx.cloudfront.net` y el tiempo total.

> La fase 2 existe porque el ALB nace del Ingress (después de Terraform) y CloudFront necesita su DNS. El script la automatiza y es idempotente.

## 3) Destruir TODO

```bash
make down     # borra el Ingress (y su ALB), terraform destroy y verifica que no queden ALB, NAT, EBS, snapshots, RDS, EKS, CloudFront ni ECR
```

⚠️ **No dejes la infraestructura encendida** (≈ 5.5 USD/día). Registra cada sesión en `docs/costos.md`.

## 4) CI/CD (GitHub Actions + OIDC, sin llaves)

`bash ./deploy.sh` crea el rol IAM de GitHub y (con `gh`) las variables del repo: `AWS_ROLE_ARN`, `AWS_REGION`, `EKS_CLUSTER`,
`FRONTEND_BUCKET`, `CLOUDFRONT_ID`. **Como `CLOUDFRONT_ID` cambia en cada levantamiento, vuelve a ejecutar `make up` (o `gh variable set`) tras recrear.**

- Push a `main` con cambios en `services/**` → build → push a ECR con tag = SHA → `kubectl set image` → `rollout status`.
- Push a `main` con cambios en `frontend/**` → sync a S3 → invalidación de CloudFront.

Cambio visible de demostración: edita el título en `frontend/index.html` (o el mensaje de `/health` de un servicio), haz commit y push, y muestra el antes y el después.

## Pruebas de la Fase 6

```bash
# Carga >= 3 min sobre reservas-service (HPA 2 a 4 réplicas, objetivo 50 % de CPU)
kubectl -n chaparral get hpa -w
hey -z 4m -c 50 "https://<cloudfront>/api/disponibilidad?cancha_id=1&fecha=2026-12-20"

# Provocar la alarma 5XX del ALB: sin pods, el ALB responde 503
kubectl -n chaparral scale deploy/canchas-service --replicas=0
for i in $(seq 1 20); do curl -s -o /dev/null "https://<cloudfront>/api/canchas"; done
kubectl -n chaparral scale deploy/canchas-service --replicas=1
```

## Seguridad

- Sin llaves de AWS, `.tfstate` ni contraseñas en el repo (`.gitignore`). La contraseña de RDS la genera Terraform y vive en **Secrets Manager**.
- RDS privado (`Publicly accessible: No`); su security group solo acepta el puerto 5432 desde los nodos del clúster.
- Contenedores sin root (UID 10001), `allowPrivilegeEscalation: false`, capabilities descartadas.

## Notas de diseño

- **t3.small admite ≈ 11 pods por nodo.** Con complementos del sistema + 3 servicios (reservas con HPA hasta 4 réplicas) el margen es justo; si ves pods en `Pending`, usa `node_instance_type = "c7i-flex.large"` o baja `maxReplicas`.
- Terraform crea un AWS Budget mensual de USD 10 con avisos por correo al 80 % real y al 100 % previsto. Confirma también la suscripción al tema SNS para alarmas de infraestructura.
- Todos los recursos llevan las etiquetas `Proyecto=AP10` y `Alumno=<apellido-nombre>` (`default_tags`).
- Bonus implementados: avisos asíncronos por **SNS** al confirmar/cancelar reservas (IRSA) y **PodDisruptionBudget + reparto por zonas** para la prueba de `kubectl drain`.

## Decisiones (ADR)

[ADR-001 Microservicios](docs/adr/ADR-001-division-de-microservicios.md) · [ADR-002 Base de datos](docs/adr/ADR-002-base-de-datos.md) · [ADR-003 CloudFront + ALB](docs/adr/ADR-003-exposicion-cloudfront-alb.md)

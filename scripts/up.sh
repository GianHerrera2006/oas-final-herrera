#!/usr/bin/env bash
# Levanta TODO: estado remoto -> infraestructura -> imágenes -> Kubernetes -> CloudFront -> frontend.
# Uso:  ALERT_EMAIL=tu@correo.com GITHUB_REPO=usuario/oas-final-herrera ./scripts/up.sh
set -euo pipefail
cd "$(dirname "$0")/.."

export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
ALUMNO="${ALUMNO:-herrera-saavedra}"
IMAGE_TAG="${IMAGE_TAG:-v1.0.0}"
: "${ALERT_EMAIL:?Define ALERT_EMAIL (correo que recibirá las alarmas)}"
: "${GITHUB_REPO:?Define GITHUB_REPO (usuario/oas-final-herrera)}"
SERVICES=(canchas-service clientes-service reservas-service)
START=$(date +%s)
log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

for c in aws terraform docker kubectl envsubst curl; do
  command -v "$c" >/dev/null || { echo "Falta la herramienta: $c"; exit 1; }
done

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="chaparral-tfstate-${ACCOUNT}"

log "1/8 Estado remoto de Terraform (bucket $BUCKET)"
if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  terraform -chdir=infra/bootstrap init -input=false
  terraform -chdir=infra/bootstrap apply -auto-approve -input=false -var "region=$AWS_REGION" -var "alumno=$ALUMNO"
fi

TF_VARS=(-var "region=$AWS_REGION" -var "alumno=$ALUMNO" -var "alert_email=$ALERT_EMAIL" -var "github_repo=$GITHUB_REPO")
[ "${CREATE_GITHUB_OIDC:-true}" = "false" ] && TF_VARS+=(-var "create_github_oidc_provider=false")

# Si el ALB ya existe (re-ejecución), se conserva su DNS para no quitar el origen de CloudFront
ALB_DNS=$(aws elbv2 describe-load-balancers --names chaparral-alb --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null || true)
[ "$ALB_DNS" = "None" ] && ALB_DNS=""

log "2/8 Terraform fase 1: VPC, EKS, RDS, ECR, S3, CloudFront, SNS, IAM, complementos Helm"
terraform -chdir=infra init -input=false -reconfigure -backend-config="bucket=$BUCKET"
terraform -chdir=infra apply -auto-approve -input=false "${TF_VARS[@]}" -var "alb_dns_name=$ALB_DNS"

tf() { terraform -chdir=infra output -raw "$1"; }
ECR_HOST=$(tf ecr_registry)
export ECR_REGISTRY="$ECR_HOST/chaparral" IMAGE_TAG ALUMNO AWS_REGION
export DB_SECRET_NAME=$(tf db_secret_name)
export RESERVAS_ROLE_ARN=$(tf reservas_role_arn)
export SNS_TOPIC_ARN=$(tf sns_events_arn)
CLUSTER=$(tf cluster_name); FRONT_BUCKET=$(tf frontend_bucket)

log "3/8 Conectando kubectl al clúster $CLUSTER"
aws eks update-kubeconfig --name "$CLUSTER" --region "$AWS_REGION"
kubectl wait --for=condition=Ready nodes --all --timeout=300s
kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=300s
kubectl -n external-secrets rollout status deploy/external-secrets --timeout=300s
kubectl -n external-secrets rollout status deploy/external-secrets-webhook --timeout=300s
kubectl wait --for=condition=Established crd/clustersecretstores.external-secrets.io --timeout=120s

log "4/8 Construyendo y subiendo imágenes a ECR (tag $IMAGE_TAG)"
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_HOST"
for s in "${SERVICES[@]}"; do
  docker build --platform linux/amd64 -t "$ECR_REGISTRY/$s:$IMAGE_TAG" "services/$s"
  docker push "$ECR_REGISTRY/$s:$IMAGE_TAG"
done

log "5/8 Desplegando en Kubernetes (secretos, servicios, HPA, Ingress)"
VARS='${ECR_REGISTRY} ${IMAGE_TAG} ${RESERVAS_ROLE_ARN} ${SNS_TOPIC_ARN} ${AWS_REGION} ${DB_SECRET_NAME} ${ALUMNO}'
apply() { envsubst "$VARS" < "$1" | kubectl apply -f -; }
apply k8s/00-namespace.yaml
apply k8s/aws/secretstore.yaml
apply k8s/aws/externalsecret.yaml
kubectl -n chaparral wait --for=condition=Ready externalsecret/db-credentials --timeout=180s
for f in k8s/services/*.yaml; do apply "$f"; done
apply k8s/aws/ingress.yaml
for s in "${SERVICES[@]}"; do kubectl -n chaparral rollout status "deploy/$s" --timeout=300s; done

log "6/8 Esperando el ALB creado por el Ingress"
ALB_DNS=""
for _ in $(seq 1 40); do
  ALB_DNS=$(kubectl -n chaparral get ingress chaparral -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  [ -n "$ALB_DNS" ] && break; sleep 10
done
[ -n "$ALB_DNS" ] || { echo "El ALB no apareció a tiempo"; exit 1; }
echo "ALB: $ALB_DNS"

log "7/8 Terraform fase 2: CloudFront /api/* -> ALB y alarma 5XX del ALB"
terraform -chdir=infra apply -auto-approve -input=false "${TF_VARS[@]}" -var "alb_dns_name=$ALB_DNS"
CF_DOMAIN=$(tf cloudfront_domain); CF_ID=$(tf cloudfront_id)

log "8/8 Subiendo el frontend a S3 e invalidando CloudFront"
aws s3 sync frontend/ "s3://$FRONT_BUCKET/" --exclude "nginx.conf" --delete
aws cloudfront create-invalidation --distribution-id "$CF_ID" --paths "/*" >/dev/null

# Variables del repositorio para GitHub Actions (opcional: requiere la CLI `gh` autenticada)
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  gh variable set AWS_ROLE_ARN --repo "$GITHUB_REPO" --body "$(tf github_role_arn)"
  gh variable set AWS_REGION --repo "$GITHUB_REPO" --body "$AWS_REGION"
  gh variable set EKS_CLUSTER --repo "$GITHUB_REPO" --body "$CLUSTER"
  gh variable set FRONTEND_BUCKET --repo "$GITHUB_REPO" --body "$FRONT_BUCKET"
  gh variable set CLOUDFRONT_ID --repo "$GITHUB_REPO" --body "$CF_ID"
else
  echo "(gh no disponible) Crea a mano las variables del repo: AWS_ROLE_ARN=$(tf github_role_arn) AWS_REGION=$AWS_REGION EKS_CLUSTER=$CLUSTER FRONTEND_BUCKET=$FRONT_BUCKET CLOUDFRONT_ID=$CF_ID"
fi

log "Verificando https://$CF_DOMAIN (CloudFront puede tardar unos minutos en propagar)"
for _ in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "https://$CF_DOMAIN/api/canchas" || true)
  [ "$code" = "200" ] && break; sleep 10
done
ELAPSED=$(( $(date +%s) - START ))
echo
echo "Listo en $((ELAPSED/60)) min $((ELAPSED%60)) s  (/api/canchas -> HTTP $code)"
echo "URL:   https://$CF_DOMAIN"
echo "Recuerda CONFIRMAR el correo de suscripción de SNS (llega a $ALERT_EMAIL)."
echo "Al terminar de grabar:  make down"

#!/usr/bin/env bash
# Borra TODO lo creado en AWS (excepto el bucket del estado) y verifica que no quede nada cobrando.
set -uo pipefail
cd "$(dirname "$0")/.."
export AWS_REGION="${AWS_REGION:-us-east-1}" AWS_DEFAULT_REGION="${AWS_REGION:-us-east-1}"
ALUMNO="${ALUMNO:-herrera-saavedra}"
log() { printf '\n\033[1;33m==> %s\033[0m\n' "$*"; }

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="chaparral-tfstate-${ACCOUNT}"

log "1/3 Eliminando el Ingress para que el controlador borre el ALB"
if aws eks update-kubeconfig --name chaparral-eks --region "$AWS_REGION" >/dev/null 2>&1; then
  kubectl delete ingress chaparral -n chaparral --ignore-not-found --timeout=120s || true
fi
for _ in $(seq 1 30); do
  aws elbv2 describe-load-balancers --names chaparral-alb >/dev/null 2>&1 || break
  echo "esperando que desaparezca el ALB..."; sleep 10
done

log "2/3 terraform destroy"
terraform -chdir=infra init -input=false -reconfigure -backend-config="bucket=$BUCKET"
terraform -chdir=infra destroy -auto-approve -input=false \
  -var "region=$AWS_REGION" -var "alumno=$ALUMNO" \
  -var "alert_email=${ALERT_EMAIL:-destroy@example.com}" -var "github_repo=${GITHUB_REPO:-user/repo}" -var "alb_dns_name="

log "3/3 Verificación: no debe quedar nada de lo siguiente"
echo "ALB:";            aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text
echo "NAT Gateways:";   aws ec2 describe-nat-gateways --filter Name=state,Values=available,pending --query 'NatGateways[].NatGatewayId' --output text
echo "Volúmenes EBS:";  aws ec2 describe-volumes --filters Name=tag:Proyecto,Values=AP10 --query 'Volumes[].VolumeId' --output text
echo "Snapshots RDS:";  aws rds describe-db-snapshots --query 'DBSnapshots[].DBSnapshotIdentifier' --output text
echo "Instancias RDS:"; aws rds describe-db-instances --query 'DBInstances[].DBInstanceIdentifier' --output text
echo "Clústeres EKS:";  aws eks list-clusters --query 'clusters' --output text
echo "CloudFront:";     aws cloudfront list-distributions --query 'DistributionList.Items[].Id' --output text
echo "Repos ECR:";      aws ecr describe-repositories --query 'repositories[].repositoryName' --output text
echo
echo "Si todas las listas están vacías, la consola quedó limpia."
echo "(El bucket $BUCKET con el estado se conserva a propósito; cuesta centavos. Para borrarlo al final del curso: vaciarlo y eliminarlo desde la consola.)"

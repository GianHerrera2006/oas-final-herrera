#!/usr/bin/env bash
# Prueba local en Kubernetes (kind) con los MISMOS manifiestos de k8s/services/. Sin costo.
set -euo pipefail
cd "$(dirname "$0")/.."
export ECR_REGISTRY=chaparral IMAGE_TAG=local RESERVAS_ROLE_ARN="" SNS_TOPIC_ARN="" AWS_REGION=us-east-1
VARS='${ECR_REGISTRY} ${IMAGE_TAG} ${RESERVAS_ROLE_ARN} ${SNS_TOPIC_ARN} ${AWS_REGION}'
kind get clusters | grep -qx chaparral || kind create cluster --name chaparral
for s in canchas-service clientes-service reservas-service; do
  docker build -t "$ECR_REGISTRY/$s:$IMAGE_TAG" "services/$s"
  kind load docker-image "$ECR_REGISTRY/$s:$IMAGE_TAG" --name chaparral
done
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/local/postgres.yaml
kubectl -n chaparral rollout status deploy/postgres --timeout=120s
for f in k8s/services/canchas-service.yaml k8s/services/clientes-service.yaml k8s/services/reservas-service.yaml; do
  envsubst "$VARS" < "$f" | kubectl apply -f -
done
kubectl -n chaparral get all
echo
echo "Prueba:  kubectl -n chaparral port-forward svc/reservas-service 8003:80   y luego   curl localhost:8003/health"
echo "Borrar:  kind delete cluster --name chaparral"

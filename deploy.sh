#!/usr/bin/env bash
# Despliegue completo de Chaparral en AWS. Requiere Bash (Linux, macOS o Git Bash).
# Uso: ALERT_EMAIL=correo GITHUB_REPO=usuario/repositorio ./deploy.sh
set -Eeuo pipefail
PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

if [[ -z "${ALERT_EMAIL:-}" ]]; then
  echo "Falta ALERT_EMAIL. Ejemplo: export ALERT_EMAIL='tu-correo@ejemplo.com'" >&2
  exit 2
fi
if [[ -z "${GITHUB_REPO:-}" ]]; then
  echo "Falta GITHUB_REPO. Ejemplo: export GITHUB_REPO='usuario/oas-final-herrera'" >&2
  exit 2
fi

if [[ ! -x scripts/up.sh ]]; then
  chmod +x scripts/up.sh 2>/dev/null || true
fi
exec bash scripts/up.sh "$@"

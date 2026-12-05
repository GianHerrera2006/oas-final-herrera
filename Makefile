.PHONY: local local-down kind up down validate help
help:
	@echo "make local       -> Docker Compose en http://localhost:8080 (sin costo)"
	@echo "make kind        -> Kubernetes local con kind (sin costo)"
	@echo "make up          -> crea TODO en AWS y despliega (requiere ALERT_EMAIL y GITHUB_REPO)"
	@echo "make down        -> destruye TODO en AWS y verifica"
	@echo "make validate    -> terraform fmt/validate"
local:
	docker compose up --build -d && docker compose ps
local-down:
	docker compose down -v
kind:
	./scripts/kind.sh
up:
	./scripts/up.sh
down:
	./scripts/down.sh
validate:
	terraform -chdir=infra fmt -check -recursive
	terraform -chdir=infra init -backend=false -input=false && terraform -chdir=infra validate

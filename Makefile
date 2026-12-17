.PHONY: help install test run docker compose deploy deploy-minikube status clean tf-validate

help:
	@echo "make install         Installer les dépendances de dev"
	@echo "make test            Lint + tests avec couverture"
	@echo "make run             Lancer l'API en local (uvicorn --reload)"
	@echo "make docker          Construire l'image petite-api:local"
	@echo "make compose         Lancer via Docker Compose"
	@echo "make deploy          Build + cluster kind + déploiement"
	@echo "make deploy-minikube Build + déploiement sur minikube"
	@echo "make status          État des pods et du Service"
	@echo "make clean           Supprimer le cluster kind"
	@echo "make tf-validate     terraform fmt -check + validate"

install:
	pip install -r requirements-dev.txt

test:
	ruff check . && pytest -v --cov=app --cov-report=term-missing

run:
	uvicorn app.main:app --reload

docker:
	docker build -t petite-api:local .

compose:
	docker compose up --build

deploy: docker
	kind get clusters | grep -qx petite-api || kind create cluster --name petite-api
	kind load docker-image petite-api:local --name petite-api
	kubectl --context kind-petite-api apply -k k8s/
	kubectl --context kind-petite-api -n petite-api rollout restart deployment/petite-api
	kubectl --context kind-petite-api -n petite-api rollout status deployment/petite-api --timeout=120s

deploy-minikube:
	minikube start
	minikube image build -t petite-api:local .
	kubectl apply -k k8s/
	kubectl -n petite-api rollout restart deployment/petite-api
	kubectl -n petite-api rollout status deployment/petite-api --timeout=120s

status:
	kubectl -n petite-api get pods,svc,pdb

clean:
	kind delete cluster --name petite-api

tf-validate:
	cd terraform && terraform fmt -check && terraform init -backend=false && terraform validate

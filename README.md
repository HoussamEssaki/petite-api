# Petite API : conteneurisée, testée, déployée

[![CI](https://github.com/HoussamEssaki/petite-api/actions/workflows/ci.yml/badge.svg)](https://github.com/HoussamEssaki/petite-api/actions/workflows/ci.yml)
![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.168-009688?logo=fastapi&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-non--root-2496ED?logo=docker&logoColor=white)
![Kubernetes](https://img.shields.io/badge/Kubernetes-kind%20%7C%20minikube-326CE5?logo=kubernetes&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-bonus-844FBA?logo=terraform&logoColor=white)
![Licence](https://img.shields.io/badge/Licence-MIT-green)

API HTTP **sans état** (Python 3.12, FastAPI), livrée avec une image Docker
légère exécutée en **utilisateur non-root**, un pipeline **GitHub Actions**
qui teste le code, construit l'image, teste le conteneur réel, déploie sur un
cluster **kind éphémère** et publie l'image sur GHCR, des manifestes
**Kubernetes** (Deployment, Service, sondes de santé) déployables sur kind
ou minikube, et — en bonus — l'infrastructure en **Terraform**.

**Auteur :** Houssam Essaki, élève ingénieur réseaux, systèmes et
cybersécurité (Groupe ISGA), Casablanca.

## Architecture

```text
git push ──► CI : lint + tests ──► build image ──► test du conteneur (non-root, lecture seule)
                                    └► déploiement kind + smoke test à travers le Service
                                    └► validation Terraform
             └─► (push sur main) publication GHCR : latest + sha-<commit>

client ──► Service (ClusterIP :80) ──► 2 pods interchangeables (uvicorn :8000)
                                        sondes startup / liveness / readiness
```

## API

| Méthode | Chemin | Rôle |
|---|---|---|
| GET | `/` | Nom, version, environnement, pod qui répond |
| GET | `/healthz` | Vivacité (liveness) |
| GET | `/readyz` | Disponibilité (readiness) |
| POST | `/api/v1/stats` | Nombre, min, max, moyenne, médiane de 1 à 1000 valeurs bornées |
| GET | `/docs` | Documentation interactive (Swagger UI) |

Les réponses portent `X-Request-ID` (64 caractères sûrs au maximum) et `X-Process-Time-Ms`.

```bash
curl -H 'Content-Type: application/json' -d '{"values":[4,1,3,2]}' \
  http://127.0.0.1:8000/api/v1/stats
# {"count":4,"min":1.0,"max":4.0,"mean":2.5,"median":2.5}
```

## Lancer le projet

Les commandes supposent Linux, macOS ou WSL2.

### 1. En local (Python 3.12)

```bash
python3 -m venv .venv && . .venv/bin/activate
make install
make test        # lint + 23 tests + couverture
make run         # http://127.0.0.1:8000/docs
```

### 2. Avec Docker

```bash
make docker
docker run --rm --read-only -p 8000:8000 petite-api:local
sh scripts/smoke.sh                       # dans un second terminal
docker run --rm petite-api:local id -u    # 10001 : pas root
# ou : make compose
```

### 3. Sur Kubernetes avec kind (Docker, kind et kubectl requis)

```bash
make deploy
kubectl --context kind-petite-api -n petite-api get pods,svc,pdb
kubectl --context kind-petite-api -n petite-api \
  port-forward service/petite-api 8080:80
sh scripts/smoke.sh http://127.0.0.1:8080   # second terminal
# port-forward vise un seul pod. Pour voir la répartition par le Service :
kubectl --context kind-petite-api run demo --rm -i --restart=Never \
  --image=curlimages/curl:8.17.0 -- sh -c \
  'for i in $(seq 10); do curl -s http://petite-api.petite-api.svc.cluster.local/; echo; done'
make clean
```

Avec minikube : `make deploy-minikube`, puis le même `port-forward`
(sans `--context`).

### 4. Avec Terraform (bonus)

Terraform crée le cluster, construit l'image, la charge et applique les
manifestes. Docker, kind, kubectl et Terraform ≥ 1.6 sont requis. Si un
cluster `petite-api` existe déjà, le supprimer d'abord (`make clean`).

```bash
cd terraform
terraform init
terraform plan
terraform apply
export KUBECONFIG="$(terraform output -raw kubeconfig_path)"
kubectl -n petite-api get pods
kubectl -n petite-api port-forward service/petite-api 8080:80
terraform destroy
```

## Mes choix

**API.** FastAPI apporte la validation des entrées et la documentation
OpenAPI avec peu de code. L'API est **sans état** : les réplicas sont
interchangeables. Un stockage en mémoire aurait donné des réponses
différentes selon le pod — c'est le choix de conception le plus important
du projet. Les entrées sont bornées (1 à 1000 valeurs finies) pour éviter
NaN, l'infini et les abus.

**Image.** `python:3.12-slim` est un compromis entre taille et
compatibilité (Alpine utilise musl, ce qui complique parfois les
dépendances compilées). La construction en deux étapes ne copie que
l'environnement virtuel et le code. `pip` est désinstallé de l'image finale
et le code appartient à root, donc non modifiable par l'application. L'utilisateur `10001` est numérique et fixe pour que
`runAsNonRoot` soit vérifiable partout. `.dockerignore` est une liste
blanche : rien n'entre dans l'image sauf autorisation explicite. La version
injectée au build (le SHA du commit en CI) rend chaque image traçable.

**Tests.** Trois niveaux : tests unitaires (cas nominaux, entrées
invalides, couverture), test du conteneur réel en lecture seule avec
contrôle de l'UID, puis test depuis un pod du cluster, à travers le Service.
Une image qui compile mais ne démarre pas, ou des manifestes qui ne
déploient pas, font échouer la CI.

**CI.** Les tests rapides d'abord, le jeton GitHub en lecture seule par
défaut (seul le job de publication obtient `packages: write`), annulation
des runs obsolètes, Dependabot hebdomadaire (pip, actions, image de base)
avec validation par la CI avant fusion. Le « déploiement » CI se fait sur
un cluster éphémère : il prouve que les manifestes fonctionnent, ce n'est
pas une mise en production. Sur `main`, l'image est publiée sur GHCR en
`latest` et `sha-<commit>`.

**Sondes.** `startupProbe` laisse le temps de démarrer, `livenessProbe`
redémarre un processus bloqué, `readinessProbe` retire un pod du Service
sans le redémarrer. Les deux chemins sont séparés pour pouvoir ajouter des
dépendances à la disponibilité sans provoquer de redémarrages en boucle :
la liveness ne dépend de rien d'externe.

**Kubernetes.** 2 réplicas avec `maxUnavailable: 0` pour les mises à jour
progressives (`preStop` limite les requêtes perdues), requêtes et limites de ressources, namespace en Pod Security
`restricted`, système de fichiers en lecture seule (`/tmp` en `emptyDir`),
aucune capability, seccomp `RuntimeDefault`, pas de jeton de
ServiceAccount, ConfigMap générée par Kustomize (un changement redémarre les pods),
PodDisruptionBudget pour les maintenances. Kustomize (intégré à kubectl)
suffit ici ; Helm serait disproportionné. Ingress, HPA et NetworkPolicy
sont fournis en option dans `k8s/optional/` car ils exigent des composants
supplémentaires dans le cluster.

**Terraform.** Les fichiers YAML restent l'unique description de
l'application ; Terraform orchestre cluster, build et déploiement, et
redéploie automatiquement quand le code ou les manifestes changent
(empreinte des sources). `local-exec` est un compromis assumé : simple,
mais Terraform ne suit pas l'état de chaque objet Kubernetes et ne
détecte pas leur dérive.

## Limites connues

- Pas d'authentification, pas de limitation de débit : acceptable pour
  l'exercice, pas pour une exposition publique.
- Pas de TLS : le Service est en HTTP clair dans le cluster ; le
  chiffrement serait terminé à l'Ingress.
- État Terraform local et déploiement par `local-exec` (voir ci-dessus).
- Le déploiement CI est éphémère : aucune promotion d'environnements.

## Ce que j'améliorerais

1. Signer les images publiées (cosign) et générer une SBOM ; analyser les
   vulnérabilités en CI (Trivy) avec échec sur les failles critiques.
2. Figer les actions par SHA, l'image de base par digest et les
   dépendances transitives (fichier de verrouillage).
3. Ajouter des journaux JSON, des métriques Prometheus et du traçage
   OpenTelemetry corrélé au `X-Request-ID` déjà présent.
4. Activer Ingress + TLS (cert-manager), NetworkPolicy et HPA sur un
   cluster qui les supporte.
5. Limiter le débit et la taille des requêtes à l'Ingress, ajouter une
   authentification (JWT/OAuth2) si l'API devient métier.
6. Tests de charge (k6) et tests de contrat OpenAPI en CI.
7. Pour le cloud : cluster managé, état Terraform distant verrouillé,
   déploiement GitOps (Argo CD) avec promotion dev → staging → prod.

## Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| Pod `ImagePullBackOff` | Image non chargée dans le cluster | `kind load docker-image petite-api:local --name petite-api`, garder `imagePullPolicy: IfNotPresent` |
| Pod `CrashLoopBackOff` | L'application plante au démarrage | `kubectl -n petite-api logs <pod> --previous` |
| `port-forward` refusé | Pods pas encore prêts | Attendre `READY 1/1` dans `kubectl -n petite-api get pods` |
| Terraform : cluster déjà existant | Conflit avec `make deploy` | `make clean` avant `terraform apply` |

## Structure

```text
app/                  code de l'API (sans état)
tests/                tests unitaires
scripts/smoke.sh      test de bout en bout
Dockerfile            image multi-stage, non-root (UID 10001)
docker-compose.yml    lancement local durci (optionnel)
k8s/                  Namespace, ConfigMap, Deployment, Service, PDB
k8s/optional/         Ingress, HPA, NetworkPolicy
terraform/            cluster kind + déploiement (bonus)
.github/workflows/    pipeline CI (tests, image, kind, GHCR)
.github/dependabot.yml  mises à jour hebdomadaires des dépendances
Makefile              raccourcis : test, docker, deploy, clean…
```

## Licence

MIT — voir [LICENSE](LICENSE).

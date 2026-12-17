# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# Construction en deux étapes (multi-stage) :
#   builder : installe les dépendances dans un environnement virtuel
#   runtime : image slim, uniquement le virtualenv + le code, non-root
# pip est désinstallé de l'environnement d'exécution (les couches de base
# en gardent des traces) : surface d'attaque réduite.
# ---------------------------------------------------------------------------

# --- Étape 1 : construction des dépendances ---
FROM python:3.15-slim AS builder
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build
# Dépendances d'abord : cette couche est mise en cache et n'est reconstruite
# que si requirements.txt change, pas à chaque modification du code.
COPY requirements.txt .
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir -r requirements.txt \
 && /opt/venv/bin/pip uninstall -y pip

# --- Étape 2 : image d'exécution ---
FROM python:3.15-slim AS runtime

LABEL org.opencontainers.image.title="petite-api" \
      org.opencontainers.image.description="Petite API HTTP sans état, conteneurisée non-root, testée en CI et déployée sur Kubernetes" \
      org.opencontainers.image.licenses="MIT"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    APP_ENV=production \
    LOG_LEVEL=INFO

# UID/GID numériques fixes : Kubernetes peut ainsi vérifier runAsNonRoot,
# et le comportement est identique sous Docker, kind, minikube et en prod.
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home \
        --shell /usr/sbin/nologin app

# pip est inutile à l'exécution (retire l'outil, sans réduire les couches de base).
RUN pip uninstall -y pip

WORKDIR /srv
COPY --from=builder /opt/venv /opt/venv
# Code appartenant à root : l'application ne peut pas le modifier.
COPY app ./app

# Version injectée au build (en CI : le SHA du commit) pour la traçabilité.
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION

USER 10001:10001
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"]

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]

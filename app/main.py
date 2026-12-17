"""Petite API sans état : santé, identité du pod et statistiques.

Le choix « sans état » est délibéré : aucune donnée n'est conservée entre
deux requêtes, donc les réplicas Kubernetes sont strictement
interchangeables et le Service peut répartir le trafic librement.
Un stockage en mémoire aurait donné des réponses différentes selon le pod.
"""

import logging
import os
import re
import socket
import statistics
import time
import uuid
from collections.abc import Awaitable, Callable
from typing import Annotated

from fastapi import FastAPI, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

VERSION = os.getenv("APP_VERSION", "dev")
ENVIRONMENT = os.getenv("APP_ENV", "development")
LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO").upper()
# Une valeur inconnue ne doit pas empêcher le démarrage.
if LOG_LEVEL not in logging.getLevelNamesMapping():
    LOG_LEVEL = "INFO"
# Identifiant client accepté : court, sans espaces (journaux non falsifiables).
REQUEST_ID = re.compile(r"[A-Za-z0-9._-]{1,64}")

logging.basicConfig(
    level=LOG_LEVEL,
    format="%(asctime)s %(levelname)s %(name)s %(message)s",
)
logger = logging.getLogger("petite-api")

app = FastAPI(
    title="Petite API",
    description=(
        "API HTTP sans état conteneurisée (Docker non-root), testée en CI "
        "(GitHub Actions, déploiement kind inclus) et déployée sur Kubernetes."
    ),
    version=VERSION,
)

# Valeurs finies et bornées : évite NaN, l'infini et les débordements.
Nombre = Annotated[float, Field(strict=True, ge=-1e12, le=1e12, allow_inf_nan=False)]


class StatsRequest(BaseModel):
    values: list[Nombre] = Field(min_length=1, max_length=1000)


class StatsResponse(BaseModel):
    count: int
    min: float
    max: float
    mean: float
    median: float


@app.middleware("http")
async def add_request_context(
    request: Request, call_next: Callable[[Request], Awaitable[Response]]
) -> Response:
    """Traçabilité minimale : identifiant de requête + temps de traitement."""
    request_id = request.headers.get("X-Request-ID", "")
    if not REQUEST_ID.fullmatch(request_id):
        request_id = str(uuid.uuid4())
    started = time.perf_counter()
    response = await call_next(request)
    elapsed_ms = (time.perf_counter() - started) * 1000
    response.headers["X-Request-ID"] = request_id
    response.headers["X-Process-Time-Ms"] = f"{elapsed_ms:.2f}"
    logger.info(
        "%s %s -> %s (%.2f ms) request_id=%s",
        request.method,
        request.url.path,
        response.status_code,
        elapsed_ms,
        request_id,
    )
    return response


@app.exception_handler(RequestValidationError)
async def validation_error(request: Request, exc: RequestValidationError) -> JSONResponse:
    """422 sans recopier la valeur reçue : NaN ou Infinity provoquaient une erreur 500."""
    detail = [{key: error[key] for key in ("type", "loc", "msg")} for error in exc.errors()]
    return JSONResponse(status_code=422, content={"detail": detail})


@app.get("/", tags=["meta"])
def root() -> dict[str, str]:
    """Identité du service ; le hostname montre quel pod répond."""
    return {
        "service": "petite-api",
        "version": VERSION,
        "environment": ENVIRONMENT,
        "hostname": socket.gethostname(),
        "docs": "/docs",
    }


@app.get("/healthz", tags=["health"])
def liveness() -> dict[str, str]:
    """Le processus répond-il ? Sinon Kubernetes redémarre le conteneur.

    Volontairement sans dépendance externe : une panne aval ne doit pas
    provoquer de redémarrages en boucle.
    """
    return {"status": "ok"}


@app.get("/readyz", tags=["health"])
def readiness() -> dict[str, str]:
    """Prêt à recevoir du trafic ? Ici sans dépendance externe à vérifier.

    Si une base de données était ajoutée, c'est ici — et pas dans la
    liveness — qu'on vérifierait sa disponibilité.
    """
    return {"status": "ready"}


@app.post("/api/v1/stats", response_model=StatsResponse, tags=["stats"])
def stats(payload: StatsRequest) -> StatsResponse:
    """Statistiques descriptives sur 1 à 1000 valeurs bornées."""
    values = payload.values
    return StatsResponse(
        count=len(values),
        min=min(values),
        max=max(values),
        mean=statistics.fmean(values),
        median=statistics.median(values),
    )

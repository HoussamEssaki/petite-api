"""Tests unitaires de la Petite API (lancés localement et en CI)."""

import pytest
from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


@pytest.mark.parametrize("path,status", [("/healthz", "ok"), ("/readyz", "ready")])
def test_probes(path: str, status: str) -> None:
    response = client.get(path)
    assert response.status_code == 200
    assert response.json() == {"status": status}


def test_root_identifies_the_service_and_the_pod() -> None:
    body = client.get("/").json()
    assert body["service"] == "petite-api"
    assert body["hostname"]  # montre quel réplica répond
    assert body["docs"] == "/docs"


def test_every_response_carries_a_request_id() -> None:
    response = client.get("/healthz")
    assert response.headers["X-Request-ID"]
    assert response.headers["X-Process-Time-Ms"]


def test_client_request_id_is_preserved() -> None:
    response = client.get("/healthz", headers={"X-Request-ID": "test-123"})
    assert response.headers["X-Request-ID"] == "test-123"


def test_stats_nominal_case() -> None:
    response = client.post("/api/v1/stats", json={"values": [4, 1, 3, 2]})
    assert response.status_code == 200
    assert response.json() == {
        "count": 4,
        "min": 1.0,
        "max": 4.0,
        "mean": 2.5,
        "median": 2.5,
    }


def test_stats_single_value() -> None:
    body = client.post("/api/v1/stats", json={"values": [42]}).json()
    assert body == {"count": 1, "min": 42.0, "max": 42.0, "mean": 42.0, "median": 42.0}


def test_stats_negative_and_decimal_values() -> None:
    body = client.post("/api/v1/stats", json={"values": [-1.5, 0, 1.5]}).json()
    assert body["mean"] == 0.0
    assert body["median"] == 0.0


@pytest.mark.parametrize(
    "body",
    [
        {},  # champ manquant
        {"values": []},  # liste vide
        {"values": ["abc"]},  # type invalide
        {"values": [1e13]},  # hors bornes
        {"values": [0] * 1001},  # trop de valeurs
    ],
)
def test_stats_rejects_invalid_input(body: dict) -> None:
    assert client.post("/api/v1/stats", json=body).status_code == 422


def test_unknown_route_returns_404() -> None:
    assert client.get("/does-not-exist").status_code == 404


def test_openapi_documentation_is_available() -> None:
    assert client.get("/docs").status_code == 200
    schema = client.get("/openapi.json").json()
    assert "/api/v1/stats" in schema["paths"]


@pytest.mark.parametrize("value", ["NaN", "Infinity", "-Infinity", "1e400", '"5"', "true"])
def test_stats_rejects_non_numbers_without_crashing(value: str) -> None:
    response = client.post(
        "/api/v1/stats",
        content=f'{{"values":[{value}]}}',
        headers={"Content-Type": "application/json"},
    )
    assert response.status_code == 422


@pytest.mark.parametrize("request_id", ["A" * 65, "faux status=200"])
def test_unsafe_request_id_is_replaced(request_id: str) -> None:
    response = client.get("/healthz", headers={"X-Request-ID": request_id})
    assert response.headers["X-Request-ID"] != request_id

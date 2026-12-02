import pytest
from fastapi import HTTPException

from src.backend import main


def test_healthz_reports_alive():
    assert main.healthz() == {"status": "alive"}


def test_ready_returns_503_when_database_is_unavailable(monkeypatch):
    monkeypatch.setattr(main, "get_db_connection", lambda: None)

    with pytest.raises(HTTPException) as error:
        main.ready()

    assert error.value.status_code == 503
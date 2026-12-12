import pytest


@pytest.fixture(autouse=True)
def _status_in_tmp(tmp_path, monkeypatch):
    """Tests never write the real ~/.agentflow/status.json."""
    from agentflow_bridge import status
    monkeypatch.setattr(status, "PATH", tmp_path / "status.json")

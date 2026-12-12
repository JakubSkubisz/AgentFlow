import logging

from app.logredact import RedactQuery


def rec(path):
    return logging.LogRecord("uvicorn.access", logging.INFO, "", 0, '%s - "%s %s HTTP/%s" %d',
                             ("1.2.3.4:0", "GET", path, "1.1", 302), None)


def test_callback_query_hidden_other_paths_kept():
    r = rec("/v0/integrations/notion/callback?code=SECRETCODE&state=S")
    RedactQuery().filter(r)
    assert "SECRETCODE" not in r.getMessage() and "/notion/callback?…" in r.getMessage()
    r = rec("/v0/tasks/abc?x=1")
    RedactQuery().filter(r)
    assert "/v0/tasks/abc?x=1" in r.getMessage()

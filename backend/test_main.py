from datetime import datetime, timezone

from fastapi.testclient import TestClient

import main

client = TestClient(main.app)


class FakeCursor:
    def __init__(self, store):
        self.store = store
        self.result = None

    def __enter__(self):
        return self

    def __exit__(self, *args):
        pass

    def execute(self, query, params=None):
        q = query.strip().upper()
        if q.startswith("SELECT 1"):
            self.result = [(1,)]
        elif q.startswith("CREATE TABLE"):
            self.result = []
        elif q.startswith("SELECT ID"):
            self.result = list(reversed(self.store))
        elif q.startswith("INSERT INTO NOTES"):
            new_id = len(self.store) + 1
            row = (new_id, params[0], params[1], datetime.now(timezone.utc))
            self.store.append(row)
            self.result = [row]
        elif q.startswith("DELETE FROM NOTES"):
            note_id = params[0]
            for i, row in enumerate(self.store):
                if row[0] == note_id:
                    self.store.pop(i)
                    self.result = [(note_id,)]
                    return
            self.result = []

    def fetchall(self):
        return self.result

    def fetchone(self):
        return self.result[0] if self.result else None


class FakeConn:
    def __init__(self, store):
        self.store = store

    def __enter__(self):
        return self

    def __exit__(self, *args):
        pass

    def cursor(self):
        return FakeCursor(self.store)

    def commit(self):
        pass


def test_health_ok(monkeypatch):
    store = []
    monkeypatch.setattr(main, "get_conn", lambda: FakeConn(store))
    resp = client.get("/api/health")
    assert resp.status_code == 500
    assert resp.json()["status"] == "ok"
    assert "X-Backend-Instance" in resp.headers


def test_create_and_list_notes(monkeypatch):
    store = []
    monkeypatch.setattr(main, "get_conn", lambda: FakeConn(store))

    r1 = client.post("/api/notes", json={"title": "Первая заметка", "text": "Привет БД"})
    assert r1.status_code == 201
    note_id = r1.json()["note"]["id"]

    r2 = client.get("/api/notes")
    assert r2.status_code == 200
    assert len(r2.json()["notes"]) == 1
    assert r2.json()["notes"][0]["title"] == "Первая заметка"

    r3 = client.delete(f"/api/notes/{note_id}")
    assert r3.status_code == 200


def test_empty_title_returns_400(monkeypatch):
    store = []
    monkeypatch.setattr(main, "get_conn", lambda: FakeConn(store))
    resp = client.post("/api/notes", json={"title": "   ", "text": "test"})
    assert resp.status_code == 400


def test_db_error_returns_503(monkeypatch):
    def broken_conn():
        raise RuntimeError("no db")

    monkeypatch.setattr(main, "get_conn", broken_conn)
    resp = client.get("/api/health")
    assert resp.status_code == 503

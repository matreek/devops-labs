import hashlib
import os
import socket

import psycopg
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

DATABASE_URL = os.getenv(
    "DATABASE_URL",
    "postgresql://devops:devops_pass@localhost:5433/devops_db",
)
INSTANCE_ID = os.getenv("INSTANCE_ID", socket.gethostname())
APP_VERSION = os.getenv("APP_VERSION", "1.0.0")
SIMULATE_BROKEN = os.getenv("SIMULATE_BROKEN", "false").lower() == "true"

app = FastAPI(title="DevOps Notes")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["X-Backend-Instance", "X-App-Version"],
)


class NoteIn(BaseModel):
    title: str
    text: str = ""


def get_conn():
    return psycopg.connect(DATABASE_URL, connect_timeout=3)


def init_db():
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS notes (
                    id SERIAL PRIMARY KEY,
                    title TEXT NOT NULL,
                    text TEXT NOT NULL DEFAULT '',
                    created_at TIMESTAMPTZ DEFAULT NOW()
                )
                """
            )
        conn.commit()


@app.middleware("http")
async def add_instance_header(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Backend-Instance"] = INSTANCE_ID
    response.headers["X-App-Version"] = APP_VERSION
    return response


@app.get("/api/health")
def health():
    if SIMULATE_BROKEN:
        raise HTTPException(status_code=500, detail="Broken release")
    try:
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1")
        return {
            "status": "ok",
            "instance": INSTANCE_ID,
            "version": APP_VERSION,
        }
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"DB error: {e}")


@app.get("/api/notes")
def get_notes():
    try:
        init_db()
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id, title, text, created_at FROM notes ORDER BY id DESC"
                )
                rows = cur.fetchall()
        notes = [
            {
                "id": r[0],
                "title": r[1],
                "text": r[2],
                "created_at": r[3].isoformat(),
            }
            for r in rows
        ]
        return {"instance": INSTANCE_ID, "version": APP_VERSION, "notes": notes}
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"DB error: {e}")


@app.post("/api/notes", status_code=201)
def create_note(note: NoteIn):
    title = note.title.strip()
    if not title:
        raise HTTPException(status_code=400, detail="Заголовок не может быть пустым")
    try:
        init_db()
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO notes (title, text) VALUES (%s, %s) "
                    "RETURNING id, title, text, created_at",
                    (title, note.text.strip()),
                )
                r = cur.fetchone()
            conn.commit()
        return {
            "instance": INSTANCE_ID,
            "version": APP_VERSION,
            "note": {
                "id": r[0],
                "title": r[1],
                "text": r[2],
                "created_at": r[3].isoformat(),
            },
        }
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"DB error: {e}")


@app.delete("/api/notes/{note_id}")
def delete_note(note_id: int):
    try:
        init_db()
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM notes WHERE id = %s RETURNING id", (note_id,))
                deleted = cur.fetchone()
            conn.commit()
        if not deleted:
            raise HTTPException(status_code=404, detail="Заметка не найдена")
        return {"deleted": note_id, "instance": INSTANCE_ID}
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"DB error: {e}")


@app.get("/api/load")
def load_test(mb: int = 0, steps: int = 0):
    mb = max(0, min(mb, 256))
    steps = max(0, min(steps, 300000))
    buf = bytearray(mb * 1024 * 1024)
    for i in range(0, len(buf), 4096):
        buf[i] = 1
    h = b"devops"
    for _ in range(steps):
        h = hashlib.sha256(h).digest()
    return {"ok": True, "mb": mb, "steps": steps, "hash": h.hex()[:8]}

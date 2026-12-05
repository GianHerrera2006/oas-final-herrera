"""clientes-service: registro de clientes de Chaparral.
Responsabilidad única: clientes. Es dueño del esquema `clientes`."""
import os
import logging
from contextlib import contextmanager

import psycopg2
import psycopg2.extras
from psycopg2.pool import SimpleConnectionPool
from flask import Flask, jsonify, request

SERVICE = "clientes-service"
SCHEMA = os.getenv("DB_SCHEMA", "clientes")
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))
app = Flask(__name__)
_pool = None
_ready = False


def pool():
    global _pool
    if _pool is None:
        _pool = SimpleConnectionPool(
            1, 5,
            host=os.environ["DB_HOST"], port=os.getenv("DB_PORT", "5432"),
            dbname=os.environ["DB_NAME"], user=os.environ["DB_USER"],
            password=os.environ["DB_PASSWORD"], connect_timeout=5,
            options=f"-c search_path={SCHEMA}",
        )
    return _pool


@contextmanager
def db():
    conn = pool().getconn()
    try:
        _init_schema(conn)
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            yield cur
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        pool().putconn(conn)


def _init_schema(conn):
    global _ready
    if _ready:
        return
    with conn.cursor() as cur:
        cur.execute("SELECT pg_advisory_lock(1002)")
        cur.execute(f"CREATE SCHEMA IF NOT EXISTS {SCHEMA}")
        cur.execute(f"""CREATE TABLE IF NOT EXISTS {SCHEMA}.clientes (
            id SERIAL PRIMARY KEY,
            nombre TEXT NOT NULL,
            telefono TEXT NOT NULL UNIQUE,
            email TEXT,
            creado_en TIMESTAMPTZ NOT NULL DEFAULT now())""")
        cur.execute("SELECT pg_advisory_unlock(1002)")
    conn.commit()
    _ready = True


@app.get("/health")
def health():
    return jsonify(status="ok", service=SERVICE)


@app.get("/ready")
def ready():
    try:
        with db() as cur:
            cur.execute("SELECT 1")
        return jsonify(status="ready", service=SERVICE)
    except Exception as exc:  # noqa
        app.logger.error("DB no disponible: %s", exc)
        return jsonify(status="not-ready"), 503


@app.get("/api/clientes")
def listar():
    with db() as cur:
        cur.execute("SELECT * FROM clientes ORDER BY id")
        return jsonify(cur.fetchall())


@app.get("/api/clientes/<int:cid>")
def obtener(cid):
    with db() as cur:
        cur.execute("SELECT * FROM clientes WHERE id=%s", (cid,))
        row = cur.fetchone()
    return (jsonify(row), 200) if row else (jsonify(error="Cliente no encontrado"), 404)


@app.post("/api/clientes")
def crear():
    d = request.get_json(silent=True) or {}
    if not d.get("nombre") or not d.get("telefono"):
        return jsonify(error="nombre y telefono son obligatorios"), 400
    try:
        with db() as cur:
            cur.execute("INSERT INTO clientes (nombre,telefono,email) VALUES (%s,%s,%s) RETURNING *",
                        (d["nombre"], d["telefono"], d.get("email")))
            return jsonify(cur.fetchone()), 201
    except psycopg2.errors.UniqueViolation:
        return jsonify(error="Ya existe un cliente con ese teléfono"), 409


@app.put("/api/clientes/<int:cid>")
def actualizar(cid):
    d = request.get_json(silent=True) or {}
    with db() as cur:
        cur.execute("""UPDATE clientes SET nombre=COALESCE(%s,nombre), telefono=COALESCE(%s,telefono),
                       email=COALESCE(%s,email) WHERE id=%s RETURNING *""",
                    (d.get("nombre"), d.get("telefono"), d.get("email"), cid))
        row = cur.fetchone()
    return (jsonify(row), 200) if row else (jsonify(error="Cliente no encontrado"), 404)

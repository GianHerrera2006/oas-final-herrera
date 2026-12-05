"""canchas-service: catálogo de canchas y tarifas de Chaparral.
Responsabilidad única: canchas. Es dueño del esquema `canchas`."""
import os
import logging
from contextlib import contextmanager

import psycopg2
import psycopg2.extras
from psycopg2.pool import SimpleConnectionPool
from flask import Flask, jsonify, request

SERVICE = "canchas-service"
SCHEMA = os.getenv("DB_SCHEMA", "canchas")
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
        cur.execute("SELECT pg_advisory_lock(1001)")
        cur.execute(f"CREATE SCHEMA IF NOT EXISTS {SCHEMA}")
        cur.execute(f"""CREATE TABLE IF NOT EXISTS {SCHEMA}.canchas (
            id SERIAL PRIMARY KEY,
            nombre TEXT NOT NULL UNIQUE,
            tipo TEXT NOT NULL,
            tarifa_hora NUMERIC(8,2) NOT NULL CHECK (tarifa_hora >= 0),
            activa BOOLEAN NOT NULL DEFAULT TRUE)""")
        # Catálogo inicial de Chaparral. Tarifas referenciales: el negocio puede
        # actualizarlas desde el servicio de canchas antes de tomar reservas reales.
        cur.executemany(
            f"INSERT INTO {SCHEMA}.canchas (nombre, tipo, tarifa_hora) VALUES (%s,%s,%s) ON CONFLICT (nombre) DO NOTHING",
            [("Cancha 1", "Fútbol", 60), ("Cancha 2", "Fútbol", 60),
             ("Cancha 3", "Fútbol", 60), ("Cancha 4", "Fútbol", 60),
             ("Cancha de vóley", "Vóley", 30)])
        # Corrige la semilla anterior, que había llamado vóley a la tercera cancha.
        cur.execute(f"UPDATE {SCHEMA}.canchas SET tipo='Fútbol', tarifa_hora=60 WHERE nombre='Cancha 3' AND tipo='Vóley'")
        cur.execute("SELECT pg_advisory_unlock(1001)")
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


@app.get("/api/canchas")
def listar():
    with db() as cur:
        cur.execute("SELECT * FROM canchas ORDER BY id")
        return jsonify(cur.fetchall())


@app.get("/api/canchas/<int:cid>")
def obtener(cid):
    with db() as cur:
        cur.execute("SELECT * FROM canchas WHERE id=%s", (cid,))
        row = cur.fetchone()
    return (jsonify(row), 200) if row else (jsonify(error="Cancha no encontrada"), 404)


@app.post("/api/canchas")
def crear():
    d = request.get_json(silent=True) or {}
    if not d.get("nombre") or not d.get("tipo") or d.get("tarifa_hora") is None:
        return jsonify(error="nombre, tipo y tarifa_hora son obligatorios"), 400
    try:
        with db() as cur:
            cur.execute("INSERT INTO canchas (nombre,tipo,tarifa_hora) VALUES (%s,%s,%s) RETURNING *",
                        (d["nombre"], d["tipo"], d["tarifa_hora"]))
            return jsonify(cur.fetchone()), 201
    except psycopg2.errors.UniqueViolation:
        return jsonify(error="Ya existe una cancha con ese nombre"), 409


@app.put("/api/canchas/<int:cid>")
def actualizar(cid):
    d = request.get_json(silent=True) or {}
    with db() as cur:
        cur.execute("""UPDATE canchas SET nombre=COALESCE(%s,nombre), tipo=COALESCE(%s,tipo),
                       tarifa_hora=COALESCE(%s,tarifa_hora), activa=COALESCE(%s,activa)
                       WHERE id=%s RETURNING *""",
                    (d.get("nombre"), d.get("tipo"), d.get("tarifa_hora"), d.get("activa"), cid))
        row = cur.fetchone()
    return (jsonify(row), 200) if row else (jsonify(error="Cancha no encontrada"), 404)

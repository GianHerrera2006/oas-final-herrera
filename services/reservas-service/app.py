"""reservas-service: reservas de canchas de Chaparral.
Responsabilidad única: reservas, disponibilidad y pago simulado. Es dueño del esquema `reservas`.
Para crear una reserva consulta a canchas-service y clientes-service a través de sus
Services de Kubernetes (CANCHAS_URL / CLIENTES_URL); nunca lee sus tablas."""
import os
import json
import uuid
import logging
from contextlib import contextmanager
from datetime import date

import requests
import psycopg2
import psycopg2.extras
from psycopg2.pool import SimpleConnectionPool
from flask import Flask, jsonify, request

SERVICE = "reservas-service"
SCHEMA = os.getenv("DB_SCHEMA", "reservas")
CANCHAS_URL = os.getenv("CANCHAS_URL", "http://canchas-service").rstrip("/")
CLIENTES_URL = os.getenv("CLIENTES_URL", "http://clientes-service").rstrip("/")
OPEN_HOUR = int(os.getenv("OPEN_HOUR", "8"))
CLOSE_HOUR = int(os.getenv("CLOSE_HOUR", "23"))
SNS_TOPIC_ARN = os.getenv("SNS_TOPIC_ARN", "")
HTTP_TIMEOUT = float(os.getenv("HTTP_TIMEOUT", "3"))
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))
app = Flask(__name__)
_pool = None
_ready = False


def pool():
    global _pool
    if _pool is None:
        _pool = SimpleConnectionPool(
            1, 8,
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
        cur.execute("SELECT pg_advisory_lock(1003)")
        cur.execute(f"CREATE SCHEMA IF NOT EXISTS {SCHEMA}")
        cur.execute(f"""CREATE TABLE IF NOT EXISTS {SCHEMA}.reservas (
            id SERIAL PRIMARY KEY,
            cancha_id INT NOT NULL,
            cliente_id INT NOT NULL,
            fecha DATE NOT NULL,
            hora_inicio INT NOT NULL CHECK (hora_inicio BETWEEN 0 AND 23),
            horas INT NOT NULL DEFAULT 1 CHECK (horas BETWEEN 1 AND 6),
            monto NUMERIC(8,2) NOT NULL,
            estado TEXT NOT NULL DEFAULT 'CONFIRMADA',
            pago_estado TEXT NOT NULL DEFAULT 'PENDIENTE',
            pago_referencia TEXT,
            creada_en TIMESTAMPTZ NOT NULL DEFAULT now())""")
        cur.execute("SELECT pg_advisory_unlock(1003)")
    conn.commit()
    _ready = True


def _notificar(evento, reserva):
    """Aviso asíncrono por SNS (opcional: solo si SNS_TOPIC_ARN está definido)."""
    if not SNS_TOPIC_ARN:
        return
    try:
        import boto3
        boto3.client("sns").publish(
            TopicArn=SNS_TOPIC_ARN,
            Subject=f"Chaparral: reserva {evento}",
            Message=json.dumps({"evento": evento, "reserva": reserva}, default=str, ensure_ascii=False))
    except Exception as exc:  # una falla de notificación no debe tumbar la reserva
        app.logger.warning("No se pudo publicar en SNS: %s", exc)


def _get_json(url):
    r = requests.get(url, timeout=HTTP_TIMEOUT)
    return r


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


@app.get("/api/reservas")
def listar():
    filtros, params = [], []
    for campo in ("cliente_id", "cancha_id", "fecha"):
        if request.args.get(campo):
            filtros.append(f"{campo}=%s")
            params.append(request.args[campo])
    where = ("WHERE " + " AND ".join(filtros)) if filtros else ""
    with db() as cur:
        cur.execute(f"SELECT * FROM reservas {where} ORDER BY fecha DESC, hora_inicio", params)
        return jsonify(cur.fetchall())


@app.get("/api/reservas/<int:rid>")
def obtener(rid):
    with db() as cur:
        cur.execute("SELECT * FROM reservas WHERE id=%s", (rid,))
        row = cur.fetchone()
    return (jsonify(row), 200) if row else (jsonify(error="Reserva no encontrada"), 404)


@app.post("/api/reservas")
def crear():
    d = request.get_json(silent=True) or {}
    try:
        cancha_id, cliente_id = int(d["cancha_id"]), int(d["cliente_id"])
        fecha = date.fromisoformat(d["fecha"])
        inicio, horas = int(d["hora_inicio"]), int(d.get("horas", 1))
    except (KeyError, ValueError, TypeError):
        return jsonify(error="cancha_id, cliente_id, fecha (AAAA-MM-DD), hora_inicio y horas son obligatorios"), 400
    if fecha < date.today():
        return jsonify(error="No se puede reservar en una fecha pasada"), 400
    if inicio < OPEN_HOUR or inicio + horas > CLOSE_HOUR or not 1 <= horas <= 6:
        return jsonify(error=f"Horario fuera de atención ({OPEN_HOUR}:00 a {CLOSE_HOUR}:00)"), 400

    # 1) Servicio canchas: ¿existe, está activa y cuánto cuesta?
    try:
        rc = _get_json(f"{CANCHAS_URL}/api/canchas/{cancha_id}")
        rcl = _get_json(f"{CLIENTES_URL}/api/clientes/{cliente_id}")
    except requests.RequestException as exc:
        app.logger.error("Servicio dependiente no disponible: %s", exc)
        return jsonify(error="Servicio dependiente no disponible, intenta nuevamente"), 503
    if rc.status_code == 404:
        return jsonify(error="La cancha no existe"), 404
    if rcl.status_code == 404:
        return jsonify(error="El cliente no existe"), 404
    if rc.status_code != 200 or rcl.status_code != 200:
        return jsonify(error="Error consultando servicios dependientes"), 502
    cancha = rc.json()
    if not cancha.get("activa", True):
        return jsonify(error="La cancha no está disponible"), 409
    monto = float(cancha["tarifa_hora"]) * horas

    # 2) Guardar evitando doble reserva (bloqueo por cancha dentro de la transacción)
    with db() as cur:
        cur.execute("SELECT pg_advisory_xact_lock(%s)", (cancha_id,))
        cur.execute("""SELECT 1 FROM reservas WHERE cancha_id=%s AND fecha=%s AND estado='CONFIRMADA'
                       AND hora_inicio < %s AND hora_inicio + horas > %s""",
                    (cancha_id, fecha, inicio + horas, inicio))
        if cur.fetchone():
            return jsonify(error="Ese horario ya está reservado"), 409
        cur.execute("""INSERT INTO reservas (cancha_id,cliente_id,fecha,hora_inicio,horas,monto)
                       VALUES (%s,%s,%s,%s,%s,%s) RETURNING *""",
                    (cancha_id, cliente_id, fecha, inicio, horas, monto))
        reserva = cur.fetchone()
    _notificar("confirmada", reserva)
    return jsonify(reserva), 201


@app.delete("/api/reservas/<int:rid>")
def cancelar(rid):
    with db() as cur:
        cur.execute("UPDATE reservas SET estado='CANCELADA' WHERE id=%s AND estado='CONFIRMADA' RETURNING *", (rid,))
        row = cur.fetchone()
    if not row:
        return jsonify(error="Reserva no encontrada o ya cancelada"), 404
    _notificar("cancelada", row)
    return jsonify(row)


@app.post("/api/reservas/<int:rid>/pago")
def pagar(rid):
    """Pago de adelanto SIMULADO (no hay pasarela real)."""
    with db() as cur:
        cur.execute("""UPDATE reservas SET pago_estado='PAGADO', pago_referencia=%s
                       WHERE id=%s AND estado='CONFIRMADA' AND pago_estado='PENDIENTE' RETURNING *""",
                    ("SIM-" + uuid.uuid4().hex[:10].upper(), rid))
        row = cur.fetchone()
    if not row:
        return jsonify(error="Reserva no encontrada, cancelada o ya pagada"), 404
    return jsonify(row)


@app.get("/api/disponibilidad")
def disponibilidad():
    try:
        cancha_id = int(request.args["cancha_id"])
        fecha = date.fromisoformat(request.args["fecha"])
    except (KeyError, ValueError):
        return jsonify(error="cancha_id y fecha (AAAA-MM-DD) son obligatorios"), 400
    with db() as cur:
        cur.execute("""SELECT hora_inicio, horas FROM reservas
                       WHERE cancha_id=%s AND fecha=%s AND estado='CONFIRMADA'""", (cancha_id, fecha))
        ocupadas = set()
        for r in cur.fetchall():
            ocupadas.update(range(r["hora_inicio"], r["hora_inicio"] + r["horas"]))
    libres = [h for h in range(OPEN_HOUR, CLOSE_HOUR) if h not in ocupadas]
    return jsonify(cancha_id=cancha_id, fecha=str(fecha), ocupadas=sorted(ocupadas), libres=libres)

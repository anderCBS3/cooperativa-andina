"""API de banca digital de la Cooperativa Andina (aplicación base del Proyecto Final, AAS8501).

Consulta de saldos y transferencias entre cuentas de socios, sobre PostgreSQL.
Escribe un log estructurado (una línea JSON por evento) en la salida estándar.
Incluye rutas de fallas controladas para pruebas de resiliencia y monitoreo.

Configuración por variables de entorno (ver README.md).
"""
import hashlib
import json
import os
import random
import threading
import time
from decimal import Decimal, InvalidOperation

from flask import Flask, jsonify, request
from psycopg_pool import ConnectionPool

app = Flask(__name__)
app.json.ensure_ascii = False

POD = os.environ.get("HOSTNAME", "local")
VERSION = os.environ.get("APP_VERSION", "1.0.0")
MASCARAR = os.environ.get("MASCARAR_DATOS", "false").lower() == "true"
ERROR_RATE = float(os.environ.get("ERROR_RATE", "0"))
LATENCIA_EXTRA_MS = int(os.environ.get("LATENCIA_EXTRA_MS", "0"))
CALCULO_MS = int(os.environ.get("CALCULO_MS", "20"))      # CPU por consulta de saldo
ARRANQUE_SEG = 5

INICIO = time.time()
estado = {"salud_ok": True, "tablas_listas": False}
reserva = []
_pool = None
_candado = threading.Lock()


def log(nivel, evento, **campos):
    registro = {"ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "nivel": nivel,
                "level": {"WARN": "WARNING"}.get(nivel, nivel),
                "evento": evento, "pod": POD, "version": VERSION}
    registro.update(campos)
    print(json.dumps(registro, ensure_ascii=False, default=str), flush=True)


def proteger(texto):
    """Devuelve el dato tal cual o enmascarado, según MASCARAR_DATOS."""
    texto = str(texto) if texto is not None else texto
    if not MASCARAR or not texto:
        return texto
    return texto[:1] + "*" * max(len(texto) - 3, 0) + texto[-2:]


def contrasena():
    archivo = os.environ.get("DB_PASSWORD_FILE", "/mnt/secretos/db-password")
    if os.path.isfile(archivo):
        with open(archivo, encoding="utf-8") as f:
            return f.read().strip()
    return os.environ.get("DB_PASSWORD", "")


def pool():
    global _pool
    with _candado:
        if _pool is None:
            conninfo = (f"host={os.environ.get('DB_HOST', 'localhost')} port={os.environ.get('DB_PORT', '5432')} "
                        f"dbname={os.environ.get('DB_NAME', 'banca')} user={os.environ.get('DB_USER', 'cooperativa')} "
                        f"sslmode={os.environ.get('DB_SSLMODE', 'require')} connect_timeout=3")
            _pool = ConnectionPool(conninfo, kwargs={"password": contrasena()}, min_size=1, max_size=4,
                                   check=ConnectionPool.check_connection, open=False, timeout=5)
            _pool.open(wait=False)
    return _pool


def asegurar_tablas():
    if estado["tablas_listas"]:
        return
    with pool().connection() as c:
        c.execute("""CREATE TABLE IF NOT EXISTS cuentas (
            numero TEXT PRIMARY KEY, titular TEXT NOT NULL, ci TEXT NOT NULL,
            saldo NUMERIC(14,2) NOT NULL CHECK (saldo >= 0), creada TIMESTAMPTZ NOT NULL DEFAULT now())""")
        c.execute("""CREATE TABLE IF NOT EXISTS transferencias (
            id SERIAL PRIMARY KEY, origen TEXT NOT NULL REFERENCES cuentas(numero),
            destino TEXT NOT NULL REFERENCES cuentas(numero), monto NUMERIC(14,2) NOT NULL CHECK (monto > 0),
            creada TIMESTAMPTZ NOT NULL DEFAULT now())""")
    estado["tablas_listas"] = True


def simular():
    if LATENCIA_EXTRA_MS:
        time.sleep(LATENCIA_EXTRA_MS / 1000)
    return random.random() < ERROR_RATE


def trabajo_cpu():
    """Consume CPU a propósito (CALCULO_MS por consulta), como lo haría el procesamiento real
    de la aplicación. Sirve para que el autoescalado reaccione a la carga."""
    fin = time.time() + CALCULO_MS / 1000
    x = "0"
    while time.time() < fin:
        x = hashlib.sha256(x.encode()).hexdigest()


def ms(t0):
    return round((time.time() - t0) * 1000)


class Rechazo(Exception):
    def __init__(self, codigo, mensaje):
        super().__init__(mensaje)
        self.codigo, self.mensaje = codigo, mensaje


def transferir(c, origen, destino, monto):
    """Transferencia atómica: o se mueven los dos saldos y se registra, o no pasa nada."""
    with c.transaction():
        filas = c.execute("SELECT numero, titular, saldo FROM cuentas WHERE numero IN (%s, %s) ORDER BY numero FOR UPDATE",
                          (origen, destino)).fetchall()
        cuentas = {f[0]: f for f in filas}
        if origen not in cuentas or destino not in cuentas:
            raise Rechazo(404, "cuenta inexistente")
        if cuentas[origen][2] < monto:
            raise Rechazo(409, "fondos insuficientes")
        c.execute("UPDATE cuentas SET saldo = saldo - %s WHERE numero = %s", (monto, origen))
        c.execute("UPDATE cuentas SET saldo = saldo + %s WHERE numero = %s", (monto, destino))
        nuevo = c.execute("INSERT INTO transferencias (origen, destino, monto) VALUES (%s,%s,%s) RETURNING id",
                          (origen, destino, monto)).fetchone()[0]
    return nuevo, cuentas[origen][1]


@app.get("/")
def inicio():
    return jsonify(servicio="API de banca digital · Cooperativa Andina", pod=POD, version=VERSION)


@app.get("/cuentas")
def listar_cuentas():
    """Números de las últimas cuentas creadas (para pruebas)."""
    try:
        asegurar_tablas()
        with pool().connection() as c:
            filas = c.execute("SELECT numero FROM cuentas ORDER BY creada DESC LIMIT 50").fetchall()
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_consulta", detalle=str(e)[:200])
        return jsonify(error="servicio no disponible", pod=POD), 503
    return jsonify(cuentas=[f[0] for f in filas], pod=POD)


@app.get("/cuentas/<numero>")
def saldo(numero):
    t0 = time.time()
    try:
        if simular():
            raise RuntimeError("error simulado")
        trabajo_cpu()
        asegurar_tablas()
        with pool().connection() as c:
            f = c.execute("SELECT numero, titular, saldo FROM cuentas WHERE numero = %s", (numero,)).fetchone()
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_consulta_saldo", detalle=str(e)[:200], ms=ms(t0))
        return jsonify(error="servicio no disponible", pod=POD), 503
    if not f:
        log("WARN", "cuenta_inexistente", cuenta=proteger(numero), ms=ms(t0))
        return jsonify(error="cuenta inexistente"), 404
    log("INFO", "consulta_saldo", cuenta=proteger(f[0]), titular=proteger(f[1]), saldo_bs=f[2], ms=ms(t0))
    return jsonify(cuenta=f[0], titular=f[1], saldo_bs=float(f[2]), pod=POD)


@app.post("/cuentas/demo")
def demo_cuentas():
    """Crea N cuentas de prueba con datos ficticios y saldo inicial."""
    n = min(int(request.args.get("n", "20")), 500)
    nombres = ["Ana Rojas", "Luis Vaca", "María Suárez", "Jorge Áñez", "Carla Justiniano", "Pedro Montaño", "Rosa Saucedo", "Diego Peña"]
    try:
        asegurar_tablas()
        with pool().connection() as c, c.transaction():
            for _ in range(n):
                c.execute("INSERT INTO cuentas (numero, titular, ci, saldo) VALUES (%s,%s,%s,%s) ON CONFLICT DO NOTHING",
                          (str(random.randint(10**9, 10**10 - 1)), random.choice(nombres),
                           str(random.randint(1_000_000, 9_999_999)), Decimal(random.randint(500, 20000))))
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_crear_cuentas", detalle=str(e)[:200])
        return jsonify(error="servicio no disponible", pod=POD), 503
    log("INFO", "cuentas_creadas", cantidad=n)
    return jsonify(creadas=n, pod=POD), 201


@app.post("/transferencias")
def crear_transferencia():
    t0 = time.time()
    p = request.get_json(silent=True) or {}
    try:
        origen, destino = str(p["origen"]), str(p["destino"])
        monto = Decimal(str(p["monto"])).quantize(Decimal("0.01"))
        if monto <= 0 or origen == destino:
            raise ValueError
    except (KeyError, ValueError, InvalidOperation):
        log("WARN", "transferencia_invalida")
        return jsonify(error="datos inválidos: origen, destino distintos y monto positivo"), 400
    try:
        if simular():
            raise RuntimeError("error simulado")
        asegurar_tablas()
        with pool().connection() as c:
            nuevo, titular = transferir(c, origen, destino, monto)
    except Rechazo as r:
        log("WARN", "transferencia_rechazada", motivo=r.mensaje, origen=proteger(origen), destino=proteger(destino), monto_bs=monto, ms=ms(t0))
        return jsonify(error=r.mensaje), r.codigo
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_transferencia", detalle=str(e)[:200], ms=ms(t0))
        return jsonify(error="servicio no disponible", pod=POD), 503
    log("INFO", "transferencia_realizada", id=nuevo, origen=proteger(origen), titular_origen=proteger(titular),
        destino=proteger(destino), monto_bs=monto, ms=ms(t0))
    return jsonify(id=nuevo, pod=POD), 201


@app.post("/transferencias/demo")
def demo_transferencias():
    """Hace N transferencias aleatorias de montos pequeños entre cuentas existentes."""
    n = min(int(request.args.get("n", "5")), 200)
    hechas = 0
    try:
        asegurar_tablas()
        with pool().connection() as c:
            numeros = [f[0] for f in c.execute("SELECT numero FROM cuentas ORDER BY random() LIMIT 50").fetchall()]
            if len(numeros) < 2:
                return jsonify(error="primero cree cuentas con POST /cuentas/demo"), 409
            for _ in range(n):
                o, d = random.sample(numeros, 2)
                monto = Decimal(random.randint(1, 50))
                try:
                    nuevo, titular = transferir(c, o, d, monto)
                    hechas += 1
                    log("INFO", "transferencia_realizada", id=nuevo, origen=proteger(o), titular_origen=proteger(titular),
                        destino=proteger(d), monto_bs=monto, ms=0)
                except Rechazo:
                    pass
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_transferencia", detalle=str(e)[:200])
        return jsonify(error="servicio no disponible", pod=POD), 503
    return jsonify(realizadas=hechas, pod=POD), 201


@app.get("/transferencias/resumen")
def resumen():
    """Totales para verificar la integridad y medir pérdidas tras una restauración.
    La suma de todos los saldos no cambia con las transferencias: si cambia, hay datos inconsistentes."""
    try:
        asegurar_tablas()
        with pool().connection() as c:
            total, ultima = c.execute("SELECT count(*), max(creada) FROM transferencias").fetchone()
            cuentas, saldos = c.execute("SELECT count(*), coalesce(sum(saldo), 0) FROM cuentas").fetchone()
    except Exception as e:  # noqa: BLE001
        log("ERROR", "error_consulta", detalle=str(e)[:200])
        return jsonify(error="servicio no disponible", pod=POD), 503
    return jsonify(transferencias=total, ultima_transferencia=ultima.isoformat() if ultima else None,
                   cuentas=cuentas, suma_saldos_bs=float(saldos), pod=POD)


@app.get("/health")
def health():
    if not estado["salud_ok"]:
        return jsonify(estado="sin salud", pod=POD), 500
    return jsonify(estado="ok", pod=POD)


@app.get("/ready")
def ready():
    if time.time() - INICIO < ARRANQUE_SEG:
        return jsonify(estado="arrancando", pod=POD), 503
    try:
        with pool().connection(timeout=2) as c:
            c.execute("SELECT 1")
    except Exception as e:  # noqa: BLE001
        log("WARN", "bd_no_disponible", detalle=str(e)[:200])
        return jsonify(estado="sin base de datos", pod=POD), 503
    return jsonify(estado="lista", pod=POD)


@app.post("/romper")
def romper():
    estado["salud_ok"] = False
    log("WARN", "salud_rota_manual")
    return jsonify(pod=POD, accion="la sonda de vida fallará desde ahora")


@app.post("/apagar")
def apagar():
    log("ERROR", "apagado_forzado")
    threading.Timer(0.5, lambda: os._exit(3)).start()
    return jsonify(pod=POD, accion="el proceso terminará en 0,5 s")


@app.post("/memoria")
def memoria():
    mb = int(request.args.get("mb", "100"))
    log("WARN", "reserva_memoria", mb=mb)
    reserva.append(b"x" * (mb * 1024 * 1024))
    return jsonify(pod=POD, reservado_mb=sum(len(r) for r in reserva) // (1024 * 1024))


log("INFO", "inicio_aplicacion", mascarar_datos=MASCARAR, error_rate=ERROR_RATE)

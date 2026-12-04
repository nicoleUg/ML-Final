"""Inference service. Load the project-trained pipeline once at startup."""
import argparse
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
import hmac
from ipaddress import ip_address
import json
import math
import os
from pathlib import Path
import sqlite3
from time import monotonic
from uuid import UUID

import joblib
import pandas as pd

from config import api_token
from curing import CuringCatalog

ROOT = Path(__file__).resolve().parent
BOLIVIA = timezone(timedelta(hours=-4))
MAX_BODY_BYTES = 8192
ESTIMATES_PER_MINUTE = 120
ESTIMATES_PER_CLIENT = 12


def validate(mix, ranges, allow_low_aggregates=False):
    if not isinstance(mix, dict) or mix.keys() != ranges.keys():
        raise ValueError("Incluye exactamente los ocho campos de la mezcla.")
    below_training_range = []
    for field, (low, high) in ranges.items():
        value = mix[field]
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise ValueError(f"{field} debe estar entre {low:g} y {high:g}.")
        if low <= value <= high:
            continue
        if allow_low_aggregates and field in ("coarse_aggregate", "fine_aggregate") and 0 <= value < low:
            below_training_range.append(field)
            continue
        raise ValueError(f"{field} debe estar entre {low:g} y {high:g}.")
    if not float(mix["age"]).is_integer():
        raise ValueError("La edad debe expresarse en días enteros.")
    return below_training_range


def serve(host, port, artifact, database, token):
    model = joblib.load(artifact)
    curing = CuringCatalog()
    schema = {key: model[key] for key in ("features", "ranges", "model", "version")}
    behind_render = os.environ.get("RENDER") == "true"
    window = None
    remaining = ESTIMATES_PER_MINUTE
    client_counts = {}

    def estimate(mix, allow_low):
        warnings = validate(mix, schema["ranges"], allow_low_aggregates=allow_low)
        frame = pd.DataFrame([mix], columns=schema["features"])
        mpa = float(model["pipeline"].predict(frame)[0])
        if not math.isfinite(mpa):
            raise RuntimeError("La predicción no es finita.")
        result = {"mpa": round(mpa, 3)}
        if warnings:
            result["below_training_range"] = warnings
        return result

    with sqlite3.connect(database) as db:
        db.execute("""
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY, source TEXT NOT NULL, status INTEGER NOT NULL,
                payload TEXT NOT NULL, received REAL NOT NULL, interval INTEGER
            )
        """)

        class Handler(BaseHTTPRequestHandler):
            def authorized(self):
                actual = self.headers.get("Authorization", "").encode("utf-8")
                expected = f"Bearer {token}".encode("utf-8")
                if token and hmac.compare_digest(actual, expected):
                    return True
                self.reply(401, {"error": "La clave de acceso del servicio es incorrecta o falta."})
                return False

            def reply(self, status, data, retry_after=None):
                body = json.dumps(data, ensure_ascii=False, allow_nan=False).encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                if retry_after is not None:
                    self.send_header("Retry-After", str(retry_after))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def do_GET(self):
                if self.path == "/health":
                    return self.reply(200, {"status": "ok"})
                if self.path == "/curing-designs":
                    return self.reply(200, curing.options())
                demo = self.path == "/demo"
                if not demo and not self.authorized():
                    return
                if not demo and self.path != "/state":
                    return self.reply(404, {"error": "Ruta desconocida."})
                latest = db.execute("""
                    SELECT status, payload, received, interval FROM events
                    WHERE source='simulated' ORDER BY rowid DESC LIMIT 1
                """).fetchone()
                simulations = db.execute("""
                    SELECT payload FROM events WHERE source='simulated' AND status=200
                    ORDER BY rowid DESC LIMIT 30
                """).fetchall()
                generator = {"state": "waiting"}
                if latest:
                    status, payload, received, interval = latest
                    stopped = datetime.now().timestamp() - received > 2 * interval + 2
                    generator = {
                        "state": "paused" if stopped else "running" if status == 200 else "invalid",
                    }
                    if status != 200:
                        generator["error"] = "El generador envió una mezcla inválida." if demo else json.loads(payload).get("error")
                if demo:
                    history = []
                    for (payload,) in simulations:
                        entry = json.loads(payload)
                        history.append({"mpa": entry["mpa"], "time": entry["time"]})
                    return self.reply(200, {"generator": generator, "history": history})
                records = db.execute(
                    "SELECT payload FROM events WHERE status=200 ORDER BY rowid DESC LIMIT 30"
                ).fetchall()
                self.reply(200, {**schema, "history": [json.loads(row[0]) for row in records],
                                 "latest_simulation": json.loads(simulations[0][0]) if simulations else None,
                                 "generator": generator})

            def read_request(self):
                lengths = self.headers.get_all("Content-Length") or []
                if not lengths:
                    self.reply(411, {"error": "La solicitud debe indicar el tamaño del JSON."})
                    return None
                try:
                    if len(lengths) != 1 or self.headers.get("Transfer-Encoding"):
                        raise ValueError
                    length = int(lengths[0])
                    if length > MAX_BODY_BYTES:
                        self.reply(413, {"error": "La solicitud supera el tamaño permitido."})
                        return None
                    if length <= 0:
                        raise ValueError
                    data = json.loads(self.rfile.read(length))
                    if not isinstance(data, dict):
                        raise ValueError
                    return data
                except (ValueError, RecursionError, TimeoutError):
                    self.reply(400, {"error": "Se requiere un objeto JSON válido."})
                    return None

            def public_request(self):
                nonlocal window, remaining
                now = int(monotonic())
                minute = now // 60
                if minute != window:
                    window, remaining = minute, ESTIMATES_PER_MINUTE
                    client_counts.clear()
                client = self.client_address[0]
                if behind_render:
                    try:
                        client = str(ip_address(self.headers.get("CF-Connecting-IP", "")))
                    except ValueError:
                        pass
                count = client_counts.get(client, 0)
                if remaining <= 0 or count >= ESTIMATES_PER_CLIENT:
                    return self.reply(429, {"error": "Demasiadas solicitudes. Espera un momento e intenta de nuevo."},
                                      retry_after=60 - now % 60)
                remaining -= 1
                client_counts[client] = count + 1
                request = self.read_request()
                if request is None:
                    return
                if self.path == "/compare-curing":
                    return self.reply(*curing.compare(request))
                try:
                    result = estimate(request.get("mix"), request.get("allow_low_aggregates") is True)
                except ValueError as error:
                    return self.reply(422, {"error": str(error)})
                self.reply(200, result)

            def do_POST(self):
                if self.path in ("/estimate", "/compare-curing"):
                    return self.public_request()
                sources = {"/predict": "manual", "/simulate": "simulated"}
                source = sources.get(self.path)
                if source is None:
                    return self.reply(404, {"error": "Ruta desconocida."})
                if not self.authorized():
                    return
                request = self.read_request()
                if request is None:
                    return
                try:
                    record_id = str(UUID(request["id"]))
                except (ValueError, KeyError, TypeError, AttributeError):
                    return self.reply(400, {"error": "Se requiere un objeto JSON con un ID UUID."})
                key = f"{source}:{record_id}"
                cached = db.execute("SELECT status, payload FROM events WHERE id=?", (key,)).fetchone()
                if cached:
                    return self.reply(cached[0], json.loads(cached[1]))
                now = datetime.now(BOLIVIA)
                interval = request.get("interval", 5)
                status = 200
                result = {"id": record_id, "source": source, "time": now.isoformat(timespec="seconds")}
                try:
                    if source == "simulated" and (type(interval) is not int or not 4 <= interval <= 10):
                        raise ValueError("El intervalo debe ser un entero entre 4 y 10 segundos.")
                    mix = request.get("mix")
                    result.update(estimate(
                        mix,
                        source == "manual" and request.get("allow_low_aggregates") is True,
                    ))
                    result.update(mix=mix, model=schema["model"], version=schema["version"])
                except ValueError as error:
                    status = 422
                    result["error"] = str(error)
                with db:
                    db.execute("INSERT INTO events VALUES (?, ?, ?, ?, ?, ?)", (
                        key, source, status, json.dumps(result), now.timestamp(),
                        interval if type(interval) is int and 4 <= interval <= 10 else 5,
                    ))
                self.reply(status, result)

        class Server(HTTPServer):
            def get_request(self):
                socket, address = super().get_request()
                socket.settimeout(5)
                return socket, address

        with Server((host, port), Handler) as server:
            print(f"{schema['model']} ({schema['version']}) en http://{host}:{port}", flush=True)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default=8000, type=int)
    parser.add_argument("--model", type=Path, default=ROOT / "artifacts" / "model.joblib")
    parser.add_argument("--db", type=Path, default=ROOT / "history.sqlite3")
    args = parser.parse_args()
    token = api_token()
    if os.environ.get("RENDER") == "true" and not token:
        parser.error("Configura CONCRETO_API_TOKEN antes de publicar el servicio.")
    serve(args.host, args.port, args.model, args.db, token)

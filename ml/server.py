"""Inference service. Load the project-trained pipeline once at startup."""
import argparse
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
import hmac
import json
import math
import os
from pathlib import Path
import sqlite3
from uuid import UUID

import joblib
import pandas as pd

ROOT = Path(__file__).resolve().parent
BOLIVIA = timezone(timedelta(hours=-4))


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
    schema = {key: model[key] for key in ("features", "ranges", "model", "version")}
    with sqlite3.connect(database) as db:
        db.execute("""
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY, source TEXT NOT NULL, status INTEGER NOT NULL,
                payload TEXT NOT NULL, received REAL NOT NULL, interval INTEGER
            )
        """)

        class Handler(BaseHTTPRequestHandler):
            def authorized(self):
                if not token:
                    return True
                actual = self.headers.get("Authorization", "").encode("utf-8")
                expected = f"Bearer {token}".encode("utf-8")
                if hmac.compare_digest(actual, expected):
                    return True
                self.reply(401, {"error": "La clave de acceso del servicio es incorrecta o falta."})
                return False

            def reply(self, status, data):
                body = json.dumps(data, ensure_ascii=False, allow_nan=False).encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def do_GET(self):
                if self.path == "/health":
                    return self.reply(200, {"status": "ok"})
                if not self.authorized():
                    return
                if self.path != "/state":
                    return self.reply(404, {"error": "Ruta desconocida."})
                records = db.execute(
                    "SELECT payload FROM events WHERE status=200 ORDER BY rowid DESC LIMIT 30"
                ).fetchall()
                latest = db.execute("""
                    SELECT status, payload, received, interval FROM events
                    WHERE source='simulated' ORDER BY rowid DESC LIMIT 1
                """).fetchone()
                latest_prediction = db.execute("""
                    SELECT payload FROM events WHERE source='simulated' AND status=200
                    ORDER BY rowid DESC LIMIT 1
                """).fetchone()
                generator = {"state": "waiting"}
                if latest:
                    status, payload, received, interval = latest
                    stopped = datetime.now().timestamp() - received > 2 * interval + 2
                    generator = {
                        "state": "paused" if stopped else "running" if status == 200 else "invalid",
                        "error": json.loads(payload).get("error"),
                    }
                self.reply(200, {**schema, "history": [json.loads(row[0]) for row in records],
                                 "latest_simulation": json.loads(latest_prediction[0]) if latest_prediction else None,
                                 "generator": generator})

            def do_POST(self):
                sources = {"/predict": "manual", "/simulate": "simulated"}
                source = sources.get(self.path)
                if source is None:
                    return self.reply(404, {"error": "Ruta desconocida."})
                if not self.authorized():
                    return
                if self.headers.get("Content-Length") is None:
                    self.close_connection = True
                    return self.reply(411, {"error": "La solicitud debe indicar el tamaño del JSON."})
                try:
                    length = int(self.headers.get("Content-Length", 0))
                    if not 0 < length <= 8192:
                        raise ValueError
                    request = json.loads(self.rfile.read(length))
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
                    below_training_range = validate(
                        mix,
                        schema["ranges"],
                        allow_low_aggregates=source == "manual" and request.get("allow_low_aggregates") is True,
                    )
                    frame = pd.DataFrame([mix], columns=schema["features"])
                    mpa = float(model["pipeline"].predict(frame)[0])
                    if not math.isfinite(mpa):
                        raise RuntimeError("La predicción no es finita.")
                    result.update(mpa=round(mpa, 3), mix=mix, model=schema["model"],
                                  version=schema["version"])
                    if below_training_range:
                        result["below_training_range"] = below_training_range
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
    token = os.environ.get("CONCRETO_API_TOKEN", "").strip()
    if os.environ.get("RENDER") == "true" and not token:
        parser.error("Configura CONCRETO_API_TOKEN antes de publicar el servicio.")
    serve(args.host, args.port, args.model, args.db, token)

"""Send complete training recipes without independently randomizing ingredients."""
import argparse
import csv
import json
from pathlib import Path
import random
import time
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener
from urllib.parse import urlsplit
from uuid import uuid4

from config import api_token

DEFAULT_RECIPES = Path(__file__).resolve().parent / "artifacts" / "recipes.csv"


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = build_opener(NoRedirects())


def send(url, record, token):
    headers = {"Content-Type": "application/json", "Authorization": f"Bearer {token}"}
    request = Request(url.rstrip("/") + "/simulate", json.dumps(record).encode(), headers)
    try:
        with OPENER.open(request, timeout=75) as response:
            prediction = json.load(response)
            return "válido", f"{prediction['time']} | {prediction['mpa']:.2f} MPa"
    except HTTPError as error:
        with error:
            if 300 <= error.code < 400:
                raise SystemExit("Usa la URL directa del servicio, sin redirecciones.")
            if error.code in (401, 403):
                raise SystemExit("El servicio rechazó la autenticación del generador.")
            if error.code >= 500 or error.code == 429:
                raise
            if error.code != 422:
                raise SystemExit(f"El servicio rechazó la solicitud (HTTP {error.code}).")
            try:
                reason = json.load(error).get("error")
            except (ValueError, AttributeError, OSError):
                reason = None
            if not isinstance(reason, str) or token in reason:
                reason = "El servicio rechazó la validación de la mezcla."
            return "rechazado", f"HTTP 422 | {reason}"


def run(args):
    token = api_token()
    if not token:
        raise SystemExit("Configura CONCRETO_API_TOKEN en .env o en el entorno.")
    target = urlsplit(args.url)
    if target.scheme != "https" and not (
        target.scheme == "http" and target.hostname in ("localhost", "127.0.0.1", "::1")
    ):
        raise SystemExit("Usa HTTPS para el generador fuera de localhost.")
    with args.recipes.open(newline="", encoding="utf-8") as source:
        recipes = [{key: float(value) for key, value in row.items()} for row in csv.DictReader(source)]
    rng = random.Random(args.seed)
    pending = None
    sent = 0
    while not args.count or sent < args.count:
        start = time.monotonic()
        if pending is None:
            mix = rng.choice(recipes).copy()
            if args.invalid_at == sent + 1:
                mix["water"] = -1
            pending = {"id": str(uuid4()), "mix": mix, "interval": args.interval}
        try:
            status, detail = send(args.url, pending, token)
            pending = None
            sent += 1
            print(f"Envío {sent} {status} | {detail}", flush=True)
        except (URLError, TimeoutError, OSError, ValueError):
            print("Conexión interrumpida. Se reintentará el mismo registro.", flush=True)
        if not args.count or sent < args.count:
            time.sleep(max(0, args.interval - (time.monotonic() - start)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8000")
    parser.add_argument("--interval", type=int, choices=range(4, 11), default=5)
    parser.add_argument("--recipes", type=Path, default=DEFAULT_RECIPES)
    parser.add_argument("--seed", type=int)
    parser.add_argument("--count", type=int, default=0, help="0 ejecuta el generador continuamente")
    parser.add_argument("--invalid-at", type=int, help="número de envío inválido para la demo")
    args = parser.parse_args()
    try:
        run(args)
    except KeyboardInterrupt:
        print("Generador detenido.")

"""Send complete training recipes without independently randomizing ingredients."""
import argparse
import csv
import json
import os
from pathlib import Path
import random
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

DEFAULT_RECIPES = Path(__file__).resolve().parent / "artifacts" / "recipes.csv"


def send(url, record):
    headers = {"Content-Type": "application/json"}
    token = os.environ.get("CONCRETO_API_TOKEN", "").strip()
    if token:
        if not url.startswith("https://"):
            raise SystemExit("Usa HTTPS para enviar la clave del servicio.")
        headers["Authorization"] = f"Bearer {token}"
    request = Request(url.rstrip("/") + "/simulate", json.dumps(record).encode(), headers)
    try:
        with urlopen(request, timeout=45 if token else 3) as response:
            prediction = json.load(response)
            print(f"{prediction['time']} | {prediction['mpa']:.2f} MPa", flush=True)
    except HTTPError as error:
        if error.code == 401:
            raise SystemExit("Revisa CONCRETO_API_TOKEN en esta terminal.")
        if error.code >= 500:
            raise
        print(f"HTTP {error.code} | {json.load(error)['error']}", flush=True)


def run(args):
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
            send(args.url, pending)
            pending = None
            sent += 1
        except (URLError, TimeoutError, OSError) as error:
            print(f"Conexión interrumpida, se reintentará el mismo registro: {error}", flush=True)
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

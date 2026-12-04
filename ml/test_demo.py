"""Exercise the real service and generator over HTTP with a temporary database."""
import csv
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

from server import validate

ROOT = Path(__file__).resolve().parent


class DemoTest(unittest.TestCase):
    def test_low_aggregates_require_explicit_opt_in(self):
        ranges = {"coarse_aggregate": (801, 1125), "fine_aggregate": (594, 992.6),
                  "water": (121.75, 246.9), "age": (1, 365)}
        mix = {"coarse_aggregate": 750, "fine_aggregate": 500, "water": 150, "age": 28}
        with self.assertRaises(ValueError):
            validate(mix, ranges)
        self.assertEqual(validate(mix, ranges, allow_low_aggregates=True),
                         ["coarse_aggregate", "fine_aggregate"])
        for field, invalid in (("coarse_aggregate", -1), ("fine_aggregate", 1000), ("water", 100)):
            with self.assertRaises(ValueError):
                validate({**mix, field: invalid}, ranges, allow_low_aggregates=True)

    def test_manual_stream_invalid_pause_resume(self):
        with TemporaryDirectory() as temp, socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
            reservation.close()
            base = f"http://127.0.0.1:{port}"
            environment = {key: value for key, value in os.environ.items()
                           if key not in ("RENDER", "CONCRETO_API_TOKEN")}

            def call(path, data=None, token=None):
                headers = {"Content-Type": "application/json"}
                if token:
                    headers["Authorization"] = f"Bearer {token}"
                request = Request(base + path, None if data is None else json.dumps(data).encode(),
                                  headers)
                with urlopen(request, timeout=2) as response:
                    return json.load(response)

            def wait_for(check, timeout=20):
                deadline = time.monotonic() + timeout
                while time.monotonic() < deadline:
                    try:
                        if check(call("/state")):
                            return
                    except (URLError, TimeoutError):
                        pass
                    time.sleep(0.15)
                self.fail("El servicio no alcanzó el estado esperado.")

            def generator(*options):
                return subprocess.Popen([
                    sys.executable, str(ROOT / "generator.py"), "--url", base,
                    "--interval", "5", "--seed", "42", *options,
                ], env=environment)

            command = [
                sys.executable, str(ROOT / "server.py"), "--port", str(port),
                "--db", str(Path(temp) / "test.sqlite3"),
            ]
            token = secrets.token_urlsafe(32)
            with subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                  env={**environment, "RENDER": "true", "CONCRETO_API_TOKEN": token}) as secured:
                try:
                    deadline = time.monotonic() + 20
                    while time.monotonic() < deadline:
                        try:
                            self.assertEqual(call("/health"), {"status": "ok"})
                            break
                        except URLError:
                            time.sleep(0.15)
                    else:
                        self.fail("El servicio autenticado no arrancó.")
                    with self.assertRaises(HTTPError) as unauthorized:
                        call("/state")
                    self.assertEqual(unauthorized.exception.code, 401)
                    unauthorized.exception.close()
                    self.assertEqual(call("/state", token=token)["model"], "Gradient Boosting")
                    mix = {"cement": 540, "slag": 0, "fly_ash": 0, "water": 162,
                           "superplasticizer": 2.5, "coarse_aggregate": 1055,
                           "fine_aggregate": 676, "age": 28}
                    prediction = call("/predict", {"id": str(uuid4()), "mix": mix}, token)
                    self.assertGreater(prediction["mpa"], 0)
                finally:
                    secured.terminate()
                    secured.wait(timeout=5)
            command[-1] = str(Path(temp) / "demo.sqlite3")
            service = subprocess.Popen(command, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL, env=environment)
            try:
                wait_for(lambda state: state["generator"]["state"] == "waiting")
                with (ROOT / "artifacts" / "recipes.csv").open(newline="") as source:
                    mix = {key: float(value) for key, value in next(csv.DictReader(source)).items()}
                record = {"id": str(uuid4()), "mix": mix}
                prediction = call("/predict", record)
                self.assertGreater(prediction["mpa"], 0)
                self.assertEqual(prediction["source"], "manual")
                self.assertEqual(call("/predict", record), prediction)
                self.assertEqual(len(call("/state")["history"]), 1)

                with generator("--count", "3") as original:
                    self.assertEqual(original.wait(timeout=18), 0)
                state = call("/state")
                self.assertEqual(state["generator"]["state"], "running")
                simulations = [entry for entry in state["history"] if entry["source"] == "simulated"]
                self.assertEqual(len({entry["id"] for entry in simulations}), 3)
                self.assertTrue(all(entry["time"].endswith("-04:00") for entry in simulations))

                with generator("--count", "1", "--invalid-at", "1") as invalid:
                    self.assertEqual(invalid.wait(timeout=6), 0)
                state = call("/state")
                self.assertEqual(state["generator"]["state"], "invalid")
                self.assertIn("water", state["generator"]["error"])
                self.assertEqual(len(state["history"]), 4)
                with self.assertRaises(HTTPError) as response:
                    call("/predict", {"id": str(uuid4()), "mix": {**mix, "age": 2.5}})
                self.assertEqual(response.exception.code, 422)
                response.exception.close()

                wait_for(lambda state: state["generator"]["state"] == "paused", timeout=15)
                with generator("--count", "1") as resumed:
                    self.assertEqual(resumed.wait(timeout=6), 0)
                state = call("/state")
                self.assertEqual(state["generator"]["state"], "running")
                self.assertEqual(len(state["history"]), 5)
            finally:
                service.terminate()
                service.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()

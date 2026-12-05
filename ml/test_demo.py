"""Exercise the real service and generator over HTTP with a temporary database."""
import csv
from io import BytesIO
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
from unittest.mock import Mock, patch
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

import joblib
import pandas as pd

from config import api_token
from generator import send
from server import PredictionError, predict_strength, validate

ROOT = Path(__file__).resolve().parent


class DemoTest(unittest.TestCase):
    def test_rejected_send_without_json_still_counts_as_rejected(self):
        with patch("generator.OPENER.open", side_effect=HTTPError(
            "http://127.0.0.1/simulate", 422, "Unprocessable Content", None, BytesIO(b"error"),
        )):
            status, detail = send("http://127.0.0.1", {}, "test-token")
        self.assertEqual(status, "rechazado")
        self.assertIn("HTTP 422", detail)

    def test_token_environment_overrides_dotenv(self):
        with TemporaryDirectory() as temp, patch.dict(os.environ, {}, clear=True):
            path = Path(temp) / ".env"
            path.write_text("CONCRETO_API_TOKEN=file-value\n", encoding="utf-8")
            with patch("config.ENV_FILE", path):
                self.assertEqual(api_token(), "file-value")
                os.environ["CONCRETO_API_TOKEN"] = "environment-value"
                self.assertEqual(api_token(), "environment-value")

    def test_validation_and_numerical_failure(self):
        mix = {"coarse_aggregate": 725.2, "water": 266.3, "age": 28, "slag": 0}
        validate(mix, list(mix))
        for field, invalid in (("coarse_aggregate", -1), ("water", "266.3"),
                               ("water", float("nan")), ("water", float("inf")),
                               ("water", True), ("age", 0), ("age", 7.5)):
            with self.assertRaises(ValueError):
                validate({**mix, field: invalid}, list(mix))
        with patch("server.pd.DataFrame") as frame:
            model = {"features": list(mix), "pipeline": Mock()}
            model["pipeline"].predict.return_value = [float("nan")]
            with self.assertRaises(PredictionError):
                predict_strength(model, mix)
            frame.assert_called_once_with([mix], columns=list(mix))

    def test_manual_stream_invalid_pause_resume(self):
        with TemporaryDirectory() as temp, socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
            reservation.close()
            base = f"http://127.0.0.1:{port}"
            environment = {key: value for key, value in os.environ.items()
                           if key not in ("RENDER", "CONCRETO_API_TOKEN")}
            token = secrets.token_urlsafe(32)
            environment["CONCRETO_API_TOKEN"] = token
            environment["TOMORROW_API_KEY"] = ""
            environment["PYTHONIOENCODING"] = "utf-8"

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
                        if check(call("/state", token=token)):
                            return
                    except (URLError, TimeoutError):
                        pass
                    time.sleep(0.15)
                self.fail("El servicio no alcanzó el estado esperado.")

            def generator(*options):
                return subprocess.Popen([
                    sys.executable, str(ROOT / "generator.py"), "--url", base,
                    "--interval", "5", "--seed", "42", *options,
                ], env=environment, cwd=temp, stdout=subprocess.PIPE, text=True, encoding="utf-8")

            command = [
                sys.executable, str(ROOT / "server.py"), "--port", str(port),
                "--db", str(Path(temp) / "test.sqlite3"),
            ]
            service = subprocess.Popen(command, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL, env=environment, cwd=temp)
            try:
                wait_for(lambda state: state["generator"]["state"] == "waiting")
                self.assertEqual(call("/health"), {"status": "ok"})
                with self.assertRaises(HTTPError) as unavailable:
                    call("/weather", {"mode": "current", "latitude": -17.382, "longitude": -66.16})
                self.assertEqual(unavailable.exception.code, 503)
                self.assertEqual(json.load(unavailable.exception)["code"], "weather_not_configured")
                unavailable.exception.close()
                self.assertEqual(len(call("/curing-designs")["designs"]), 8)
                comparison = {"design": "I_II_objetivo", "age_days": 28,
                              "regime_a": "10c_50rh", "regime_b": "20c_50rh"}
                measured = call("/compare-curing", comparison)
                self.assertEqual(measured["kind"], "measured")
                self.assertAlmostEqual(measured["regimes"][0]["mpa"], 29.96453)
                self.assertAlmostEqual(measured["regimes"][1]["mpa"], 22.930285)
                self.assertAlmostEqual(measured["difference_mpa"], -7.034245)
                for updates, status in (({"regime_b": "invalid"}, 422),
                                        ({"age_days": 365}, 404),
                                        ({"design": "CSA_A_objetivo"}, 404)):
                    with self.assertRaises(HTTPError) as rejected:
                        call("/compare-curing", {**comparison, **updates})
                    self.assertEqual(rejected.exception.code, status)
                    rejected.exception.close()
                for path, body in (("/state", None), ("/simulate", {}), ("/predict", {})):
                    with self.assertRaises(HTTPError) as unauthorized:
                        call(path, body)
                    self.assertEqual(unauthorized.exception.code, 401)
                    unauthorized.exception.close()
                self.assertEqual(call("/state", token=token)["model"], "Gradient Boosting")
                with (ROOT / "artifacts" / "recipes.csv").open(newline="") as source:
                    mix = {key: float(value) for key, value in next(csv.DictReader(source)).items()}
                self.assertEqual(set(call("/estimate", {"mix": mix})), {"mpa"})
                with self.assertRaises(HTTPError) as oversized:
                    call("/estimate", {"padding": "0" * 8192})
                self.assertEqual(oversized.exception.code, 413)
                oversized.exception.close()
                outside = {**mix, "water": 266.3, "coarse_aggregate": 725.2}
                result = call("/estimate", {"mix": outside})
                self.assertEqual(call("/estimate", {"mix": outside, "allow_low_aggregates": False}), result)
                model = joblib.load(ROOT / "artifacts" / "model.joblib")
                direct = model["pipeline"].predict(pd.DataFrame([outside], columns=model["features"]))[0]
                self.assertEqual(result["mpa"], round(float(direct), 3))
                self.assertEqual([(w["field"], w["value"], w["unit"]) for w in result["out_of_training_range"]],
                                 [("water", 266.3, "L"), ("coarse_aggregate", 725.2, "kg")])
                for value, status in ((-1, 422), (1e100, 503)):
                    with self.assertRaises(HTTPError) as rejected:
                        call("/estimate", {"mix": {**outside, "water": value}})
                    self.assertEqual(rejected.exception.code, status)
                    self.assertNotIn("mpa", json.load(rejected.exception))
                    rejected.exception.close()
                self.assertEqual(call("/state", token=token)["history"], [])
                self.assertEqual(call("/demo")["history"], [])
                for _ in range(25):
                    try:
                        call("/estimate", {"mix": mix})
                    except HTTPError as limited:
                        self.assertEqual(limited.code, 429)
                        self.assertIn("Retry-After", limited.headers)
                        limited.close()
                        break
                else:
                    self.fail("El límite de frecuencia no se aplicó.")
                record = {"id": str(uuid4()), "mix": mix}
                prediction = call("/predict", record, token)
                self.assertGreater(prediction["mpa"], 0)
                self.assertEqual(prediction["source"], "manual")
                self.assertEqual(call("/predict", record, token), prediction)
                self.assertEqual(len(call("/state", token=token)["history"]), 1)

                with generator("--count", "3", "--invalid-at", "2") as original:
                    try:
                        wait_for(lambda state: state["generator"]["state"] == "running")
                        first = call("/demo")
                        self.assertEqual(len(first["history"]), 1)
                        wait_for(lambda state: state["generator"]["state"] == "invalid", timeout=8)
                        rejected = call("/demo")
                        self.assertIn("Agua", rejected["generator"]["error"])
                        self.assertEqual(rejected["history"], first["history"])
                        output, _ = original.communicate(timeout=9)
                        self.assertEqual(original.returncode, 0)
                    finally:
                        if original.poll() is None:
                            original.terminate()
                            original.wait(timeout=5)
                lines = output.splitlines()
                self.assertEqual(len(lines), 3)
                for line, label in zip(lines, ("Envío 1 válido", "Envío 2 rechazado", "Envío 3 válido")):
                    self.assertTrue(line.startswith(label), line)
                self.assertIn("HTTP 422", lines[1])
                demo = call("/demo")
                self.assertEqual(demo["generator"]["state"], "running")
                self.assertEqual(len(demo["history"]), 2)
                self.assertEqual(demo["history"][1], first["history"][0])
                self.assertNotEqual(demo["history"][0]["time"], first["history"][0]["time"])
                self.assertTrue(all(set(entry) == {"time", "mpa", "mix"} for entry in demo["history"]))
                self.assertTrue(all(set(entry["mix"]) == set(model["features"]) for entry in demo["history"]))
                with self.assertRaises(HTTPError) as response:
                    call("/predict", {"id": str(uuid4()), "mix": {**mix, "age": 2.5}}, token)
                self.assertEqual(response.exception.code, 422)
                response.exception.close()

                wait_for(lambda state: state["generator"]["state"] == "paused", timeout=15)
                with generator("--count", "1") as resumed:
                    resumed.communicate(timeout=6)
                    self.assertEqual(resumed.returncode, 0)
                state = call("/state", token=token)
                self.assertEqual(state["generator"]["state"], "running")
                self.assertEqual(len(state["history"]), 4)
            finally:
                service.terminate()
                service.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()

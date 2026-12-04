"""Exercise the real service and generator over HTTP with a temporary database."""
import csv
import json
from pathlib import Path
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

ROOT = Path(__file__).resolve().parent


class DemoTest(unittest.TestCase):
    def test_manual_stream_invalid_pause_resume(self):
        with TemporaryDirectory() as temp, socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
            reservation.close()
            base = f"http://127.0.0.1:{port}"

            def call(path, data=None):
                request = Request(base + path, None if data is None else json.dumps(data).encode(),
                                  {"Content-Type": "application/json"})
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
                ])

            service = subprocess.Popen([
                sys.executable, str(ROOT / "server.py"), "--port", str(port),
                "--db", str(Path(temp) / "test.sqlite3"),
            ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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

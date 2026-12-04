"""Serve observed lab contrasts, with no extrapolation between designs or ages."""
import json
import math
from pathlib import Path

REGIMES = {
    "10c_50rh": "10 °C / 50 %",
    "20c_50rh": "20 °C / 50 %",
    "23c_97rh": "23 °C / 97 %",
}


class CuringCatalog:
    def __init__(self):
        path = Path(__file__).resolve().parent / "artifacts" / "curing_catalog.json"
        catalog = json.loads(path.read_text(encoding="utf-8"))
        self.designs = {entry["id"]: entry for entry in catalog["designs"]}
        self.results = {(entry["design"], entry["age_days"]): entry["results"]
                        for entry in catalog["groups"]}
        self.source = {"title": "UC Davis / Caltrans, Zhang et al. (2004), Apéndice C",
                       "url": catalog["source"]}
        self.protocol = (
            "La tabla 2.7 documenta una etapa inicial en agua con cal. "
            "La humedad relativa identifica la etapa en aire del régimen de laboratorio."
        )

    def options(self):
        designs = [{**design, "ages_days": sorted(age for key, age in self.results if key == design["id"])}
                   for design in self.designs.values()]
        return {"designs": designs, "regimes": REGIMES}

    def compare(self, request):
        design = request.get("design")
        age = request.get("age_days")
        first = request.get("regime_a")
        second = request.get("regime_b")
        if (not isinstance(first, str) or not isinstance(second, str)
                or first not in REGIMES or second not in REGIMES or first == second):
            return 422, {"error": "Selecciona dos regímenes de laboratorio distintos y válidos."}
        if (not isinstance(design, str) or not design or type(age) not in (int, float)
                or not 0 < age <= 1_000_000 or not math.isfinite(age)):
            return 422, {"error": "Indica un diseño y una edad válida en días."}
        results = self.results.get((design, age), {})
        if first not in results or second not in results:
            return 404, {"error": "Datos insuficientes para comparar esos regímenes con esa mezcla y edad."}
        values = [{"regime": code, "label": REGIMES[code], **results[code]}
                  for code in (first, second)]
        return 200, {
            "kind": "measured", "design": self.designs[design], "age_days": age,
            "regimes": values, "difference_mpa": round(values[1]["mpa"] - values[0]["mpa"], 8),
            "source": self.source,
            "limitations": [
                self.protocol,
                "Promedios de pares ensayados para esta mezcla y edad. "
                "Los valores se limitan al laboratorio y no son predicciones para obra.",
                "Cuando cambian temperatura y humedad, la diferencia corresponde al régimen completo. "
                "El clima actual se presenta como contexto.",
            ],
        }

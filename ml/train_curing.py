"""Reproduce the Caltrans pilot using one observation per published pair."""
import argparse
from collections import Counter
from itertools import combinations
import json
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import GradientBoostingRegressor
from sklearn.impute import SimpleImputer
from sklearn.linear_model import Ridge
from sklearn.model_selection import LeaveOneGroupOut
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

ROOT = Path(__file__).resolve().parent.parent
REGIMES = {(10, 50): "10c_50rh", (20, 50): "20c_50rh", (23, 97): "23c_97rh"}
MASSES = ["cemento", "ceniza_volante", "agregado_grueso", "agregado_fino", "agua"]
MASS_COLUMNS = [f"{name}_kg_m3_apendice_b" for name in MASSES]
RATIO = "relacion_agua_cemento_apendice_b"
TARGET = "media_publicada_mpa"
GROUP = "familia_cemento"
DESIGN = "id_dosificacion"
AGE = "edad_comparable_dias"
SOURCE = "https://ucprc.ucdavis.edu/pdf/Goal%204%20Lab%20Strength.pdf"


def prepare(directory):
    raw = pd.read_csv(directory / "resultados_por_par.csv")
    mixes = pd.read_csv(directory / "dosificaciones.csv")
    specimens = pd.read_csv(directory / "ensayos_individuales.csv")
    paired = specimens.groupby("id_par").size()
    if (len(paired) != len(raw) or not paired.eq(2).all()
            or not raw.id_par.is_unique or set(paired.index) != set(raw.id_par)):
        raise ValueError("Cada par publicado debe corresponder a dos probetas.")
    excluded = raw.loc[raw.elegible_piloto != "si"]
    frame = raw.loc[raw.elegible_piloto == "si"].merge(
        mixes[[DESIGN, GROUP, RATIO, *MASS_COLUMNS, "pagina_impresa_apendice_b"]]
        .rename(columns={GROUP: "familia_dosificacion"}),
        on=DESIGN, how="left", validate="many_to_one", indicator=True,
    )
    if (not frame["_merge"].eq("both").all()
            or not frame[GROUP].eq(frame.familia_dosificacion).all()
            or not frame.control_media.eq("coincide").all()):
        raise ValueError("Hay pares elegibles con enlace o promedio inconsistente.")
    frame["regime"] = [
        REGIMES[(t, rh)] for t, rh in zip(frame.temperatura_regimen_c,
                                         frame.humedad_aire_referencia_pct)
    ]
    if not frame[AGE].gt(0).all() or frame[[TARGET, RATIO]].isna().any().any():
        raise ValueError("Faltan edades, relaciones a/c o resistencias válidas.")
    frame["log_age"] = np.log(frame[AGE])
    audit = {
        "specimens": len(specimens), "all_pairs": len(raw), "eligible_pairs": len(frame),
        "designs": int(frame[DESIGN].nunique()),
        "families": frame[GROUP].value_counts().sort_index().to_dict(),
        "regime_counts": frame.regime.value_counts().sort_index().to_dict(),
        "excluded_reasons": dict(Counter(excluded.nota.fillna("").str.split("; ").explode())),
        "excluded_pairs": excluded[["id_par", GROUP, "nota", "control_media"]].fillna("").to_dict("records"),
        "discrepant_means_excluded": int(excluded.control_media.eq("difiere").sum()),
        "missing_masses": frame[MASS_COLUMNS].isna().sum().to_dict(),
    }
    return frame, audit


def model(method, curing):
    numeric = [*MASS_COLUMNS, RATIO, "log_age"]
    categorical = [GROUP, "regime"] if curing else [GROUP]
    preprocess = ColumnTransformer([
        ("numeric", make_pipeline(SimpleImputer(strategy="median", add_indicator=True),
                                  StandardScaler()), numeric),
        ("categorical", OneHotEncoder(handle_unknown="ignore", sparse_output=False), categorical),
    ])
    estimator = (Ridge(alpha=10) if method == "ridge" else GradientBoostingRegressor(
        random_state=42, n_estimators=100, learning_rate=0.05, max_depth=2, min_samples_leaf=4,
    ))
    return make_pipeline(preprocess, estimator)


def error(actual, predicted):
    residual = np.asarray(predicted) - np.asarray(actual)
    return {"mae": float(np.abs(residual).mean()), "rmse": float(np.sqrt((residual ** 2).mean()))}


def observations(frame, prediction=None):
    data = frame if prediction is None else frame.assign(prediction=prediction)
    groups = data.groupby([GROUP, DESIGN, AGE, "regime"])
    return groups.agg(
        measured=(TARGET, "mean"), pairs=(TARGET, "size"),
        pages=("pagina_impresa", lambda values: sorted(set(map(int, values)))),
        **({"predicted": ("prediction", "mean")} if prediction is not None else {}),
    ).reset_index()


def compare(frame, predictions):
    means = observations(frame)
    for key, values in predictions.items():
        means[key] = observations(frame, values)["predicted"]
    rows = []
    for (family, design, age), group in means.groupby([GROUP, DESIGN, AGE]):
        by_regime = group.set_index("regime").to_dict("index")
        for first, second in combinations(REGIMES.values(), 2):
            if first not in by_regime or second not in by_regime:
                continue
            a, b = by_regime[first], by_regime[second]
            rows.append({
                "family": family, "design": design, "age_days": float(age),
                "regime_a": first, "regime_b": second,
                "measured_a": a["measured"], "measured_b": b["measured"],
                "measured_delta": b["measured"] - a["measured"], "zero": 0.0,
                **{key: b[key] - a[key] for key in predictions},
                **{f"{key}_a": a[key] for key in predictions},
                **{f"{key}_b": b[key] for key in predictions},
            })
    return pd.DataFrame(rows)


def delta_score(rows, key):
    measured = rows.measured_delta
    predicted = rows[key]

    def direction(values):
        return np.where(np.abs(values) <= 1e-6, 0, np.sign(values))

    return {
        **error(measured, predicted), "n": len(rows),
        "correct_direction": int((direction(measured) == direction(predicted)).sum()),
        "measured_ties": int((direction(measured) == 0).sum()),
        "predicted_ties": int((direction(predicted) == 0).sum()),
    }


def build_catalog(frame, directory):
    means = observations(frame)
    official = pd.read_csv(directory / "comparaciones_curado.csv")
    expected_groups = set(map(tuple, official[[DESIGN, "edad_dias"]].to_numpy()))
    groups = []
    for (_, design, age), entries in means.groupby([GROUP, DESIGN, AGE]):
        if len(entries) < 2:
            continue
        published = official.loc[official[DESIGN].eq(design) & official.edad_dias.eq(age)].iloc[0]
        results = {}
        for row in entries.itertuples():
            if (not np.isclose(row.measured, published[f"mpa_{row.regime}"], atol=1e-5, rtol=0)
                    or row.pairs != published[f"n_pares_{row.regime}"]):
                raise ValueError(f"Diferencia respecto al CSV de comparaciones: {design} {age}.")
            results[row.regime] = {"mpa": float(row.measured), "pairs": int(row.pairs),
                                   "printed_pages": row.pages}
        groups.append({"design": design, "age_days": float(age), "results": results})
    if {(entry["design"], entry["age_days"]) for entry in groups} != expected_groups:
        raise ValueError("Las edades comparables no coinciden con el CSV de comparaciones.")
    designs = {}
    for design, rows in frame.groupby(DESIGN):
        row = rows.iloc[0]
        designs[design] = {
            "id": design, "family": row[GROUP], "variant": row.variante_asignada,
            "mix_kg_m3": {name: float(row[column]) if pd.notna(row[column]) else None
                         for name, column in zip(MASSES, MASS_COLUMNS)},
            "printed_mix_page": int(row.pagina_impresa_apendice_b),
        }
    return {"designs": list(designs.values()), "groups": groups, "source": SOURCE}


def run(directory, output):
    frame, audit = prepare(directory)
    catalog = build_catalog(frame, directory)
    y = frame[TARGET].to_numpy()
    variants = [(f"{method}_{'curing' if curing else 'base'}", method, curing)
                for method in ("ridge", "gb") for curing in (False, True)]
    predictions = {key: np.full(len(frame), np.nan) for key, _, _ in variants}
    folds = []
    for train, test in LeaveOneGroupOut().split(frame, y, groups=frame[GROUP]):
        metrics = {}
        for key, method, curing in variants:
            estimator = model(method, curing).fit(frame.iloc[train], y[train])
            predicted = estimator.predict(frame.iloc[test])
            predictions[key][test] = predicted
            metrics[key] = error(y[test], predicted)
        folds.append({"family": frame.iloc[test[0]][GROUP], "train": len(train),
                      "test": len(test), "strength": metrics})
    deltas = compare(frame, predictions)
    keys = ["zero", *predictions]
    report = {
        "audit": audit, "folds": folds,
        "strength": {key: error(y, values) for key, values in predictions.items()},
        "delta": {key: delta_score(deltas, key) for key in keys},
        "delta_by_family": {family: {key: delta_score(rows, key) for key in keys}
                            for family, rows in deltas.groupby("family")},
        "delta_by_regimes": {f"{a} -> {b}": {key: delta_score(rows, key) for key in keys}
                             for (a, b), rows in deltas.groupby(["regime_a", "regime_b"])},
        "matched_design_ages": len(catalog["groups"]),
        "matched_contrasts": len(deltas),
    }
    output.mkdir(parents=True, exist_ok=True)
    for name, payload in (("curing_metrics", report), ("curing_catalog", catalog)):
        (output / f"{name}.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
                                              encoding="utf-8")
    deltas.to_csv(output / "curing_contrasts.csv", index=False, float_format="%.8f")
    print(json.dumps({key: report[key] for key in ("strength", "delta", "matched_design_ages",
                                                  "matched_contrasts")}, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", type=Path, default=ROOT / "UC_Davis_ensayos_curado")
    parser.add_argument("--output", type=Path, default=ROOT / "ml" / "artifacts")
    args = parser.parse_args()
    run(args.data, args.output)

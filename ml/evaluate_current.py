"""Evaluate the shipped artifact without fitting or replacing it."""
import argparse
import hashlib
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from sklearn.dummy import DummyRegressor
from sklearn.metrics import mean_absolute_error, root_mean_squared_error

from server import predict_strength
from train import FEATURES, ROOT, data_split


def compare_cochabamba(path, model):
    trials = json.loads(path.read_text(encoding="utf-8"))
    evidence = {"age_days": 7, "assumed_density_kg_m3": 2400, "comparisons": [], "excluded": []}
    for trial in trials:
        if trial.get("mix") is None:
            evidence["excluded"].append({"trace": trial["trace"], "reason": "Sin dosificación documentada"})
            continue
        mix = {**trial["mix"], "age": 7}
        prediction = predict_strength(model, mix)
        measured = trial["measured_mpa"]
        evidence["comparisons"].append({
            "trace": trial["trace"], "measured_mpa": measured, **prediction,
            "error_mpa": round(prediction["mpa"] - measured, 3),
        })
    return evidence


def run(cochabamba=None):
    source = ROOT / "data" / "Concrete_Data.xls"
    artifact = ROOT / "artifacts" / "model.joblib"
    model = joblib.load(artifact)
    x, y, groups, train, test = data_split(source)
    train_x, test_x = x.iloc[train], x.iloc[test]
    y_train, y_test = y.iloc[train], y.iloc[test]
    train_recipes = train_x.drop_duplicates().reset_index(drop=True)
    published = pd.read_csv(ROOT / "artifacts" / "recipes.csv")
    pd.testing.assert_frame_equal(train_recipes, published, check_dtype=False)
    expected = {key: [float(train_x[key].min()), float(train_x[key].max())] for key in FEATURES}
    estimator = model["pipeline"].named_steps["model"]
    if (model["features"] != FEATURES or list(estimator.feature_names_in_) != FEATURES
            or model["ranges"] != expected
            or not model["version"].endswith(hashlib.sha256(source.read_bytes()).hexdigest()[:8])):
        raise ValueError("El artefacto no concuerda con los datos o el orden de entrenamiento.")
    held_out = groups.iloc[test].to_numpy()
    outside = ((test_x < train_x.min()) | (test_x > train_x.max())).any(axis=1).to_numpy()
    predictions = {
        "model": model["pipeline"].predict(test_x),
        "median_baseline": DummyRegressor(strategy="median").fit(train_x, y_train).predict(test_x),
    }
    report = {"model": model["model"], "version": model["version"],
              "artifact_sha256": hashlib.sha256(artifact.read_bytes()).hexdigest(),
              "train_rows": len(train), "train_mixes": int(groups.iloc[train].nunique())}
    for name, mask in (("held_out", np.ones(len(test), dtype=bool)),
                       ("outside", outside), ("within_marginal_ranges", ~outside)):
        report[name] = {"rows": int(mask.sum()), "mixes": int(np.unique(held_out[mask]).size)}
        if mask.any():
            report[name]["metrics"] = {
                label: {"mae": mean_absolute_error(y_test[mask], pred[mask]),
                        "rmse": root_mean_squared_error(y_test[mask], pred[mask])}
                for label, pred in predictions.items()
            }
    if cochabamba is not None:
        report["cochabamba_exploratory"] = compare_cochabamba(cochabamba, model)
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cochabamba", type=Path)
    run(parser.parse_args().cochabamba)

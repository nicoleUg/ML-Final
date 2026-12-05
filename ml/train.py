"""Train and evaluate on the original UCI Concrete_Data.xls."""
import argparse
import hashlib
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from sklearn.ensemble import GradientBoostingRegressor, RandomForestRegressor
from sklearn.inspection import permutation_importance
from sklearn.linear_model import LinearRegression
from sklearn.metrics import mean_absolute_error, root_mean_squared_error, r2_score
from sklearn.model_selection import GridSearchCV, GroupKFold, GroupShuffleSplit
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import StandardScaler
from sklearn.svm import SVR

ROOT = Path(__file__).resolve().parent
FEATURES = ["cement", "slag", "fly_ash", "water", "superplasticizer",
            "coarse_aggregate", "fine_aggregate", "age"]
SEED = 42


def data_split(source):
    data = pd.read_excel(source, engine="xlrd")
    data.columns = [*FEATURES, "strength"]
    x, y = data[FEATURES], data["strength"]
    # The seven material quantities identify a recipe independently of age.
    groups = x[FEATURES[:-1]].round(3).groupby(FEATURES[:-1], sort=False).ngroup()
    train_idx, test_idx = next(GroupShuffleSplit(
        n_splits=1, test_size=0.2, random_state=SEED
    ).split(x, y, groups))
    assert set(groups.iloc[train_idx]).isdisjoint(groups.iloc[test_idx])
    return x, y, groups, train_idx, test_idx


def train(source):
    x, y, groups, train_idx, test_idx = data_split(source)
    x_train, y_train = x.iloc[train_idx], y.iloc[train_idx]
    x_test, y_test = x.iloc[test_idx], y.iloc[test_idx]
    candidates = {
        "Regresión lineal múltiple": (LinearRegression(), {}, "passthrough"),
        "SVR RBF": (SVR(), {"model__C": [10, 50, 150],
                            "model__gamma": ["scale", 0.03, 0.1],
                            "model__epsilon": [0.1, 1]}, StandardScaler()),
        "Random Forest": (RandomForestRegressor(random_state=SEED),
                          {"model__n_estimators": [100, 250],
                           "model__max_depth": [8, None],
                           "model__min_samples_leaf": [1, 3]}, "passthrough"),
        "Gradient Boosting": (GradientBoostingRegressor(random_state=SEED),
                              {"model__n_estimators": [150, 300],
                               "model__learning_rate": [0.03, 0.08],
                               "model__max_depth": [2, 3, 4]}, "passthrough"),
    }
    searches = {}
    for name, (model, params, scaler) in candidates.items():
        pipeline = Pipeline([("scale", scaler), ("model", model)])
        search = GridSearchCV(pipeline, params, cv=GroupKFold(5),
                              scoring="neg_mean_absolute_error",
                              error_score="raise")
        searches[name] = search.fit(x_train, y_train, groups=groups.iloc[train_idx])
    winner = max(searches, key=lambda name: searches[name].best_score_)
    selected = searches[winner].best_estimator_
    version = "uci-grouped-v1-" + hashlib.sha256(source.read_bytes()).hexdigest()[:8]
    rows = []
    for name, search in searches.items():
        estimator = search.best_estimator_
        prediction = estimator.predict(x_test)
        rows.append({
            "model": name,
            "cv_mae": -search.best_score_,
            "cv_sd": search.cv_results_["std_test_score"][search.best_index_],
            "train_mae": mean_absolute_error(y_train, estimator.predict(x_train)),
            "test_mae": mean_absolute_error(y_test, prediction),
            "test_rmse": root_mean_squared_error(y_test, prediction),
            "test_r2": r2_score(y_test, prediction),
            "params": search.best_params_,
        })
    importance = permutation_importance(selected, x_test, y_test, n_repeats=15,
                                        random_state=SEED, scoring="neg_mean_absolute_error")
    baseline = searches["Regresión lineal múltiple"].best_estimator_
    fitted = baseline.predict(x_train)
    residual = y_train.to_numpy() - fitted
    quartiles = pd.qcut(fitted, 4, labels=False)
    metadata = {
        "model": winner, "version": version,
        "features": FEATURES,
        "ranges": {key: [float(x_train[key].min()), float(x_train[key].max())]
                   for key in FEATURES},
    }
    report = {
        **metadata, "train_rows": len(x_train), "test_rows": len(x_test),
        "train_groups": int(groups.iloc[train_idx].nunique()),
        "test_groups": int(groups.iloc[test_idx].nunique()),
        "summary": data.describe().to_dict(),
        "models": rows,
        "permutation_mae": dict(zip(FEATURES, importance.importances_mean)),
        "linear_coefficients": dict(zip(FEATURES, baseline["model"].coef_)),
        "linear_residuals_by_fitted_quartile": [
            {"mean": float(residual[quartiles == index].mean()),
             "sd": float(residual[quartiles == index].std())} for index in range(4)
        ],
    }
    output = ROOT / "artifacts"
    output.mkdir(exist_ok=True)
    joblib.dump({"pipeline": selected, **metadata}, output / "model.joblib", compress=3)
    x_train.drop_duplicates().to_csv(output / "recipes.csv", index=False)
    (output / "evaluation.json").write_text(json.dumps(report, indent=2, ensure_ascii=False),
                                             encoding="utf-8")
    print(pd.DataFrame(rows).drop(columns="params").round(3).to_string(index=False))
    print(winner, version)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("data", type=Path, nargs="?", default=ROOT / "data" / "Concrete_Data.xls")
    train(parser.parse_args().data)

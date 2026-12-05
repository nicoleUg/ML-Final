# Verificación del modelo desplegado

`/estimate` carga una vez el pipeline Gradient Boosting `uci-grouped-v1-710076c6`. Construye un DataFrame con las ocho variables y en el orden guardado por el artefacto. El paso de escalado del pipeline ganador es `passthrough`. Los siete materiales se expresan en kg/m³ y la edad en días. Para 1 m³, los litros de agua se tratan numéricamente como kg bajo el supuesto de 1 kg/L. El predictor recibe los valores originales y los rangos observados se usan para los avisos. El archivo `model.joblib` no se volvió a entrenar.

## Mezclas reservadas

La partición reproducida tiene 814 observaciones de 342 mezclas en entrenamiento y 216 observaciones de 86 mezclas en prueba. La agrupación usa las siete cantidades redondeadas a tres decimales, con la edad fuera de la clave. Se verificó que los grupos sean disjuntos. El dataset UCI no incluye un identificador de lote explícito. El entrenamiento original seleccionó hiperparámetros por MAE en cinco pliegues agrupados dentro de entrenamiento y reservó el conjunto final para reportar desempeño. La reevaluación carga el artefacto existente y ajusta solo la referencia de mediana sobre entrenamiento.

| Subconjunto | Observaciones | Mezclas | MAE modelo | RMSE modelo | MAE mediana | RMSE mediana |
|---|---:|---:|---:|---:|---:|---:|
| Prueba completa | 216 | 86 | 4,35 | 6,36 | 14,81 | 18,45 |
| Alguna variable fuera de su rango de entrenamiento | 12 | 5 | 6,56 | 9,25 | 19,12 | 22,26 |

Los errores están en MPa. Las cinco mezclas fuera de rango son una muestra exploratoria del mismo dataset y no validan la precisión en general fuera de rango. La respuesta numérica de Gradient Boosting tampoco demuestra extrapolación fiable.

## Ensayos exploratorios de Cochabamba

La comprobación externa usa la edad de 7 días indicada para los ensayos. Las cantidades del lote de `deividinfo.xlsx`, Hoja1 G4:N6, se multiplicaron por 2.400 dividido entre la masa total de cemento, arena, grava y agua del lote. Esto supone 2.400 kg/m³ y 1 kg/L para el agua. Escoria, ceniza y superplastificante se fijaron en cero porque la hoja no los incluye en las recetas. Se usaron los promedios reportados en Hoja2 F36, F24 y F12. Para 1:3, F36 usa cinco probetas y da 20,1486 MPa. El promedio de seis de Hoja3 H12 da 20,1867 MPa. Se mantuvo el resumen de Hoja2 de forma consistente.

| Trazo | Medido (MPa) | Predicho (MPa) | Predicho − medido (MPa) | Variables fuera de rango |
|---|---:|---:|---:|---|
| 1:3 | 20,149 | 14,612 | −5,537 | Agua, grava |
| 1:4 | 19,103 | 14,803 | −4,300 | Grava |
| 1:5 | 16,237 | 12,976 | −3,261 | Arena |

Los tres casos quedaron por debajo de su medición. Son una comprobación exploratoria, con dosificaciones por volumen estimadas y tres mezclas independientes del entrenamiento. Para reproducir la evaluación:

```powershell
python ml/evaluate_current.py --cochabamba ml/data/cochabamba_7d.json
```

Si se dispone de la tabla de laboratorio, `python ml/evaluate_current.py --cochabamba ensayos.json` compara las mediciones en MPa con el pipeline existente. El JSON acepta una lista de registros con `trace`, `measured_mpa` y `mix` con las siete cantidades ya convertidas. El trazo 1:3,5 queda excluido por falta de dosificación (`mix: null`). Los registros se usan solo en esta comprobación y no entran al entrenamiento.

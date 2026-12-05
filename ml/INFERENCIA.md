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

Se reservan para una comprobación externa a 7 días. La conversión de las dosificaciones suministradas por m³ supone una densidad de 2.400 kg/m³. Para reproducir la evaluación UCI:

```powershell
python ml/evaluate_current.py
```

Si se dispone de la tabla de laboratorio, `python ml/evaluate_current.py --cochabamba ensayos.json` compara las mediciones en MPa con el pipeline existente. El JSON acepta una lista de registros con `trace`, `measured_mpa` y `mix` con las siete cantidades ya convertidas. El trazo 1:3,5 queda excluido por falta de dosificación (`mix: null`). Los registros se usan solo en esta comprobación y no entran al entrenamiento.

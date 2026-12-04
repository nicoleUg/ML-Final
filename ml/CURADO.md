# Piloto de comparación de curado

La app presenta **MPa medidos en laboratorio** para diseños y edades documentados. Gradient Boosting con régimen redujo el error agregado de la diferencia frente a predecir cero, pero erró la dirección en 23 de 92 contrastes y tuvo un MAE de 22,37 MPa en las resistencias absolutas de Type I/II. Cuatro familias reservadas son evidencia insuficiente para ofrecer dos predicciones de obra. El modelo anterior de estimación manual sigue siendo el de UCI.

## Datos

- De 312 probetas se verificaron 156 pares. Se cruzaron los 104 pares con `elegible_piloto=si` con `dosificaciones.csv` por `id_dosificacion`, mediante una unión de muchos a uno y comprobación de familia. Cada par se usó una sola vez y su objetivo fue la media publicada. Los originales se conservan en [UC_Davis_ensayos_curado](../UC_Davis_ensayos_curado/LEEME.md).
- Quedaron ocho diseños y cuatro familias según la etiqueta del dataset. Se excluyeron 28 pares con variante sin identificar (24 CSA-A y cuatro III-A) y 24 CA cuya relación agua/cemento discrepa entre fuentes. Tres de los 52 pares ya excluidos también tienen una media publicada discrepante. Ninguna de esas medias se corrigió.
- Los regímenes de 10 °C / 50 %, 20 °C / 50 % y 23 °C / 97 % aportan 32, 32 y 40 pares. Se usaron las masas del Apéndice B en kg/m³, relación agua/cemento sin unidad, edad comparable en días y resistencia en MPa. Se conserva la equivalencia de aproximadamente 8 h ya aplicada en la fuente. En 24 filas de III-B falta la cantidad de ceniza. La mediana y el indicador de faltantes se aprenden solo en entrenamiento cuando corresponde. Los aditivos en oz/yd³ se conservan en origen y se excluyen de las variables modeladas.
- La Tabla 2.7 documenta una fase inicial en agua con cal seguida por condiciones en aire. La humedad nominal no describe las probetas durante la fase en agua. Cuando cambian temperatura y humedad, se compara el régimen completo. El clima instantáneo de Open-Meteo se muestra como contexto de obra. [Informe UC Davis / Caltrans, Zhang et al. (2004), Tabla 2.7 y Apéndices B–C](https://ucprc.ucdavis.edu/pdf/Goal%204%20Lab%20Strength.pdf)

## Resistencia absoluta en MPa

Validación dejando una familia fuera. Tipo III-A y III-B son etiquetas distintas del dataset, correspondientes a diseños con perfiles de materiales distintos. Ambas variantes, las edades y las réplicas de cada familia permanecen juntas. Se aplican codificación categórica ajustada por fold, logaritmo de la edad, Ridge con alfa 10 y Gradient Boosting con 100 árboles de profundidad 2. Se fijaron configuraciones sencillas sin ajustar contra las familias reservadas. Cada celda muestra MAE / RMSE.

| Familia reservada | Entrenamiento / prueba | Ridge sin curado | Ridge con curado | GB sin curado | GB con curado |
|---|---:|---:|---:|---:|---:|
| CSA-B | 80 / 24 | 8,02 / 8,80 | 7,94 / 8,68 | 6,05 / 6,90 | 4,65 / 5,81 |
| III-A | 72 / 32 | 3,87 / 5,55 | 3,96 / 5,60 | 4,19 / 5,72 | 5,13 / 6,35 |
| III-B | 80 / 24 | 12,41 / 14,34 | 12,32 / 14,30 | 14,29 / 15,96 | 14,07 / 15,90 |
| I/II | 80 / 24 | 14,70 / 15,17 | 14,39 / 14,90 | 23,19 / 23,45 | 22,37 / 22,53 |
| **Pares reservados combinados** | **104** | **9,30 / 11,31** | **9,21 / 11,20** | **11,33 / 14,38** | **11,06 / 13,99** |

## Diferencia B − A en MPa

Se promediaron las réplicas dentro de cada combinación de diseño, edad y régimen, tanto para las mediciones como para las predicciones fuera de muestra. Las medias se cotejaron con la tabla de comparaciones. Las 32 combinaciones de diseño y edad produjeron 92 contrastes entre regímenes. Los contrastes comparten mediciones y no equivalen a 92 ensayos independientes. Se cuenta como acierto de dirección que coincida el signo. Una predicción de cero cuenta como empate, y ninguna diferencia medida fue cero.

| Método | MAE de B − A | RMSE de B − A | Dirección correcta |
|---|---:|---:|---:|
| Diferencia cero, también ambos modelos sin régimen | 4,98 | 7,09 | 0 / 92 |
| Ridge con curado | 4,77 | 6,78 | 61 / 92 |
| Gradient Boosting con curado | 4,16 | 5,76 | 69 / 92 |

Por ejemplo, para Tipo I/II objetivo a 28 días, pasar de 10 °C / 50 % a 20 °C / 50 % dio 29,96 y 22,93 MPa medidos, una diferencia de −7,03 MPa. La diferencia reservada predicha fue +1,44 MPa con Ridge y −4,26 MPa con Gradient Boosting. Al comparar 10 °C / 50 % con 23 °C / 97 % para ese mismo diseño y edad, la diferencia medida fue −2,03 MPa y Gradient Boosting predijo +0,21 MPa.

## Reproducción y consulta

```powershell
python -m pip install -r ml/requirements.txt
python ml/train_curing.py
python -m unittest discover -s ml -p 'test_*.py'
```

[Métricas completas por familia y régimen](artifacts/curing_metrics.json) · [Contrastes medidos y predichos fuera de muestra](artifacts/curing_contrasts.csv) · [Catálogo medido](artifacts/curing_catalog.json)

`GET /curing-designs` muestra diseños y edades comparables. `POST /compare-curing` recibe `design`, `age_days`, `regime_a` y `regime_b`. Devuelve resultados medidos, número de pares, fuente, diferencia B − A y limitaciones. Un régimen inválido devuelve 422 y un diseño, una edad o un contraste sin mediciones suficientes devuelve 404. El servicio carga el catálogo al iniciar.

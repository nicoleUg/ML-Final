# Concreto en Obra

App nativa de Flutter para iPhone. Consulta el clima de las nueve capitales departamentales o del punto devuelto por el GPS. Estima la resistencia a compresión en MPa y muestra una demostración automática conectada a un servicio Python en Render.

El clima se consulta mediante el backend de Tomorrow.io al abrir la pantalla, cambiar de ciudad, obtener una ubicación o actualizar. Se muestra la hora que entregó el proveedor, convertida a Bolivia. **Planear vaciado** consulta el pronóstico de la misma hora futura para ambos lugares. El GPS se solicita al pulsar **Usar mi ubicación** y el selector manual sigue disponible si se deniega. Las coordenadas quedan fuera del historial. [Condiciones actuales](https://docs.tomorrow.io/reference/realtime-weather) · [Pronóstico horario](https://docs.tomorrow.io/reference/weather-forecast)

## Compilar e instalar en el iPhone

1. En GitHub, abre **Actions → Compilar iOS → Run workflow**. Descarga **ConcretoEnObra-iOS** en la ejecución completada y extrae **ConcretoEnObra.ipa**.
2. Configura [AltServer y AltStore Classic para Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) con tu cuenta de Apple y el iPhone conectado.
3. Guarda **ConcretoEnObra.ipa** en Archivos. En AltStore, elige **My Apps → +**, selecciona el IPA sin firmar y renueva la firma según el plazo que muestre AltStore.

El workflow genera Runner para iOS, copia el código nativo de Core Location y verifica los permisos de GPS y red local en el paquete compilado. ATS sigue activo con `NSAllowsLocalNetworking` y excepciones limitadas a los tres rangos IPv4 privados. La app acepta HTTP para IP privadas IPv4 y nombres `.local`, y HTTPS con certificado válido. [Transporte de Apple](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking) · [Permiso de red local de Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## Estimar resistencia

La app usa el servicio HTTPS de Render. Ingresa las **cantidades para 1 m³ de concreto** en kg para sólidos, L para agua y días para edad. Para el cálculo se aproxima 1 L de agua a 1 kg. Por ejemplo, ingresa **540, 0, 0, 162, 2,5, 1055 y 676** en el orden del formulario y **28 días**. Pulsa **Calcular resistencia**. El historial manual guarda en el dispositivo la dosificación enviada, la fecha y los MPa. Toca una fila para ver el detalle.

El predictor recibe las cantidades ingresadas. La evaluación documenta la precisión del modelo y los límites de la evidencia fuera de rango. Una instancia gratuita inactiva puede tardar en volver a arrancar. [Límites del plan gratuito de Render](https://render.com/docs/free)

## Servicio y demostración automática

Agrega `TOMORROW_API_KEY` en **Render → Environment** para el servicio existente. En desarrollo usa la variable de entorno o la entrada de `.env` indicada en `.env.example`. El backend la usa en `POST /weather`. La app envía solo coordenadas, modo y, para pronósticos, la hora solicitada. Las condiciones actuales de más de 30 minutos se descartan. Los pronósticos se seleccionan por hora exacta, sin sustituir un valor ausente por la hora siguiente. Las consultas pueden reutilizar una respuesta meteorológica reciente. [Unidades de Tomorrow.io](https://docs.tomorrow.io/reference/data-layers-core)

Render despliega el Blueprint gratuito desde la rama `render-deploy`. En **Environment → Environment Variables**, configura `CONCRETO_API_TOKEN` para autenticar el generador y las rutas privadas. `POST /estimate` calcula sin credenciales y devuelve MPa y avisos. El servicio limita el tamaño a 8 KiB y aplica límites por cliente y por instancia. `GET /demo` muestra solo resultados sintéticos y el estado del generador. SQLite puede perder la demo al reiniciar la instancia. El modelo se carga del repositorio al arrancar.

Desde la raíz en PowerShell, prepara Python 3.12 y el archivo local:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r ml\requirements.txt
Copy-Item .env.example .env
```

Si ya tienes un `.env`, conserva el existente. Escribe en él el valor de `CONCRETO_API_TOKEN`. Para enviar simulaciones a Render, usa el mismo valor que configuraste en el panel. Una variable del entorno tiene prioridad sobre el archivo local.

Abre **Estimar resistencia → Demostración automática** y ejecuta:

```powershell
.\.venv\Scripts\python.exe ml\generator.py --url https://concreto-en-obra-api.onrender.com --interval 5 --count 3 --invalid-at 2
```

El segundo envío se rechaza con HTTP 422. La app conserva el primero y después muestra el tercero como el resultado más reciente. Puedes abrir las dos simulaciones para ver sus mezclas. Después del último envío, espera al menos 12 segundos para ver **Generador en pausa**. Ejecuta de nuevo el generador sin `--count` para reanudarlo y detenlo con Ctrl+C. Para la demo local, inicia `.\.venv\Scripts\python.exe ml\server.py` y ejecuta el generador sin `--url` para enviar las solicitudes a localhost.

## Evaluación de la Ruta A

La [verificación del modelo desplegado](ml/INFERENCIA.md) reproduce sus métricas sobre mezclas reservadas, compara con la mediana del entrenamiento y distingue los resultados exploratorios fuera de rango.

Después de calcular en **Estimar resistencia**, **Comparar clima para esta mezcla** muestra condiciones meteorológicas de dos ubicaciones para orientar el vaciado. La estimación en MPa depende de la dosificación y la edad. El [informe del piloto UC Davis / Caltrans](ml/CURADO.md) conserva los resultados de investigación y la evaluación por familia.

El conjunto UCI contiene 1.030 observaciones de laboratorio, siete ingredientes en kg/m³, edad en días y resistencia en MPa. El cálculo usa únicamente la dosificación y la edad. El clima aporta contexto. La cifra es una estimación preliminar que debe contrastarse con los ensayos y criterios de aceptación de la obra. [Concrete Compressive Strength, I-Cheng Yeh, UCI, CC BY 4.0](https://doi.org/10.24432/C5PK67)

El notebook `proyprimerBloque.ipynb` aplicaba una división 80/20 por filas con semilla 42. Se mantiene su regresión lineal múltiple y se divide por los siete ingredientes de cada dosificación, redondeados a tres decimales. Así, las edades de una mezcla quedan en el mismo conjunto. Resultaron 814 observaciones de 342 dosificaciones en entrenamiento y 216 observaciones de 86 dosificaciones en prueba. Los cuatro modelos comparten la partición. Se eligen hiperparámetros y ganador por menor MAE en cinco pliegues agrupados de entrenamiento. El escalado de SVR se ajusta dentro del pipeline de cada pliegue.

| Modelo | MAE CV ± DE (MPa) | MAE entrenamiento (MPa) | MAE prueba (MPa) | RMSE prueba (MPa) | R² prueba |
|---|---:|---:|---:|---:|---:|
| Regresión lineal múltiple | 8,314 ± 0,466 | 8,164 | 8,587 | 10,799 | 0,645 |
| SVR RBF | 4,836 ± 0,288 | 2,918 | 4,576 | 7,040 | 0,849 |
| Random Forest | 4,691 ± 0,456 | 1,234 | 4,423 | 6,454 | 0,873 |
| **Gradient Boosting** | **4,220 ± 0,365** | **1,166** | **4,353** | **6,365** | **0,877** |

- La regresión lineal tiene errores parecidos en entrenamiento y prueba, y ambos son altos frente al resto. Los residuos medios por cuartil del valor ajustado fueron −2,02, 0,30, 3,31 y −1,56 MPa. Sus desviaciones aumentaron de 6,85 a 14,00 MPa. El patrón es compatible con subajuste y varianza residual cambiante. Manteniendo fijos los demás predictores, 1 kg/m³ adicional de cemento se asocia con +0,119 MPa y el mismo incremento de agua con −0,138 MPa.
- SVR con núcleo RBF captura relaciones no lineales. La búsqueda ajusta penalización, alcance del núcleo y ancho de margen. Random Forest promedia árboles de muestras bootstrap y ajusta cantidad de árboles, profundidad y tamaño mínimo de hoja. Gradient Boosting incorpora árboles secuencialmente para corregir residuos y ajusta cantidad de árboles, profundidad y tasa de aprendizaje. Ganó con 300 árboles, profundidad 4 y tasa 0,08. En validación tuvo un MAE medio y una dispersión entre pliegues menores que Random Forest.
- Ambos ensembles tienen una brecha de unos 3,2 MPa entre entrenamiento y prueba, indicio de sobreajuste residual pese al ajuste de profundidad y capacidad por validación. El MAE del ganador indica un error absoluto medio de 4,35 MPa en mezclas reservadas. El RMSE de 6,36 MPa refleja el peso de los errores mayores.
- Permutar la edad, el cemento, el agua y la escoria aumentó el MAE del ganador en 8,43, 6,54, 3,14 y 2,27 MPa respectivamente. Esto mide la dependencia del modelo de estas variables. Los rangos válidos, la estadística descriptiva y las métricas completas están en [evaluation.json](ml/artifacts/evaluation.json).

### Reproducir y verificar

```powershell
.\.venv\Scripts\python.exe ml\train.py
.\.venv\Scripts\python.exe -m unittest discover -s ml -p 'test_*.py' -v
cd concreto_obra
flutter pub get
flutter analyze
flutter test
```

El entrenamiento usa el `Concrete_Data.xls` original y produce `model.joblib`, `recipes.csv` y `evaluation.json`. Reinicia el servicio al regenerar el modelo. En el iPhone, prueba primero el GPS al permitirlo. Deniega después el permiso desde Ajustes y verifica que puedes elegir otra capital. Comprueba la hora meteorológica, la predicción manual y la secuencia automática descrita arriba.

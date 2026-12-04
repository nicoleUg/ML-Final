# Concreto en Obra

App nativa de Flutter para iPhone. Consulta el clima de las nueve capitales departamentales o del punto devuelto por el GPS. Estima la resistencia a compresión en MPa y muestra una demostración automática conectada a un servicio Python en Windows.

El clima se consulta al abrir la pantalla, cambiar de ciudad, obtener una ubicación o actualizar. Se muestra la hora del dato en Bolivia. El GPS se solicita al pulsar **Usar mi ubicación** y se limita al uso de la app. El selector manual sigue disponible si se deniega. Las coordenadas se usan para consultar el clima y quedan fuera del historial. [Open-Meteo](https://open-meteo.com/en/docs) · [Coordenadas de GeoNames](https://www.geonames.org/advanced-search.html?continentCode=&country=BO&fclass=P&q=)

## Compilar e instalar en el iPhone

1. En GitHub, abre **Actions → Compilar iOS → Run workflow**. Descarga **ConcretoEnObra-iOS** en la ejecución completada y extrae **ConcretoEnObra.ipa**.
2. Configura [AltServer y AltStore Classic para Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) con tu cuenta de Apple y el iPhone conectado.
3. Guarda **ConcretoEnObra.ipa** en Archivos. En AltStore, elige **My Apps → +**, selecciona el IPA sin firmar y renueva la firma según el plazo que muestre AltStore.

El workflow genera Runner para iOS, copia el código nativo de Core Location y verifica los permisos de GPS y red local en el paquete compilado. ATS sigue activo con `NSAllowsLocalNetworking` y excepciones limitadas a los tres rangos IPv4 privados. La app acepta HTTP para IP privadas IPv4 y nombres `.local`, y HTTPS con certificado válido. [Transporte de Apple](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking) · [Permiso de red local de Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## Demostración en Windows y iPhone

Desde la raíz del repositorio en PowerShell, prepara Python 3.12:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r ml\requirements.txt
```

El modelo ya está entrenado. En la primera terminal inicia el servicio:

```powershell
.\.venv\Scripts\python.exe ml\server.py --host 0.0.0.0 --port 8000
```

Ejecuta `ipconfig` en otra terminal para ver la IPv4 del adaptador Wi-Fi. Conecta la PC y el iPhone a la misma red. Si el firewall bloquea la conexión, permite la entrada al proceso Python en la red privada. En **Estimar resistencia**, escribe la URL de la PC, por ejemplo `http://192.168.1.20:8000`, pulsa **Conectar** y concede el permiso de red local. La app recuerda la URL. Si denegaste el permiso, actívalo en **Ajustes → Privacidad y seguridad → Red local** y vuelve a conectar.

Ingresa **540, 0, 0, 162, 2,5, 1055 y 676 kg/m³** en el orden del formulario, con **28 días**. Pulsa **Calcular resistencia** y comprueba la entrada **Manual** en el historial.

En una segunda terminal, ejecuta:

```powershell
.\.venv\Scripts\python.exe ml\generator.py --interval 5 --count 3
.\.venv\Scripts\python.exe ml\generator.py --interval 5 --count 1 --invalid-at 1
```

Verás tres simulaciones consecutivas y después un mensaje de registro inválido. Espera más de 12 segundos desde ese registro para ver **Generador en pausa**. Reanuda con:

```powershell
.\.venv\Scripts\python.exe ml\generator.py --interval 5
```

Usa Ctrl+C para detenerlo. El intervalo admite valores enteros de 4 a 10 segundos. El generador selecciona dosificaciones completas del conjunto de entrenamiento con su edad observada. Ante un fallo de conexión reintenta el mismo UUID. El servicio procesa cada UUID una vez y guarda en SQLite las entradas, predicciones y marcas de tiempo. Flutter consulta el estado cada dos segundos y muestra hasta 30 predicciones recientes. El servicio carga el pipeline versionado una vez al arrancar.

## Servicio en línea

1. En Render, elige **New → Blueprint**, conecta el repositorio privado `nicoleUg/ML-Final` y selecciona la rama `render-deploy`. El archivo `render.yaml` define un Web Service gratuito con Python 3.12 que carga el modelo entrenado al iniciar.
2. Introduce una clave larga y aleatoria en el campo `CONCRETO_API_TOKEN` al crear el Blueprint. Si el servicio ya existe, configúrala en **Environment → Environment Variables**. El servicio exige la clave para consultar el estado y enviar predicciones.
3. Copia la URL HTTPS de Render. Escríbela en la app junto con la clave y pulsa **Conectar**. Puedes definir la variable de GitHub Actions `CONCRETO_SERVICE_URL` antes de compilar para incluir la URL por defecto en nuevas instalaciones. La app pide la clave al abrir la pantalla y la usa durante esa sesión.

La versión 0.2.0 incluye el campo **Clave de acceso**. La primera solicitud puede tardar mientras arranca una instancia gratuita inactiva. Render usa almacenamiento efímero en ese plan. SQLite puede perder el historial y los identificadores de solicitudes al reiniciar o desplegar; el modelo vuelve a cargarse desde el repositorio.
4. Si quieres usar el generador contra la API en línea, ejecuta en PowerShell `$env:CONCRETO_API_TOKEN = Read-Host -MaskInput 'Clave del servicio'` y luego `uv run --no-project --python 3.12 --with-requirements ml/requirements.txt ml/generator.py --url https://TU-SERVICIO.onrender.com --interval 5`.

En el formulario, el ejemplo anterior corresponde a un lote de **1 m³**. Ingresa los sólidos en kg y el agua en litros. Para el agua se aproxima **1 L ≈ 1 kg**. La app divide las cantidades entre el volumen antes de consultar el modelo.

La opción **Probar agregados por debajo del mínimo** permite, solo en estimaciones manuales, introducir cantidades de agregado fino o grueso cuyo valor normalizado quede por debajo del rango del modelo. La estimación aparece como experimental en el resultado y el historial. Las cantidades negativas y el resto de los límites se siguen validando.

Una vez publicado el servicio en línea, las estimaciones manuales solo requieren Internet. El generador es adicional para la demostración. El plan gratuito puede suspenderse cuando está inactivo y su almacenamiento SQLite puede perderse al reiniciar o volver a desplegar.

## Evaluación de la Ruta A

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

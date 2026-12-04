# Concreto en Obra

App nativa para iPhone, escrita en Flutter. La primera versión permite elegir Oruro, La Paz o Santa Cruz de la Sierra y consultar temperatura, humedad, viento y precipitación en Open-Meteo. La estimación de resistencia y el generador en tiempo real quedan pendientes de integración.

## Compilar

En GitHub, abre **Actions → Compilar iOS → Run workflow**. En una ejecución completada, descarga **ConcretoEnObra-iOS** desde **Artifacts** y extrae **ConcretoEnObra.ipa**. La compilación de GitHub produce un IPA sin firmar para la prueba personal.

## Instalar en el iPhone desde Windows

1. Configura [AltServer y AltStore Classic para Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) con tu cuenta gratuita de Apple y el iPhone conectado por cable.
2. Guarda **ConcretoEnObra.ipa** en la app Archivos del iPhone. Abre AltStore y elige **My Apps → +** para importar el archivo.
3. Renueva la firma desde AltStore antes de que pasen siete días para seguir abriendo la app.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';
import 'strength.dart';

void main() => runApp(const ObraApp());

class ObraApp extends StatelessWidget {
  const ObraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Concreto en Obra',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff285446)),
    ),
    home: const ClimaObra(),
  );
}

enum Ciudad {
  oruro('Oruro', -17.9715, -67.0932),
  laPaz('La Paz', -16.5000, -68.1500),
  santaCruz('Santa Cruz de la Sierra', -17.7863, -63.1812),
  cochabamba('Cochabamba', -17.3820, -66.1600),
  sucre('Sucre', -19.0333, -65.2627),
  potosi('Potosí', -19.5836, -65.7531),
  tarija('Tarija', -21.5355, -64.7296),
  trinidad('Trinidad (Beni)', -14.8322, -64.9033),
  cobija('Cobija (Pando)', -11.0267, -68.7692);

  const Ciudad(this.nombre, this.latitud, this.longitud);
  final String nombre;
  final double latitud, longitud;
}

class Clima {
  const Clima(
    this.hora,
    this.temperatura,
    this.humedad,
    this.viento,
    this.lluvia,
  );
  final String hora;
  final num temperatura, humedad, viento, lluvia;

  static Future<Clima> consultar(double latitud, double longitud) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': latitud.toString(),
      'longitude': longitud.toString(),
      'current':
          'temperature_2m,relative_humidity_2m,wind_speed_10m,precipitation',
      'timezone': 'America/La_Paz',
    });
    const espera = Duration(seconds: 12);
    final cliente = HttpClient()..connectionTimeout = espera;
    try {
      final solicitud = await cliente.getUrl(url).timeout(espera);
      final respuesta = await solicitud.close().timeout(espera);
      if (respuesta.statusCode != HttpStatus.ok) {
        throw const HttpException(
          'El servicio meteorológico no respondió correctamente.',
        );
      }
      final texto = await respuesta
          .transform(utf8.decoder)
          .join()
          .timeout(espera);
      final datos = jsonDecode(texto) as Map<String, dynamic>;
      final actual = datos['current'] as Map<String, dynamic>;
      return Clima(
        (actual['time'] as String).replaceFirst('T', ' · '),
        actual['temperature_2m'] as num,
        actual['relative_humidity_2m'] as num,
        actual['wind_speed_10m'] as num,
        actual['precipitation'] as num,
      );
    } finally {
      cliente.close(force: true);
    }
  }
}

class _ClimaDelVaciado extends StatelessWidget {
  const _ClimaDelVaciado({required this.consulta, required this.ubicacion});

  final Future<Clima> consulta;
  final String ubicacion;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: FutureBuilder<Clima>(
        future: consulta,
        builder: (context, estado) {
          final clima = estado.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Clima y concreto fresco',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(ubicacion),
              if (estado.connectionState != ConnectionState.done)
                const Text('Consultando las condiciones meteorológicas.')
              else if (clima == null)
                const Text(
                  'Clima no disponible. Vuelve a la pantalla de clima para actualizarlo.',
                )
              else ...[
                const SizedBox(height: 8),
                Text(
                  '${clima.temperatura} °C · Humedad ${clima.humedad} % · Viento ${clima.viento} km/h',
                ),
                Text('Open-Meteo · ${clima.hora} (Bolivia)'),
                const SizedBox(height: 8),
                avisoSecado(clima),
                const SizedBox(height: 8),
                const Text(
                  'Aviso orientativo para el concreto fresco. La temperatura del concreto, '
                  'la exposición y el curado también influyen.',
                ),
              ],
            ],
          );
        },
      ),
    ),
  );

  Widget avisoSecado(Clima clima) {
    // Screening thresholds for the academic demo, not job-site limits.
    final factores = [
      if (clima.temperatura >= 30) 'temperatura alta',
      if (clima.humedad <= 40) 'humedad baja',
      if (clima.viento >= 20) 'viento',
    ];
    if (factores.isEmpty) {
      return const Text(
        'El aviso de secado rápido no se activó con estos datos. '
        'Otros factores de la obra también pueden favorecer las grietas.',
      );
    }
    return Text(
      'Posible secado rápido · ${factores.join(', ')}. '
      'Si el concreto fresco pierde humedad rápidamente, pueden aparecer '
      'grietas superficiales por retracción plástica.',
    );
  }
}

class ClimaObra extends StatefulWidget {
  const ClimaObra({super.key, this.consultar = Clima.consultar});

  final Future<Clima> Function(double, double) consultar;

  @override
  State<ClimaObra> createState() => _ClimaObraState();
}

class _ClimaObraState extends State<ClimaObra> {
  Ciudad ciudad = Ciudad.oruro;
  ({double latitud, double longitud})? gps;
  late Future<Clima> consulta = consultarActual();
  int seleccion = 0;
  bool buscando = false;
  String? aviso;

  Future<Clima> consultarActual() => widget.consultar(
    gps?.latitud ?? ciudad.latitud,
    gps?.longitud ?? ciudad.longitud,
  );

  void cargar(Ciudad seleccion) {
    setState(() {
      this.seleccion++;
      ciudad = seleccion;
      gps = null;
      aviso = null;
      consulta = consultarActual();
    });
  }

  Future<void> usarUbicacion() async {
    final solicitud = ++seleccion;
    setState(() {
      buscando = true;
      aviso = null;
    });
    try {
      final punto = await device.invokeMapMethod<String, double>('location');
      if (!mounted || solicitud != seleccion) return;
      if (punto == null) throw const FormatException();
      setState(() {
        gps = (latitud: punto['latitude']!, longitud: punto['longitude']!);
        consulta = consultarActual();
      });
    } on PlatformException catch (error) {
      if (!mounted || solicitud != seleccion) return;
      setState(() {
        aviso = switch (error.code) {
          'denied' =>
            'Permiso denegado. Puedes elegir una ciudad o cambiar el permiso en Ajustes.',
          'disabled' =>
            'La ubicación está desactivada. Actívala en Ajustes o elige una ciudad.',
          'timeout' =>
            'Se agotó la espera del GPS. Intenta de nuevo o elige una ciudad.',
          _ => 'No se pudo obtener la ubicación. Puedes elegir una ciudad.',
        };
      });
    } catch (_) {
      if (!mounted || solicitud != seleccion) return;
      setState(
        () => aviso =
            'No se pudo obtener la ubicación. Puedes elegir una ciudad.',
      );
    } finally {
      if (mounted) setState(() => buscando = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Concreto en Obra')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          DropdownButtonFormField<Ciudad>(
            key: ValueKey(gps != null),
            initialValue: gps == null ? ciudad : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Ubicación de la obra',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final opcion in Ciudad.values)
                DropdownMenuItem(value: opcion, child: Text(opcion.nombre)),
            ],
            onChanged: (opcion) {
              if (opcion != null) cargar(opcion);
            },
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: buscando ? null : usarUbicacion,
            icon: const Icon(Icons.my_location),
            label: Text(buscando ? 'Buscando ubicación…' : 'Usar mi ubicación'),
          ),
          if (aviso != null) Text(aviso!),
          const SizedBox(height: 24),
          Text(
            'Clima actual',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(gps == null ? ciudad.nombre : 'Mi ubicación'),
          const SizedBox(height: 12),
          FutureBuilder<Clima>(
            future: consulta,
            builder: (context, estado) {
              if (estado.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final clima = estado.data;
              if (clima == null) {
                if (estado.error is TimeoutException) {
                  return const Text(
                    'Se agotó la espera del clima. Pulsa Actualizar clima para reintentar.',
                  );
                }
                return const Text(
                  'El clima no está disponible. Revisa tu conexión e intenta de nuevo.',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hora del dato meteorológico · ${clima.hora} (Bolivia)'),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.thermostat),
                          title: const Text('Temperatura'),
                          trailing: Text('${clima.temperatura} °C'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.water_drop_outlined),
                          title: const Text('Humedad relativa'),
                          trailing: Text('${clima.humedad} %'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.air),
                          title: const Text('Viento'),
                          trailing: Text('${clima.viento} km/h'),
                        ),
                        ListTile(
                          leading: const Icon(Icons.umbrella_outlined),
                          title: const Text('Precipitación'),
                          trailing: Text('${clima.lluvia} mm'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('Fuente meteorológica · Open-Meteo'),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => setState(() => consulta = consultarActual()),
            icon: const Icon(Icons.refresh),
            label: const Text('Actualizar clima'),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => StrengthPage(
                  climaObra: _ClimaDelVaciado(
                    consulta: consulta,
                    ubicacion: gps == null ? ciudad.nombre : 'Mi ubicación',
                  ),
                ),
              ),
            ),
            icon: const Icon(Icons.science_outlined),
            label: const Text('Estimar resistencia'),
          ),
        ],
      ),
    ),
  );
}

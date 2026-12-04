import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

void main() => runApp(const ObraApp());

class ObraApp extends StatelessWidget {
  const ObraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Concreto en Obra',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff285446))),
    home: const ClimaObra(),
  );
}

enum Ciudad {
  oruro('Oruro', -17.9647, -67.1060),
  laPaz('La Paz', -16.4897, -68.1193),
  santaCruz('Santa Cruz de la Sierra', -17.7833, -63.1821);

  const Ciudad(this.nombre, this.latitud, this.longitud);
  final String nombre;
  final double latitud, longitud;
}

class Clima {
  const Clima(this.hora, this.temperatura, this.humedad, this.viento, this.lluvia);
  final String hora;
  final num temperatura, humedad, viento, lluvia;

  static Future<Clima> consultar(Ciudad ciudad) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': ciudad.latitud.toString(),
      'longitude': ciudad.longitud.toString(),
      'current': 'temperature_2m,relative_humidity_2m,wind_speed_10m,precipitation',
      'timezone': 'America/La_Paz',
    });
    const espera = Duration(seconds: 12);
    final cliente = HttpClient()..connectionTimeout = espera;
    try {
      final solicitud = await cliente.getUrl(url).timeout(espera);
      final respuesta = await solicitud.close().timeout(espera);
      if (respuesta.statusCode != HttpStatus.ok) {
        throw const HttpException('El servicio meteorológico no respondió correctamente.');
      }
      final texto = await respuesta.transform(utf8.decoder).join().timeout(espera);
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

class ClimaObra extends StatefulWidget {
  const ClimaObra({super.key});

  @override
  State<ClimaObra> createState() => _ClimaObraState();
}

class _ClimaObraState extends State<ClimaObra> {
  Ciudad ciudad = Ciudad.oruro;
  late Future<Clima> consulta = Clima.consultar(ciudad);

  void cargar(Ciudad seleccion) {
    setState(() {
      ciudad = seleccion;
      consulta = Clima.consultar(seleccion);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Concreto en Obra')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          DropdownButtonFormField<Ciudad>(
            initialValue: ciudad,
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
          const SizedBox(height: 24),
          Text('Clima actual', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          FutureBuilder<Clima>(
            future: consulta,
            builder: (context, estado) {
              if (estado.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final clima = estado.data;
              if (clima == null) {
                return const Text('El clima no está disponible. Revisa tu conexión e intenta de nuevo.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${clima.hora} · Hora de Bolivia'),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(leading: const Icon(Icons.thermostat), title: const Text('Temperatura'), trailing: Text('${clima.temperatura} °C')),
                        ListTile(leading: const Icon(Icons.water_drop_outlined), title: const Text('Humedad'), trailing: Text('${clima.humedad} %')),
                        ListTile(leading: const Icon(Icons.air), title: const Text('Viento'), trailing: Text('${clima.viento} km/h')),
                        ListTile(leading: const Icon(Icons.umbrella_outlined), title: const Text('Precipitación'), trailing: Text('${clima.lluvia} mm')),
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
            onPressed: () => cargar(ciudad),
            icon: const Icon(Icons.refresh),
            label: const Text('Actualizar clima'),
          ),
        ],
      ),
    ),
  );
}

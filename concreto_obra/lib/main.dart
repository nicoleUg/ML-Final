import 'dart:async';

import 'package:flutter/material.dart';

import 'strength.dart';
import 'weather.dart';

export 'weather.dart' show Ciudad, Clima;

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

class ClimaObra extends StatefulWidget {
  const ClimaObra({super.key, this.consultar = Clima.consultar});

  final ConsultarClima consultar;

  @override
  State<ClimaObra> createState() => _ClimaObraState();
}

class _ClimaObraState extends State<ClimaObra> {
  Ciudad ciudad = Ciudad.oruro;
  LugarObra? gps;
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
      final punto = await ubicacionDelDispositivo();
      if (!mounted || solicitud != seleccion) return;
      setState(() {
        gps = punto;
        consulta = consultarActual();
      });
    } catch (error) {
      if (!mounted || solicitud != seleccion) return;
      setState(() => aviso = avisoUbicacion(error));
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
                  origen:
                      gps ??
                      LugarObra(ciudad.nombre, ciudad.latitud, ciudad.longitud),
                  consultarClima: widget.consultar,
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

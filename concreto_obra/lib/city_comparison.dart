import 'package:flutter/material.dart';

import 'weather.dart';

class ComparacionCiudades extends StatefulWidget {
  const ComparacionCiudades({
    super.key,
    required this.edad,
    required this.origen,
    required this.consultar,
  });

  final int edad;
  final LugarObra origen;
  final ConsultarClima consultar;

  @override
  State<ComparacionCiudades> createState() => _ComparacionCiudadesState();
}

class _ComparacionCiudadesState extends State<ComparacionCiudades>
    with AutomaticKeepAliveClientMixin {
  final ciudades = [
    for (final ciudad in Ciudad.values)
      LugarObra(ciudad.nombre, ciudad.latitud, ciudad.longitud),
  ];
  late LugarObra lugarA = ciudades.firstWhere(
    (lugar) => mismoLugar(lugar, widget.origen),
    orElse: () => widget.origen,
  );
  late LugarObra lugarB = ciudades.firstWhere(
    (lugar) => !mismoLugar(lugar, lugarA),
  );
  late LugarObra? gps = ciudades.contains(lugarA) ? null : lugarA;
  Future<List<Clima?>>? consulta;
  bool buscandoGps = false;
  String? avisoGps;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    consultarLugares();
  }

  void consultarLugares() {
    consulta = mismoLugar(lugarA, lugarB)
        ? null
        : Future.wait([cargar(lugarA), cargar(lugarB)]);
  }

  bool mismoLugar(LugarObra a, LugarObra b) =>
      a.latitud == b.latitud && a.longitud == b.longitud;

  Future<void> usarGps() async {
    // Initialize the GPS option from the location selected on the home screen.
    final anterior = gps;
    setState(() {
      buscandoGps = true;
      avisoGps = null;
    });
    try {
      final ubicacion = await ubicacionDelDispositivo();
      if (!mounted) return;
      setState(() {
        gps = ubicacion;
        lugarA = ubicacion;
        if (lugarB == anterior) lugarB = ubicacion;
        consultarLugares();
      });
    } catch (error) {
      if (mounted) setState(() => avisoGps = avisoUbicacion(error));
    } finally {
      if (mounted) setState(() => buscandoGps = false);
    }
  }

  Future<Clima?> cargar(LugarObra lugar) async {
    try {
      return await widget.consultar(lugar.latitud, lugar.longitud);
    } catch (_) {
      return null;
    }
  }

  Widget selector(
    String etiqueta,
    LugarObra seleccionado,
    ValueChanged<LugarObra> cambiar,
  ) {
    return DropdownButtonFormField<LugarObra>(
      key: ValueKey((etiqueta, seleccionado)),
      initialValue: seleccionado,
      isExpanded: true,
      decoration: InputDecoration(labelText: etiqueta),
      items: [
        if (gps case final ubicacion?)
          DropdownMenuItem(value: ubicacion, child: Text(ubicacion.nombre)),
        for (final ciudad in ciudades)
          DropdownMenuItem(value: ciudad, child: Text(ciudad.nombre)),
      ],
      onChanged: buscandoGps
          ? null
          : (opcion) {
              if (opcion != null) {
                setState(() {
                  cambiar(opcion);
                  consultarLugares();
                  avisoGps = null;
                });
              }
            },
    );
  }

  String direccion(num a, num b, String descripcion, String igual) {
    if (a == b) return igual;
    return '$descripcion en ${a > b ? lugarA.nombre : lugarB.nombre}.';
  }

  Widget tarjeta(LugarObra lugar, Clima? clima) => Card(
    child: ListTile(
      title: Text(lugar.nombre),
      subtitle: Text(
        clima == null
            ? 'Clima no disponible. Pulsa Comparar clima para reintentar.'
            : '${decimal(clima.temperatura)} °C · Humedad ${decimal(clima.humedad)} %\n'
                  'Viento ${decimal(clima.viento)} km/h · Precipitación ${decimal(clima.lluvia)} mm\n'
                  'Hora del dato: ${clima.hora} (Bolivia)',
      ),
    ),
  );

  String decimal(num value) => value.toString().replaceFirst('.', ',');

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final repetido = mismoLugar(lugarA, lugarB);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          'Comparar clima para esta mezcla',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text('Misma dosificación y edad de curado (${widget.edad} días).'),
        const Text(
          'Los MPa de arriba se estiman con la mezcla y la edad. '
          'El clima actual orienta sobre el secado superficial. '
          'El modelo no calcula una diferencia de resistencia entre ciudades.',
        ),
        selector('Ubicación A', lugarA, (lugar) => lugarA = lugar),
        selector('Ubicación B', lugarB, (lugar) => lugarB = lugar),
        OutlinedButton.icon(
          onPressed: buscandoGps ? null : usarGps,
          icon: const Icon(Icons.my_location),
          label: Text(
            buscandoGps ? 'Buscando ubicación…' : 'Usar mi ubicación en A',
          ),
        ),
        if (avisoGps != null) Text(avisoGps!),
        FilledButton.tonal(
          onPressed: repetido || buscandoGps
              ? null
              : () => setState(consultarLugares),
          child: const Text('Comparar clima'),
        ),
        if (repetido) const Text('Elige dos ubicaciones distintas.'),
        if (consulta case final resultado?)
          FutureBuilder<List<Clima?>>(
            future: resultado,
            builder: (context, estado) {
              if (estado.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final [a, b] = estado.requireData;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tarjeta(lugarA, a),
                  tarjeta(lugarB, b),
                  if (a != null && b != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Diferencias para el vaciado',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      direccion(
                        a.temperatura,
                        b.temperatura,
                        'Aire más cálido',
                        'Misma temperatura del aire.',
                      ),
                    ),
                    Text(
                      direccion(
                        -a.humedad,
                        -b.humedad,
                        'Aire más seco',
                        'Misma humedad relativa.',
                      ),
                    ),
                    Text(
                      direccion(
                        a.viento,
                        b.viento,
                        'Mayor velocidad del viento',
                        'Misma velocidad del viento.',
                      ),
                    ),
                    const Text(
                      'El calor, el aire seco y el viento pueden acelerar '
                      'el secado del concreto fresco y favorecer fisuras tempranas. '
                      'También influyen la temperatura del concreto y su protección.',
                    ),
                  ],
                  if (a != null || b != null) const Text('Fuente · Open-Meteo'),
                ],
              );
            },
          ),
      ],
    );
  }
}

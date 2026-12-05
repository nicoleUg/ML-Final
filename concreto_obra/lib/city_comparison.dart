import 'package:flutter/material.dart';

import 'weather.dart';

typedef ResultadoClima = ({Clima? clima, Object? error});

class ComparacionCiudades extends StatefulWidget {
  const ComparacionCiudades({
    super.key,
    required this.edad,
    required this.origen,
    required this.consultar,
    this.ahora = DateTime.now,
  });

  final int edad;
  final LugarObra origen;
  final ConsultarClima consultar;
  final DateTime Function() ahora;

  @override
  State<ComparacionCiudades> createState() => _ComparacionCiudadesState();
}

class _ComparacionCiudadesState extends State<ComparacionCiudades> {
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
  Future<ResultadoClima>? consultaA;
  Future<ResultadoClima>? consultaB;
  bool buscandoGps = false;
  bool planeando = false;
  String? avisoGps;
  String? avisoHora;
  late DateTime elegido = siguienteHoraBolivia();

  DateTime siguienteHoraBolivia() {
    final ahora = widget.ahora().toUtc().subtract(const Duration(hours: 4));
    return DateTime.utc(ahora.year, ahora.month, ahora.day, ahora.hour + 1);
  }

  DateTime? get momento =>
      planeando ? elegido.add(const Duration(hours: 4)) : null;

  @override
  void initState() {
    super.initState();
    consultarLugares();
  }

  void consultarLugares() {
    final hora = momento;
    final hoy = widget.ahora().toUtc();
    avisoHora =
        hora != null &&
            (!hora.isAfter(hoy) ||
                hora.difference(hoy) > const Duration(hours: 120))
        ? 'Elige una hora futura dentro de los próximos cinco días.'
        : null;
    if (mismoLugar(lugarA, lugarB) || avisoHora != null) {
      consultaA = consultaB = null;
      return;
    }
    consultaA = consultarLugar(lugarA, hora);
    consultaB = consultarLugar(lugarB, hora);
  }

  Future<ResultadoClima> consultarLugar(LugarObra lugar, DateTime? hora) async {
    try {
      final clima = await widget.consultar(lugar.latitud, lugar.longitud, hora);
      return (clima: clima, error: null);
    } catch (error) {
      return (clima: null, error: error);
    }
  }

  Future<void> elegirFecha() async {
    final local = widget.ahora().toUtc().subtract(const Duration(hours: 4));
    final fecha = await showDatePicker(
      context: context,
      firstDate: DateTime(local.year, local.month, local.day),
      lastDate: DateTime(local.year, local.month, local.day + 5),
      initialDate: DateTime(elegido.year, elegido.month, elegido.day),
    );
    if (fecha == null || !mounted) return;
    setState(() {
      elegido = DateTime.utc(fecha.year, fecha.month, fecha.day, elegido.hour);
      consultarLugares();
    });
  }

  bool mismoLugar(LugarObra a, LugarObra b) =>
      a.latitud == b.latitud && a.longitud == b.longitud;

  Future<void> usarGps() async {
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

  Widget selector(
    String etiqueta,
    LugarObra seleccionado,
    ValueChanged<LugarObra> cambiar,
  ) => DropdownButtonFormField<LugarObra>(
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
            if (opcion == null) return;
            setState(() {
              cambiar(opcion);
              consultarLugares();
              avisoGps = null;
            });
          },
  );

  String decimal(num value) => value
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '')
      .replaceFirst('.', ',');

  String situacion(num temperatura) => switch (temperatura) {
    < 5 => 'Aire frío',
    < 15 => 'Aire fresco',
    >= 30 => 'Aire caluroso',
    _ => 'Aire templado',
  };

  String formatoHora(int hora) => '${hora.toString().padLeft(2, '0')}:00';

  Widget tarjeta(
    LugarObra lugar,
    AsyncSnapshot<ResultadoClima> estado,
    VoidCallback reintentar,
  ) {
    if (estado.connectionState != ConnectionState.done) {
      return Card(
        child: ListTile(
          title: Text(lugar.nombre),
          subtitle: const LinearProgressIndicator(),
        ),
      );
    }
    final clima = estado.data?.clima;
    if (clima == null) {
      return Card(
        child: ListTile(
          title: Text(lugar.nombre),
          subtitle: Text(weatherMessage(estado.data?.error)),
          trailing: TextButton(
            onPressed: reintentar,
            child: const Text('Reintentar'),
          ),
        ),
      );
    }
    final time = clima.hora.split(' · ').last;
    final precip = clima.lluvia > 0
        ? (planeando ? 'Precipitación prevista' : 'Precipitación reportada')
        : 'Intensidad de precipitación';
    return Card(
      child: ListTile(
        title: Text(
          '${lugar.nombre} · $time · ${decimal(clima.temperatura)} °C · ${situacion(clima.temperatura)}',
        ),
        subtitle: Text(
          'Humedad relativa ${decimal(clima.humedad)} % · Viento ${decimal(clima.viento)} km/h\n'
          '$precip: ${decimal(clima.lluvia)} mm/h\n'
          'Hora del dato: ${clima.hora} (Bolivia)',
        ),
      ),
    );
  }

  Widget recomendacionLocal(
    LugarObra lugar,
    Clima clima,
    List<String> factores,
  ) {
    final lluvia = clima.lluvia <= 0
        ? ''
        : ' Hay precipitación ${planeando ? 'prevista' : 'reportada'} '
              '(${decimal(clima.lluvia)} mm/h). Revisa la protección prevista ante lluvia.';
    final diferencia = factores.isEmpty
        ? ' Verifica en obra la humedad, el viento y la exposición.'
        : ' Considera ${factores.join(', ')} al verificar las condiciones '
              'en obra y revisar la protección inicial del plan de curado.';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        '${lugar.nombre} · Humedad relativa ${decimal(clima.humedad)} %, '
        '${situacion(clima.temperatura).toLowerCase()} a ${decimal(clima.temperatura)} °C '
        'y viento de ${decimal(clima.viento)} km/h.$diferencia$lluvia',
      ),
    );
  }

  Widget resumen(Clima a, Clima b) {
    final factoresA = <String>[];
    final factoresB = <String>[];
    void factor(num difference, num threshold, String text) {
      if (difference >= threshold) factoresA.add(text);
      if (difference <= -threshold) factoresB.add(text);
    }

    factor(b.humedad - a.humedad, 5, 'aire más seco');
    factor(a.viento - b.viento, 3, 'viento más fuerte');
    factor(a.temperatura - b.temperatura, 1, 'aire más cálido');
    final humedad = (a.humedad - b.humedad).abs();
    final masSeco = a.humedad < b.humedad ? lugarA.nombre : lugarB.nombre;
    final masHumedo = a.humedad < b.humedad ? lugarB.nombre : lugarA.nombre;
    final conclusion = switch ((factoresA.isNotEmpty, factoresB.isNotEmpty)) {
      (true, true) =>
        'Los factores de secado se reparten: ${lugarA.nombre} tiene '
            '${factoresA.join(', ')} y ${lugarB.nombre} tiene ${factoresB.join(', ')}. '
            'Con estos datos no se puede determinar dónde secará más rápido la superficie.',
      (true, false) => conclusionLocal(lugarA, factoresA),
      (false, true) => conclusionLocal(lugarB, factoresB),
      (false, false) =>
        'La humedad, el viento y la temperatura son similares entre ambas ubicaciones.',
    };
    final diferencia = (a.temperatura - b.temperatura).abs();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Diferencias para el vaciado',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          '${lugarA.nombre}: ${decimal(a.humedad)} % HR · ${lugarB.nombre}: ${decimal(b.humedad)} % HR.',
        ),
        Text(
          humedad == 0
              ? 'Misma humedad relativa: 0 puntos porcentuales de diferencia.'
              : '$masSeco tiene ${decimal(humedad)} puntos porcentuales menos de humedad que $masHumedo.',
        ),
        Text('Diferencia de temperatura: ${decimal(diferencia)} °C.'),
        if (a.temperatura != b.temperatura)
          Text(
            'Aire más cálido en ${a.temperatura > b.temperatura ? lugarA.nombre : lugarB.nombre}.',
          ),
        if (a.humedad != b.humedad) Text('Aire más seco en $masSeco.'),
        if (!planeando && a.hora != b.hora)
          const Text(
            'Los datos actuales corresponden a horas distintas. Revisa la hora de cada tarjeta.',
          ),
        const SizedBox(height: 12),
        Text(
          'Recomendación para el vaciado',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        recomendacionLocal(lugarA, a, factoresA),
        recomendacionLocal(lugarB, b, factoresB),
        const SizedBox(height: 8),
        Text(conclusion),
      ],
    );
  }

  String conclusionLocal(LugarObra lugar, List<String> factores) {
    final coinciden = factores.contains('aire más seco') && factores.length > 1;
    final efecto = coinciden
        ? 'La combinación puede favorecer un secado superficial más rápido del concreto fresco.'
        : 'Este factor puede favorecer el secado superficial del concreto fresco.';
    return '${lugar.nombre} concentra los factores observados: ${factores.join(', ')}. $efecto '
        'Verifica las condiciones en obra y revisa la protección inicial prevista en el plan de curado.';
  }

  @override
  Widget build(BuildContext context) {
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
          'Los MPa se estiman con la dosificación y la edad. El clima orienta sobre el secado superficial; el modelo no estima diferencias de resistencia entre ubicaciones.',
        ),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Ahora')),
            ButtonSegment(value: true, label: Text('Planear vaciado')),
          ],
          selected: {planeando},
          onSelectionChanged: (value) => setState(() {
            planeando = value.single;
            if (planeando &&
                !elegido
                    .add(const Duration(hours: 4))
                    .isAfter(widget.ahora().toUtc())) {
              elegido = siguienteHoraBolivia();
            }
            consultarLugares();
          }),
        ),
        if (planeando) ...[
          OutlinedButton(
            onPressed: elegirFecha,
            child: Text(
              'Fecha (Bolivia): ${elegido.toIso8601String().substring(0, 10)}',
            ),
          ),
          DropdownButtonFormField<int>(
            key: ValueKey(elegido.hour),
            initialValue: elegido.hour,
            decoration: const InputDecoration(labelText: 'Hora (Bolivia)'),
            items: [
              for (var i = 0; i < 24; i++)
                DropdownMenuItem(value: i, child: Text(formatoHora(i))),
            ],
            onChanged: (hora) {
              if (hora == null) return;
              setState(() {
                elegido = DateTime.utc(
                  elegido.year,
                  elegido.month,
                  elegido.day,
                  hora,
                );
                consultarLugares();
              });
            },
          ),
        ],
        if (avisoHora != null) Text(avisoHora!),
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
        if (repetido) const Text('Elige dos ubicaciones distintas.'),
        if (consultaA != null && consultaB != null)
          FutureBuilder<ResultadoClima>(
            future: consultaA,
            builder: (context, a) => FutureBuilder<ResultadoClima>(
              future: consultaB,
              builder: (context, b) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    planeando ? 'Pronóstico horario' : 'Condiciones actuales',
                  ),
                  tarjeta(
                    lugarA,
                    a,
                    () => setState(() {
                      consultaA = consultarLugar(lugarA, momento);
                    }),
                  ),
                  tarjeta(
                    lugarB,
                    b,
                    () => setState(() {
                      consultaB = consultarLugar(lugarB, momento);
                    }),
                  ),
                  if (a.connectionState == ConnectionState.done &&
                      b.connectionState == ConnectionState.done)
                    if (a.data?.clima != null && b.data?.clima != null)
                      resumen(a.requireData.clima!, b.requireData.clima!)
                    else
                      const Text(
                        'La comparación estará disponible cuando haya datos válidos de ambas ubicaciones.',
                      ),
                  const Text('Fuente · Tomorrow.io'),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

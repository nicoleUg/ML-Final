import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'city_comparison.dart';
import 'device.dart';
import 'weather.dart';

const ingredients = <String, String>{
  'cement': 'Cemento',
  'slag': 'Escoria',
  'fly_ash': 'Ceniza volante',
  'water': 'Agua',
  'superplasticizer': 'Superplastificante',
  'coarse_aggregate': 'Agregado grueso',
  'fine_aggregate': 'Agregado fino',
  'age': 'Edad de curado',
};

const renderServiceUrl = 'https://concreto-en-obra-api.onrender.com';
final renderEndpoint = Uri.parse(renderServiceUrl);

typedef ServiceRequest =
    Future<Map<String, dynamic>> Function(
      Uri base,
      String path, {
      Map<String, Object>? body,
    });

class ServiceException implements Exception {
  const ServiceException(this.message);
  final String message;
}

Future<Map<String, dynamic>> requestService(
  Uri base,
  String path, {
  Map<String, Object>? body,
}) async {
  const wait = Duration(seconds: 75);
  final client = HttpClient()..connectionTimeout = wait;
  try {
    final request = await client
        .openUrl(body == null ? 'GET' : 'POST', base.replace(path: path))
        .timeout(wait);
    request.followRedirects = false;
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(wait);
    final data = await response.transform(utf8.decoder).join().timeout(wait);
    if (response.statusCode != 200) {
      final details =
          response.headers.contentType?.mimeType == 'application/json'
          ? jsonDecode(data)
          : null;
      final message = details is Map ? details['error'] : null;
      throw ServiceException(
        message is String
            ? message
            : 'Render no respondió correctamente. Intenta de nuevo.',
      );
    }
    return jsonDecode(data) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

String mpa(Map<String, dynamic> prediction) =>
    '${(prediction['mpa'] as num).toStringAsFixed(2).replaceFirst('.', ',')} MPa';

String predictionTime(Map<String, dynamic> prediction) {
  final bolivia = DateTime.parse(
    prediction['time'] as String,
  ).toUtc().subtract(const Duration(hours: 4));
  return '${bolivia.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} (Bolivia)';
}

String predictionDetail(Map<String, dynamic> prediction) {
  final time = predictionTime(prediction);
  final warnings = prediction['below_training_range'];
  if (warnings is! List || warnings.isEmpty) return time;
  final names = warnings.map((field) => ingredients[field] ?? field).join(', ');
  return '$time\nEstimación experimental · $names por debajo del mínimo del modelo.';
}

class StrengthPage extends StatefulWidget {
  const StrengthPage({
    super.key,
    this.request = requestService,
    this.origen = const LugarObra('Oruro', -17.9715, -67.0932),
    this.consultarClima = Clima.consultar,
  });

  final ServiceRequest request;
  final LugarObra origen;
  final ConsultarClima consultarClima;

  @override
  State<StrengthPage> createState() => _StrengthPageState();
}

class _StrengthPageState extends State<StrengthPage> {
  final form = GlobalKey<FormState>();
  final fields = {
    for (final key in ingredients.keys) key: TextEditingController(),
  };
  late final Future<List<Map<String, dynamic>>> restored;
  List<Map<String, dynamic>> history = [];
  Map<String, dynamic>? result;
  int? edadEstimada;
  bool sending = false;
  bool allowLowAggregates = false;
  String? message;

  @override
  void initState() {
    super.initState();
    restored = loadHistory();
    unawaited(
      restored.then((entries) {
        if (mounted && result == null) setState(() => history = entries);
      }),
    );
  }

  Future<List<Map<String, dynamic>>> loadHistory() async {
    try {
      final saved = await device.invokeMethod<String>('loadEstimates');
      if (saved == null) return [];
      return (jsonDecode(saved) as List).cast<Map<String, dynamic>>();
    } on PlatformException {
      return [];
    } on MissingPluginException {
      return [];
    } on FormatException {
      return [];
    } on TypeError {
      return [];
    }
  }

  double? readNumber(String? value) =>
      double.tryParse((value ?? '').trim().replaceAll(',', '.'));

  void invalidateEstimate() {
    if (result == null && message == null) return;
    setState(() {
      result = null;
      edadEstimada = null;
      message = null;
    });
  }

  String? validate(String key, String? value) {
    final number = readNumber(value);
    if (number == null || !number.isFinite || number < 0)
      return 'Ingresa un número válido.';
    if (key == 'age' && (number < 1 || number != number.truncateToDouble())) {
      return 'Ingresa una edad en días enteros mayor que cero.';
    }
    return null;
  }

  Future<void> predict() async {
    if (!form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    // For exactly 1 m³, quantities are already in kg/m³ using 1 kg/L for water.
    final mix = {
      for (final entry in fields.entries)
        entry.key: readNumber(entry.value.text)!,
    };
    setState(() {
      sending = true;
      message = null;
      result = null;
      edadEstimada = null;
    });
    try {
      final response = await widget.request(
        renderEndpoint,
        '/estimate',
        body: {'mix': mix, 'allow_low_aggregates': allowLowAggregates},
      );
      if (response['mpa'] is! num) throw const FormatException();
      final entry = {
        ...response,
        'time': DateTime.now().toUtc().toIso8601String(),
      };
      await restored;
      if (!mounted) return;
      setState(() {
        result = entry;
        edadEstimada = mix['age']!.toInt();
        history = [entry, ...history.take(29)];
      });
      try {
        await device.invokeMethod<void>('saveEstimates', jsonEncode(history));
      } on PlatformException {
        if (mounted)
          setState(
            () =>
                message = 'No se pudo guardar el historial en el dispositivo.',
          );
      } on MissingPluginException {
        // Non-iOS test hosts do not provide the device channel.
      }
    } on ServiceException catch (error) {
      if (mounted) setState(() => message = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Render no respondió. Comprueba tu acceso a Internet e intenta de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Estimar resistencia'),
      actions: [
        IconButton(
          tooltip: 'Demostración automática',
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => DemoPage(request: widget.request),
            ),
          ),
          icon: const Icon(Icons.play_circle_outline),
        ),
      ],
    ),
    body: SafeArea(
      child: Form(
        key: form,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Cantidades para 1 m³ de concreto',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final entry in ingredients.entries)
              TextFormField(
                controller: fields[entry.key],
                enabled: !sending,
                onChanged: (_) => invalidateEstimate(),
                validator: (value) => validate(entry.key, value),
                keyboardType: TextInputType.numberWithOptions(
                  decimal: entry.key != 'age',
                ),
                decoration: InputDecoration(
                  labelText: switch (entry.key) {
                    'age' => '${entry.value} (días)',
                    'water' => '${entry.value} (L)',
                    _ => '${entry.value} (kg)',
                  },
                ),
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: allowLowAggregates,
              onChanged: sending
                  ? null
                  : (value) {
                      setState(() => allowLowAggregates = value ?? false);
                      invalidateEstimate();
                    },
              title: const Text('Probar agregados por debajo del mínimo'),
            ),
            FilledButton(
              onPressed: sending ? null : predict,
              child: Text(sending ? 'Calculando…' : 'Calcular resistencia'),
            ),
            if (sending) ...[
              const LinearProgressIndicator(),
              const Text(
                'Render puede tardar unos segundos si el servicio está iniciando.',
              ),
            ],
            if (message != null) Text(message!),
            if (result != null) ...[
              Card(
                child: ListTile(
                  title: Text('Estimación manual · ${mpa(result!)}'),
                  subtitle: Text(predictionDetail(result!)),
                ),
              ),
              ComparacionCiudades(
                edad: edadEstimada!,
                origen: widget.origen,
                consultar: widget.consultarClima,
              ),
            ],
            const SizedBox(height: 20),
            Text(
              'Historial en este dispositivo',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (history.isEmpty) const Text('Aún no hay predicciones.'),
            for (final entry in history)
              ListTile(
                title: Text(mpa(entry)),
                subtitle: Text(predictionDetail(entry)),
              ),
          ],
        ),
      ),
    ),
  );
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key, required this.request});

  final ServiceRequest request;

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  late final Timer timer;
  bool loading = false;
  Map<String, dynamic>? data;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
    timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(refresh()),
    );
  }

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    try {
      final response = await widget.request(renderEndpoint, '/demo');
      if (mounted)
        setState(() {
          data = response;
          error = null;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'No se pudo consultar la demostración. Se reintentará.',
        );
    } finally {
      loading = false;
    }
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = (data?['history'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final generator = data?['generator'] as Map?;
    final status = switch (generator?['state']) {
      'running' => 'Generador activo',
      'invalid' => 'El generador envió una mezcla inválida.',
      'paused' => 'Generador en pausa',
      _ => 'Esperando al generador',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Demostración automática')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (data == null && error == null)
              const LinearProgressIndicator()
            else
              Text(error ?? status),
            if (history.isNotEmpty)
              Card(
                child: ListTile(
                  title: Text('Última simulación · ${mpa(history.first)}'),
                  subtitle: Text(predictionTime(history.first)),
                ),
              ),
            for (final entry in history.skip(1))
              ListTile(
                title: Text(mpa(entry)),
                subtitle: Text(predictionTime(entry)),
              ),
          ],
        ),
      ),
    );
  }
}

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
  'coarse_aggregate': 'Grava',
  'fine_aggregate': 'Arena',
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
  const ServiceException(this.message, {this.field});
  final String message;
  final String? field;

  static ServiceException fromResponse(int status, Object? message) {
    if (status == 422 && message is String) {
      final range = RegExp(
        r'^([a-z_]+) debe estar entre (\d+(?:\.\d+)?) y (\d+(?:\.\d+)?)\.$',
      ).firstMatch(message);
      if (range != null && ingredients.containsKey(range[1])) {
        final field = range[1]!;
        final low = range[2]!.replaceAll('.', ',');
        final high = range[3]!.replaceAll('.', ',');
        return ServiceException(
          '${ingredients[field]}: ingresa entre $low y $high ${ingredientUnit(field)}.',
          field: field,
        );
      }
    }
    return ServiceException(
      status < 500 && message is String
          ? message
          : 'El servicio de estimación no está disponible ahora. Intenta de nuevo.',
    );
  }
}

String ingredientUnit(String key) => switch (key) {
  'water' => 'L',
  'age' => 'días',
  _ => 'kg',
};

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
      throw ServiceException.fromResponse(response.statusCode, message);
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
  final fieldKeys = {
    for (final key in ingredients.keys)
      key: GlobalKey<FormFieldState<String>>(),
  };
  late final Future<List<Map<String, dynamic>>> restored;
  List<Map<String, dynamic>> history = [];
  Map<String, dynamic>? result;
  int? edadEstimada;
  bool sending = false;
  bool allowLowAggregates = false;
  String? message;
  final fieldErrors = <String, String>{};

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

  double? readNumber(String? value) {
    final input = (value ?? '').trim();
    if (!RegExp(r'^(?:\d+(?:[.,]\d+)?|[.,]\d+)$').hasMatch(input)) {
      return null;
    }
    return double.tryParse(input.replaceAll(',', '.'));
  }

  void invalidateEstimate([String? field]) {
    setState(() {
      result = null;
      edadEstimada = null;
      message = null;
      fieldErrors.remove(field);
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
    if (sending) return;
    if (!form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    // For exactly 1 m³, quantities are already in kg/m³ using 1 kg/L for water.
    final mix = {
      for (final entry in fields.entries)
        entry.key: readNumber(entry.value.text)!,
    };
    setState(() {
      sending = true;
      fieldErrors.clear();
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
      if (mounted) {
        final field = error.field;
        setState(() {
          if (field == null) {
            message = error.message;
          } else {
            fieldErrors[field] = error.message;
          }
        });
        final fieldContext = fieldKeys[field]?.currentContext;
        if (fieldContext != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (fieldContext.mounted) {
              unawaited(
                Scrollable.ensureVisible(
                  fieldContext,
                  duration: const Duration(milliseconds: 250),
                  alignment: 0.3,
                ),
              );
            }
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'No se pudo conectar con el servicio. Comprueba tu acceso a Internet e intenta de nuevo.',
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
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Cantidades para 1 m³ de concreto',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final entry in ingredients.entries)
                TextFormField(
                  key: fieldKeys[entry.key],
                  controller: fields[entry.key],
                  enabled: !sending,
                  onChanged: (_) => invalidateEstimate(entry.key),
                  validator: (value) => validate(entry.key, value),
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: entry.key != 'age',
                  ),
                  decoration: InputDecoration(
                    labelText: '${entry.value} (${ingredientUnit(entry.key)})',
                    errorText: fieldErrors[entry.key],
                    errorMaxLines: 3,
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

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'city_comparison.dart';
import 'device.dart';
import 'service.dart';
import 'weather.dart';

export 'service.dart' show renderServiceUrl, requestService, ServiceException;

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

String ingredientUnit(String key) => switch (key) {
  'water' => 'L',
  'age' => 'días',
  _ => 'kg',
};

String mpa(Map<String, dynamic> prediction) =>
    '${(prediction['mpa'] as num).toStringAsFixed(2).replaceFirst('.', ',')} MPa';

String predictionTime(Map<String, dynamic> prediction) {
  final bolivia = DateTime.parse(
    prediction['time'] as String,
  ).toUtc().subtract(const Duration(hours: 4));
  return '${bolivia.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} (Bolivia)';
}

void openPrediction(
  BuildContext context,
  Map<String, dynamic> entry, {
  bool simulated = false,
}) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => PredictionDetail(entry: entry, simulated: simulated),
    ),
  );
}

class PredictionDetail extends StatelessWidget {
  const PredictionDetail({
    super.key,
    required this.entry,
    required this.simulated,
  });

  final Map<String, dynamic> entry;
  final bool simulated;

  @override
  Widget build(BuildContext context) {
    final mix = entry['mix'];
    final hasMix =
        mix is Map && ingredients.keys.every((key) => mix[key] is num);
    return Scaffold(
      appBar: AppBar(title: const Text('Detalle de la estimación')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(mpa(entry), style: Theme.of(context).textTheme.headlineMedium),
            Text(predictionTime(entry)),
            if (simulated) const Text('Simulación'),
            const SizedBox(height: 16),
            if (hasMix) ...[
              Text(
                'Dosificación para 1 m³',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final field in ingredients.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(field.value),
                  trailing: Text(
                    '${mix[field.key].toString().replaceFirst(RegExp(r'\.0$'), '').replaceFirst('.', ',')} ${ingredientUnit(field.key)}',
                  ),
                ),
            ] else
              const Text('Dosificación no guardada en este registro'),
          ],
        ),
      ),
    );
  }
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
    final mix = Map<String, double>.unmodifiable({
      for (final entry in fields.entries)
        entry.key: readNumber(entry.value.text)!,
    });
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
        body: {'mix': mix},
      );
      if (response['mpa'] is! num) throw const FormatException();
      final entry = {
        'mpa': response['mpa'],
        'time': DateTime.now().toUtc().toIso8601String(),
        'mix': mix,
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
        final field = fieldKeys.containsKey(error.field) ? error.field : null;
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
                    subtitle: Text(predictionTime(result!)),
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
                  subtitle: Text(predictionTime(entry)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openPrediction(context, entry),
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
      const Duration(seconds: 2),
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
          () => error = 'Error de conexión. Se reintentará la consulta.',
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
      'invalid' => 'Envío rechazado',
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
            if (error == null &&
                generator?['state'] == 'invalid' &&
                generator?['error'] is String)
              Text(generator!['error'] as String),
            if (error == null &&
                data != null &&
                generator?['state'] == 'waiting')
              const Text(
                'Desde la computadora, abre la carpeta del proyecto y ejecuta '
                'python ml/generator.py --url https://concreto-en-obra-api.onrender.com '
                '--interval 5 con la clave configurada en el entorno local.',
              ),
            if (history.isNotEmpty)
              Card(
                child: ListTile(
                  title: Text('Última simulación · ${mpa(history.first)}'),
                  subtitle: Text(predictionTime(history.first)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      openPrediction(context, history.first, simulated: true),
                ),
              ),
            for (final entry in history.skip(1))
              ListTile(
                title: Text('Simulación · ${mpa(entry)}'),
                subtitle: Text(predictionTime(entry)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openPrediction(context, entry, simulated: true),
              ),
          ],
        ),
      ),
    );
  }
}

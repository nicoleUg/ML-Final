import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';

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

Uri? serviceUrl(String value) {
  final url = Uri.tryParse(value.trim());
  if (url == null ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      (url.path.isNotEmpty && url.path != '/')) {
    return null;
  }
  if (url.scheme == 'https') return url;
  if (url.scheme != 'http') return null;
  final host = url.host.toLowerCase();
  final address = InternetAddress.tryParse(host);
  if (address?.type == InternetAddressType.IPv4) {
    final bytes = address!.rawAddress;
    final local =
        bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
    return local ? url : null;
  }
  return host.endsWith('.local') ? url : null;
}

class ServiceException implements Exception {
  const ServiceException(this.message);
  final String message;
}

Future<Map<String, dynamic>> requestService(
  Uri base,
  String path, {
  Map<String, Object>? body,
  String? token,
}) async {
  final wait = Duration(seconds: base.scheme == 'https' ? 45 : 4);
  final client = HttpClient()..connectionTimeout = wait;
  try {
    final request = await client
        .openUrl(body == null ? 'GET' : 'POST', base.replace(path: path))
        .timeout(wait);
    request.followRedirects = false;
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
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
            : 'El servicio respondió HTTP ${response.statusCode}.',
      );
    }
    final json = jsonDecode(data) as Map<String, dynamic>;
    return json;
  } finally {
    client.close(force: true);
  }
}

String recordId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class StrengthPage extends StatefulWidget {
  const StrengthPage({super.key, this.request = requestService});

  final Future<Map<String, dynamic>> Function(
    Uri,
    String, {
    Map<String, Object>? body,
    String? token,
  })
  request;

  @override
  State<StrengthPage> createState() => _StrengthPageState();
}

class _StrengthPageState extends State<StrengthPage> {
  final form = GlobalKey<FormState>();
  final address = TextEditingController();
  final accessCode = TextEditingController();
  final volume = TextEditingController(text: '1');
  final fields = {
    for (final key in ingredients.keys) key: TextEditingController(),
  };
  Uri? endpoint;
  String? token;
  Timer? timer;
  bool polling = false;
  bool sending = false;
  bool connected = false;
  bool allowLowAggregates = false;
  String connection = 'Configura la URL del servicio.';
  String? formMessage;
  Map<String, dynamic>? state;
  Map<String, dynamic>? manual;
  Map<String, Object>? pending;
  String? pendingRecipe;

  @override
  void initState() {
    super.initState();
    unawaited(restore());
    timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(refresh()),
    );
  }

  Future<void> restore() async {
    String? saved;
    try {
      saved = await device.invokeMethod<String>('loadService');
    } on PlatformException {
      // The URL can still be configured for this session.
    } on MissingPluginException {
      // The desktop analyzer and test hosts do not have the iOS channel.
    }
    if (!mounted || address.text.isNotEmpty) return;
    address.text =
        saved ?? const String.fromEnvironment('CONCRETO_SERVICE_URL');
    if (address.text.isNotEmpty) await connect();
  }

  Future<void> connect() async {
    FocusScope.of(context).unfocus();
    final url = serviceUrl(address.text);
    if (url == null) {
      setState(
        () => connection =
            'Usa una URL HTTPS o HTTP con una IP privada o un nombre .local.',
      );
      return;
    }
    setState(() {
      endpoint = url;
      token = url.scheme == 'https' ? accessCode.text.trim() : null;
      connected = false;
      connection = 'Conectando…';
      state = null;
      manual = null;
      formMessage = null;
      pending = null;
    });
    unawaited(refresh());
    try {
      await device.invokeMethod<void>('saveService', url.toString());
    } on PlatformException {
      // Keep using the configured URL for this session.
    } on MissingPluginException {
      // Persistence is provided by the native iOS host.
    }
  }

  Future<void> refresh() async {
    final url = endpoint;
    if (polling || url == null) return;
    polling = true;
    try {
      final next = await widget.request(url, '/state', token: token);
      if (!mounted || !identical(endpoint, url)) return;
      if (next['history'] is! List ||
          next['ranges'] is! Map ||
          next['generator'] is! Map) {
        throw const FormatException();
      }
      setState(() {
        connected = true;
        connection = 'Servicio conectado';
        state = next;
      });
    } on ServiceException catch (error) {
      if (!mounted || !identical(endpoint, url)) return;
      setState(() {
        connected = false;
        connection = error.message;
      });
    } catch (_) {
      if (!mounted || !identical(endpoint, url)) return;
      setState(() {
        connected = false;
        connection =
            'Sin conexión. Comprueba el servicio, la red Wi-Fi y el permiso de red local.';
      });
    } finally {
      polling = false;
    }
  }

  List<dynamic>? range(String key) => (state?['ranges'] as Map?)?[key] as List?;
  double? readNumber(String? text) =>
      double.tryParse((text ?? '').trim().replaceAll(',', '.'));

  double? get batchVolume {
    final value = readNumber(volume.text);
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  // The model expects kilograms per cubic metre. For mixing water, use 1 kg/L.
  double modelValue(String key, double amount, double cubicMetres) =>
      key == 'age' ? amount : amount / cubicMetres;

  String formatAmount(num value) => value
      .toStringAsFixed(4)
      .replaceFirst(RegExp(r'\.?0+$'), '')
      .replaceAll('.', ',');

  String? validate(String key, String? text) {
    final number = readNumber(text);
    if (number == null || !number.isFinite || number < 0)
      return 'Ingresa un número válido.';
    if (key == 'age' && number != number.truncateToDouble())
      return 'Ingresa días enteros.';
    final bounds = range(key);
    final cubicMetres = batchVolume;
    if (bounds != null && cubicMetres != null) {
      final normalized = modelValue(key, number, cubicMetres);
      final allowLow =
          allowLowAggregates &&
          (key == 'coarse_aggregate' || key == 'fine_aggregate');
      if ((!allowLow && normalized < bounds[0]) || normalized > bounds[1]) {
        final scale = key == 'age' ? 1.0 : cubicMetres;
        final minimum = allowLow ? 0 : bounds[0] * scale;
        return 'Usa un valor entre ${formatAmount(minimum)} '
            'y ${formatAmount(bounds[1] * scale)}.';
      }
    }
    return null;
  }

  Future<void> predict() async {
    if (!form.currentState!.validate()) return;
    final url = endpoint!;
    final cubicMetres = batchVolume!;
    final mix = {
      for (final entry in fields.entries)
        entry.key: modelValue(
          entry.key,
          readNumber(entry.value.text)!,
          cubicMetres,
        ),
    };
    final data = {'mix': mix, 'allow_low_aggregates': allowLowAggregates};
    final recipe = jsonEncode(data);
    if (pending == null || pendingRecipe != recipe) {
      pending = {'id': recordId(), ...data};
      pendingRecipe = recipe;
    }
    setState(() {
      sending = true;
      formMessage = null;
    });
    try {
      final result = await widget.request(
        url,
        '/predict',
        body: pending,
        token: token,
      );
      if (!mounted || !identical(endpoint, url)) return;
      setState(() {
        pending = null;
        manual = result;
      });
      unawaited(refresh());
    } on ServiceException catch (error) {
      if (!mounted || !identical(endpoint, url)) return;
      setState(() {
        pending = null;
        formMessage = error.message;
      });
    } catch (_) {
      if (!mounted || !identical(endpoint, url)) return;
      setState(
        () => formMessage =
            'No se recibió una respuesta. Reintenta la estimación.',
      );
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  String mpa(Map<String, dynamic> prediction) =>
      '${(prediction['mpa'] as num).toStringAsFixed(2).replaceFirst('.', ',')} MPa';

  String predictionDetail(Map<String, dynamic> prediction) {
    final fields = prediction['below_training_range'];
    if (fields is! List || fields.isEmpty) return time(prediction);
    final names = fields.map((field) => ingredients[field] ?? field).join(', ');
    return '${time(prediction)}\nExperimental · $names por debajo del rango del modelo.';
  }

  String time(Map<String, dynamic> prediction) {
    final bolivia = DateTime.parse(
      prediction['time'] as String,
    ).toUtc().subtract(const Duration(hours: 4));
    return '${bolivia.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} (Bolivia)';
  }

  @override
  void dispose() {
    timer?.cancel();
    address.dispose();
    accessCode.dispose();
    volume.dispose();
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = (state?['history'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final simulated = state?['latest_simulation'] as Map<String, dynamic>?;
    final generator = state?['generator'] as Map?;
    final generatorLabel = switch (generator?['state']) {
      'running' => 'Generador activo',
      'invalid' => 'Registro simulado inválido · ${generator?['error']}',
      'paused' => 'Generador en pausa',
      _ => 'Esperando al generador',
    };
    final title = Theme.of(context).textTheme.titleLarge;
    return Scaffold(
      appBar: AppBar(title: const Text('Estimar resistencia')),
      body: SafeArea(
        child: Form(
          key: form,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: address,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'URL del servicio',
                  hintText: 'http://192.168.1.20:8000',
                ),
              ),
              TextField(
                controller: accessCode,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Clave de acceso del servicio en línea',
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: sending ? null : connect,
                  child: const Text('Conectar'),
                ),
              ),
              Text(connection),
              const SizedBox(height: 16),
              Text('Demostración automática', style: title),
              if (connected) Text(generatorLabel),
              if (simulated != null)
                Card(
                  child: ListTile(
                    title: Text('Última simulación · ${mpa(simulated)}'),
                    subtitle: Text(time(simulated)),
                  ),
                ),
              const SizedBox(height: 16),
              Text('Dosificación manual', style: title),
              const Text(
                'La estimación usa la dosificación y la edad. El clima se muestra como contexto de la obra.',
              ),
              const Text(
                'Ingresa las cantidades de todo el lote. Para el agua se aproxima 1 L a 1 kg.',
              ),
              TextFormField(
                controller: volume,
                validator: (_) => batchVolume == null
                    ? 'Ingresa un volumen mayor que cero.'
                    : null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Volumen del lote',
                  suffixText: 'm³',
                ),
              ),
              for (final entry in ingredients.entries)
                TextFormField(
                  controller: fields[entry.key],
                  validator: (text) => validate(entry.key, text),
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: entry.key != 'age',
                  ),
                  decoration: InputDecoration(
                    labelText: entry.value,
                    suffixText: switch (entry.key) {
                      'age' => 'días',
                      'water' => 'L',
                      _ => 'kg',
                    },
                  ),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: allowLowAggregates,
                onChanged: sending
                    ? null
                    : (value) =>
                          setState(() => allowLowAggregates = value ?? false),
                title: const Text('Probar agregados por debajo del mínimo'),
                subtitle: const Text(
                  'El resultado fuera del rango del modelo es experimental.',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: connected && !sending ? predict : null,
                child: Text(sending ? 'Calculando…' : 'Calcular resistencia'),
              ),
              if (formMessage != null) Text(formMessage!),
              if (manual != null)
                Card(
                  child: ListTile(
                    title: Text('Estimación manual · ${mpa(manual!)}'),
                    subtitle: Text(predictionDetail(manual!)),
                  ),
                ),
              const SizedBox(height: 20),
              Text('Historial reciente', style: title),
              if (history.isEmpty) const Text('Aún no hay predicciones.'),
              for (final entry in history)
                ExpansionTile(
                  title: Text(
                    '${entry['source'] == 'manual' ? 'Manual' : 'Simulada'} · ${mpa(entry)}',
                  ),
                  subtitle: Text(predictionDetail(entry)),
                  children: [
                    for (final field in ingredients.entries)
                      ListTile(
                        dense: true,
                        title: Text(field.value),
                        trailing: Text(
                          '${entry['mix'][field.key]} ${field.key == 'age' ? 'días' : 'kg/m³'}',
                        ),
                      ),
                    ListTile(
                      dense: true,
                      title: Text('${entry['model']} · ${entry['version']}'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

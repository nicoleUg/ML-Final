import 'dart:convert';
import 'dart:io';

import 'package:concreto_obra/device.dart';
import 'package:concreto_obra/strength.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class RealHttpOverrides extends HttpOverrides {}

void main() {
  test('Prediction sends a sized JSON body and shows server errors', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = server.first.then((request) async {
      final bytes = await request.fold(
        <int>[],
        (all, part) => all..addAll(part),
      );
      request.response.statusCode = 400;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'Datos inválidos.'}));
      await request.response.close();
      return (request.contentLength, bytes);
    });
    final body = {
      'id': 'example',
      'mix': {'water': 150},
    };
    await expectLater(
      HttpOverrides.runWithHttpOverrides(
        () => requestService(
          Uri.parse('http://127.0.0.1:${server.port}'),
          '/estimate',
          body: body,
        ),
        RealHttpOverrides(),
      ),
      throwsA(
        isA<ServiceException>().having(
          (error) => error.message,
          'mensaje',
          'Datos inválidos.',
        ),
      ),
    );
    final (length, bytes) = await received;
    expect(length, bytes.length);
    expect(jsonDecode(utf8.decode(bytes)), body);
  });

  testWidgets('Fixed-volume manual estimates and local history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(540, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final paths = <String>[];
    final requests = <Map<String, Object>>[];
    String? saved;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'loadEstimates') return saved;
      expect(call.method, 'saveEstimates');
      saved = call.arguments as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));

    Future<Map<String, dynamic>> request(
      Uri url,
      String path, {
      Map<String, Object>? body,
    }) async {
      expect(url.toString(), renderServiceUrl);
      paths.add(path);
      if (path == '/demo') {
        return {
          'generator': {'state': 'running'},
          'history': [
            {'mpa': 47.1, 'time': '2026-12-04T13:00:00Z'},
          ],
        };
      }
      expect(path, '/estimate');
      requests.add(body!);
      return {
        'mpa': 51.25,
        if (body['allow_low_aggregates'] == true)
          'below_training_range': ['coarse_aggregate'],
      };
    }

    Future<void> mountPage() =>
        tester.pumpWidget(MaterialApp(home: StrengthPage(request: request)));
    Future<void> calculate() async {
      await tester.ensureVisible(find.text('Calcular resistencia'));
      await tester.tap(find.text('Calcular resistencia'));
      await tester.pumpAndSettle();
    }

    await mountPage();
    await tester.pumpAndSettle();
    expect(paths, isEmpty);
    for (final label in [
      'URL del servicio',
      'Clave de acceso del servicio en línea',
      'Conectar',
      'Volumen del lote',
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('Cantidades para 1 m³ de concreto'), findsOneWidget);
    expect(find.text('Agua (L)'), findsOneWidget);
    expect(find.text('Cemento (kg)'), findsOneWidget);
    expect(find.text('Edad de curado (días)'), findsOneWidget);
    final amounts = ['540', '0', '0', '162', '3', '1055', '676', '28'];
    for (final (index, value) in amounts.indexed) {
      await tester.enterText(find.byType(TextFormField).at(index), value);
    }
    await calculate();
    expect((requests.first['mix'] as Map)['water'], 162);
    expect(find.text('Estimación manual · 51,25 MPa'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(4), '2,5');
    await calculate();
    expect((requests.last['mix'] as Map)['superplasticizer'], 2.5);
    await tester.enterText(find.byType(TextFormField).at(5), '750');
    await tester.tap(find.byType(CheckboxListTile));
    await calculate();
    expect(requests.last['allow_low_aggregates'], isTrue);
    expect(find.textContaining('Estimación experimental'), findsWidgets);
    expect(jsonDecode(saved!) as List, hasLength(3));
    expect(paths, ['/estimate', '/estimate', '/estimate']);

    await tester.tap(find.byTooltip('Demostración automática'));
    await tester.pumpAndSettle();
    expect(paths.last, '/demo');
    expect(find.text('Última simulación · 47,10 MPa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await mountPage();
    await tester.pumpAndSettle();
    expect(find.text('51,25 MPa'), findsNWidgets(3));
  });
}

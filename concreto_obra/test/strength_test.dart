import 'dart:convert';
import 'dart:io';

import 'package:concreto_obra/device.dart';
import 'package:concreto_obra/strength.dart';
import 'package:concreto_obra/weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
      request.response.statusCode = 422;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({'error': 'water debe estar entre 121.75 y 246.9.'}),
      );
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
        isA<ServiceException>()
            .having(
              (error) => error.message,
              'mensaje',
              'Agua: ingresa entre 121,75 y 246,9 L.',
            )
            .having((error) => error.field, 'campo', 'water'),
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
    final locations = <(double, double)>[];
    String? saved;
    var allowGps = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'loadEstimates') return saved;
      if (call.method == 'location') {
        if (!allowGps) throw PlatformException(code: 'denied');
        return {'latitude': -18.1, 'longitude': -67.4};
      }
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
      if ((body['mix'] as Map)['water'] == 266.3) {
        throw ServiceException.fromResponse(
          422,
          'water debe estar entre 121.75 y 246.9.',
        );
      }
      return {
        'mpa': 51.25,
        if (body['allow_low_aggregates'] == true)
          'below_training_range': ['coarse_aggregate'],
      };
    }

    Future<void> mountPage() => tester.pumpWidget(
      MaterialApp(
        home: StrengthPage(
          request: request,
          consultarClima: (latitude, longitude) async {
            locations.add((latitude, longitude));
            return latitude == -18.1
                ? const Clima('2026-12-04 · 12:00', 17, 20, 25, 0)
                : const Clima('2026-12-04 · 12:00', 24, 70, 9, 1);
          },
        ),
      ),
    );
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
    final amounts = ['522,2', '0', '0', '162', '3', '1055', '676', '28'];
    for (final (index, value) in amounts.indexed) {
      await tester.enterText(find.byType(TextFormField).at(index), value);
    }
    await calculate();
    expect(jsonDecode(jsonEncode(requests.first))['mix']['cement'], 522.2);
    expect((requests.first['mix'] as Map)['water'], 162);
    expect(find.text('Estimación manual · 51,25 MPa'), findsOneWidget);
    expect(locations, [(-17.9715, -67.0932), (-16.5, -68.15)]);
    allowGps = false;
    await tester.ensureVisible(find.text('Usar mi ubicación en A'));
    await tester.tap(find.text('Usar mi ubicación en A'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permiso denegado'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<LugarObra>), findsNWidgets(2));
    allowGps = true;
    await tester.ensureVisible(find.text('Usar mi ubicación en A'));
    await tester.tap(find.text('Usar mi ubicación en A'));
    await tester.pumpAndSettle();
    final selectorB = find.byType(DropdownButtonFormField<LugarObra>).last;
    await tester.ensureVisible(selectorB);
    await tester.tap(selectorB);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cochabamba').last);
    await tester.pumpAndSettle();
    expect(locations.sublist(locations.length - 2), [
      (-18.1, -67.4),
      (-17.382, -66.16),
    ]);
    expect(paths, ['/estimate']);
    final differences = find.text('Diferencias para el vaciado');
    await tester.ensureVisible(differences);
    await tester.pumpAndSettle();
    expect(find.text('Aire más seco en Mi ubicación.'), findsOneWidget);
    expect(find.text('Aire más cálido en Cochabamba.'), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, 3000),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextFormField).at(4));
    await tester.enterText(find.byType(TextFormField).at(4), '2,5');
    await tester.enterText(find.byType(TextFormField).first, '522.2');
    await tester.pump();
    expect(find.text('Comparar clima'), findsNothing);
    await calculate();
    expect(jsonDecode(jsonEncode(requests.last))['mix']['cement'], 522.2);
    expect((requests.last['mix'] as Map)['superplasticizer'], 2.5);
    await tester.enterText(find.byType(TextFormField).at(5), '750');
    await tester.tap(find.byType(CheckboxListTile));
    await calculate();
    expect(requests.last['allow_low_aggregates'], isTrue);
    expect(find.textContaining('Estimación experimental'), findsWidgets);
    expect(jsonDecode(saved!) as List, hasLength(3));
    expect(paths, ['/estimate', '/estimate', '/estimate']);
    final water = find.byType(TextFormField).at(3);
    await tester.ensureVisible(water);
    await tester.enterText(water, '266,3');
    await calculate();
    expect((requests.last['mix'] as Map)['water'], 266.3);
    expect(requests.last['allow_low_aggregates'], isTrue);
    expect(
      tester
          .widget<TextField>(
            find.descendant(of: water, matching: find.byType(TextField)),
          )
          .decoration!
          .errorText,
      'Agua: ingresa entre 121,75 y 246,9 L.',
    );
    expect(find.text('Comparar clima para esta mezcla'), findsNothing);

    for (final invalid in ['', '-1', '522,,2', '522.2,3']) {
      await tester.enterText(water, invalid);
      await calculate();
      expect(find.text('Ingresa un número válido.'), findsOneWidget);
    }
    await tester.enterText(water, '162');
    await tester.enterText(find.byType(TextFormField).last, '28,5');
    await calculate();
    expect(find.textContaining('días enteros'), findsOneWidget);
    expect(paths, ['/estimate', '/estimate', '/estimate', '/estimate']);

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

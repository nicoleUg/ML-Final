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
        jsonEncode({
          'error': 'Agua: ingresa un número finito.',
          'field': 'water',
        }),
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
              'Agua: ingresa un número finito.',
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
    String? saved = jsonEncode([
      {'mpa': 20, 'time': '2026-12-04T13:00:00Z'},
    ]);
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
      return {
        'mpa': (body['mix'] as Map)['water'] == 266.3 ? 47.8 : 51.25,
        if ((body['mix'] as Map)['water'] == 266.3)
          'out_of_training_range': [
            {
              'label': 'Agua',
              'value': 266.3,
              'unit': 'L',
              'min': 121.75,
              'max': 246.9,
            },
            {
              'label': 'Grava',
              'value': 725.2,
              'unit': 'kg',
              'min': 801,
              'max': 1125,
            },
          ],
      };
    }

    Future<void> mountPage() => tester.pumpWidget(
      MaterialApp(
        home: StrengthPage(
          request: request,
          consultarClima: (latitude, longitude, [hora]) async {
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
      'Probar agregados por debajo del mínimo',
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
    await tester.ensureVisible(find.text('Planear vaciado'));
    await tester.tap(find.text('Planear vaciado'));
    await tester.pumpAndSettle();
    expect(find.text('Pronóstico horario'), findsOneWidget);
    expect(paths, ['/estimate']);
    await tester.ensureVisible(find.text('Ahora'));
    await tester.tap(find.text('Ahora'));
    await tester.pumpAndSettle();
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
    expect(find.text('Comparar clima para esta mezcla'), findsNothing);
    await calculate();
    expect(jsonDecode(jsonEncode(requests.last))['mix']['cement'], 522.2);
    expect((requests.last['mix'] as Map)['superplasticizer'], 2.5);
    await tester.enterText(find.byType(TextFormField).at(5), '725,2');
    final water = find.byType(TextFormField).at(3);
    await tester.ensureVisible(water);
    await tester.enterText(water, '266,3');
    await calculate();
    expect((requests.last['mix'] as Map)['water'], 266.3);
    expect((requests.last['mix'] as Map)['coarse_aggregate'], 725.2);
    expect(find.textContaining('Fuera del rango observado'), findsNothing);
    expect(find.textContaining('nunca vio'), findsNothing);
    expect(find.text('Estimación manual · 47,80 MPa'), findsOneWidget);
    final decimalComma = jsonEncode(requests.last);
    await tester.enterText(water, '266.3');
    await calculate();
    expect(jsonEncode(requests.last), decimalComma);
    expect(jsonDecode(saved!) as List, hasLength(5));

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
    expect(find.text('51,25 MPa'), findsNWidgets(2));
    expect(find.text('47,80 MPa'), findsNWidgets(2));
    final estimateCalls = paths.where((path) => path == '/estimate').length;
    Future<void> openRow(
      Finder row,
      String expectedWater,
      String expectedGravel,
    ) async {
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Detalle de la estimación'), findsOneWidget);
      expect(find.text('Dosificación para 1 m³'), findsOneWidget);
      expect(find.text(expectedWater), findsOneWidget);
      expect(find.text(expectedGravel), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await openRow(find.text('47,80 MPa').first, '266,3 L', '725,2 kg');
    await openRow(find.text('51,25 MPa').last, '162 L', '1055 kg');
    final old = find.text('20,00 MPa');
    await tester.ensureVisible(old);
    await tester.tap(old);
    await tester.pumpAndSettle();
    expect(
      find.text('Dosificación no guardada en este registro'),
      findsOneWidget,
    );
    expect(
      paths.where((path) => path == '/estimate'),
      hasLength(estimateCalls),
    );
  });
}

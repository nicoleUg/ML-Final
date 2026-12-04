import 'dart:convert';
import 'dart:io';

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
          '/predict',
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

  test('Plain HTTP is limited to local service addresses', () {
    expect(serviceUrl('http://192.168.1.20:8000'), isNotNull);
    expect(serviceUrl('http://obra.local:8000'), isNotNull);
    expect(serviceUrl('http://8.8.8.8:8000'), isNull);
    expect(serviceUrl('https://obra.example'), isNotNull);
  });

  testWidgets('Manual prediction sends the decimal dosage and shows MPa', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(540, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <Map<String, Object>>[];
    final stateRequests = <(String, String?)>[];
    final ranges = {
      for (final key in ingredients.keys) key: [0, 1200],
    };
    final history = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StrengthPage(
          request: (url, path, {body, token}) async {
            if (path == '/state') {
              stateRequests.add((url.toString(), token));
              return {
                'ranges': ranges,
                'history': history,
                'generator': {'state': 'waiting'},
              };
            }
            requests.add(body!);
            final record = <String, dynamic>{
              'mpa': 51.25,
              'time': '2026-12-03T14:00:00-04:00',
              'source': 'manual',
              'mix': body['mix'],
              'model': 'Gradient Boosting',
              'version': 'test',
            };
            history.add(record);
            return record;
          },
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(stateRequests.single, (renderServiceUrl, null));
    expect(find.text('Servicio conectado'), findsOneWidget);
    final dosage = ['0,5', '270', '0', '0', '81', '1,25', '527,5', '338', '28'];
    for (final (index, value) in dosage.indexed) {
      await tester.enterText(find.byType(TextFormField).at(index), value);
    }
    await tester.tap(find.text('Calcular resistencia'));
    await tester.pumpAndSettle();
    expect((requests.single['mix'] as Map)['superplasticizer'], 2.5);
    expect((requests.single['mix'] as Map)['cement'], 540);
    expect((requests.single['mix'] as Map)['water'], 162);
    expect(find.text('Estimación manual · 51,25 MPa'), findsOneWidget);
    expect(find.text('Manual · 51,25 MPa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

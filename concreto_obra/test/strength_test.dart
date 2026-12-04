import 'package:concreto_obra/strength.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
    final ranges = {
      for (final key in ingredients.keys) key: [0, 1200],
    };
    final history = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: StrengthPage(
          request: (url, path, {body}) async {
            if (path == '/state') {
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

    await tester.enterText(
      find.byType(TextField).first,
      'http://192.168.1.20:8000',
    );
    await tester.tap(find.text('Conectar'));
    await tester.pumpAndSettle();
    expect(find.text('Servicio conectado'), findsOneWidget);
    final dosage = ['540', '0', '0', '162', '2,5', '1055', '676', '28'];
    for (final (index, value) in dosage.indexed) {
      await tester.enterText(find.byType(TextFormField).at(index), value);
    }
    await tester.tap(find.text('Calcular resistencia'));
    await tester.pumpAndSettle();
    expect((requests.single['mix'] as Map)['superplasticizer'], 2.5);
    expect(find.text('Estimación manual · 51,25 MPa'), findsOneWidget);
    expect(find.text('Manual · 51,25 MPa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

import 'dart:io';

import 'package:concreto_obra/strength.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Demo retains the latest valid record during a rejection', (
    tester,
  ) async {
    final first = {
      'mpa': 42.43,
      'time': '2026-12-05T12:00:00Z',
      'mix': {
        'cement': 522.2,
        'slag': 0,
        'fly_ash': 0,
        'water': 266.3,
        'superplasticizer': 0,
        'coarse_aggregate': 725.2,
        'fine_aggregate': 886.3,
        'age': 7,
      },
    };
    final third = {...first, 'mpa': 52.18, 'time': '2026-12-05T12:00:10Z'};
    final statuses = [
      {'state': 'waiting'},
      {'state': 'running'},
      {
        'state': 'invalid',
        'error': 'Agua: ingresa un número finito y no negativo en L.',
      },
      {'state': 'running'},
      {'state': 'paused'},
    ];
    var index = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DemoPage(
          request: (url, path, {body}) async {
            expect(path, '/demo');
            if (index >= statuses.length)
              throw const SocketException('offline');
            return {
              'generator': statuses[index],
              'history': switch (index) {
                0 => [],
                1 || 2 => [first],
                _ => [third, first],
              },
            };
          },
        ),
      ),
    );
    Future<void> next() async {
      index++;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    expect(find.text('Esperando al generador'), findsOneWidget);
    expect(find.textContaining('python ml/generator.py'), findsOneWidget);
    await next();
    expect(find.text('Última simulación · 42,43 MPa'), findsOneWidget);
    await next();
    expect(find.text('Envío rechazado'), findsOneWidget);
    expect(find.textContaining('Agua: ingresa'), findsOneWidget);
    expect(find.text('Última simulación · 42,43 MPa'), findsOneWidget);
    await next();
    expect(find.text('Última simulación · 52,18 MPa'), findsOneWidget);
    expect(find.text('Simulación · 42,43 MPa'), findsOneWidget);
    await tester.tap(find.text('Simulación · 42,43 MPa'));
    await tester.pumpAndSettle();
    expect(find.text('Detalle de la estimación'), findsOneWidget);
    expect(find.text('Simulación'), findsOneWidget);
    expect(find.text('266,3 L'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await next();
    expect(find.text('Generador en pausa'), findsOneWidget);
    await next();
    expect(find.textContaining('Error de conexión'), findsOneWidget);
    expect(find.text('Última simulación · 52,18 MPa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

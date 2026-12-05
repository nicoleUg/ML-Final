import 'package:concreto_obra/city_comparison.dart';
import 'package:concreto_obra/service.dart';
import 'package:concreto_obra/weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Lower humidity and more wind concentrate drying factors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(650, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ComparacionCiudades(
              edad: 7,
              origen: const LugarObra('Cochabamba', -17.382, -66.16),
              consultar: (lat, lon, [hora]) async => lat == -17.382
                  ? const Clima('2026-12-05 · 12:00', 8, 35, 16, 0.1)
                  : const Clima('2026-12-05 · 12:00', 4, 60, 4, 0),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Cochabamba tiene 25 puntos porcentuales menos de humedad que Oruro.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Cochabamba · 12:00 · 8 °C · Aire fresco'),
      findsOneWidget,
    );
    expect(
      find.textContaining('precipitación reportada (0,1 mm/h)'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'La combinación puede favorecer un secado superficial más rápido',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'Compares midnight, keeps a valid card and retries only the missing place',
    (tester) async {
      tester.view.physicalSize = const Size(650, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final hours = <DateTime?>[];
      var failOruro = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ComparacionCiudades(
                edad: 7,
                origen: const LugarObra('Cochabamba', -17.382, -66.16),
                ahora: () => DateTime.utc(2026, 12, 5, 3, 30),
                consultar: (lat, lon, [hora]) async {
                  hours.add(hora);
                  if (hora == null) {
                    return lat == -17.382
                        ? const Clima('2026-12-04 · 23:25', 20, 61, 9, 0)
                        : const Clima('2026-12-04 · 23:23', 20, 60, 9, 0);
                  }
                  if (lat == -17.382) {
                    return const Clima('2026-12-05 · 00:00', 8, 85, 11, 0.5);
                  }
                  if (failOruro) {
                    throw const ServiceException(
                      'El dato actual de esta ubicación está vencido. Reintenta.',
                    );
                  }
                  return const Clima('2026-12-05 · 00:00', 4, 40, 9, 0);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(hours, [null, null]);
      expect(find.text('Condiciones actuales'), findsOneWidget);
      expect(find.textContaining('horas distintas'), findsOneWidget);
      expect(find.textContaining('son similares'), findsOneWidget);

      await tester.tap(find.text('Planear vaciado'));
      await tester.pumpAndSettle();
      final midnight = DateTime.utc(2026, 12, 5, 4);
      expect(hours.skip(2), [midnight, midnight]);
      expect(find.text('Pronóstico horario'), findsOneWidget);
      final cochabamba = find.text('Cochabamba · 00:00 · 8 °C · Aire fresco');
      expect(cochabamba, findsOneWidget);
      expect(find.textContaining('vencido'), findsOneWidget);
      expect(find.text('Diferencias para el vaciado'), findsNothing);

      failOruro = false;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(hours.skip(2), [midnight, midnight, midnight]);
      expect(cochabamba, findsOneWidget);
      expect(find.text('Oruro · 00:00 · 4 °C · Aire frío'), findsOneWidget);
      expect(find.text('Diferencia de temperatura: 4 °C.'), findsOneWidget);
      expect(
        find.textContaining('factores de secado se reparten'),
        findsOneWidget,
      );
      expect(
        find.textContaining('precipitación prevista (0,5 mm/h)'),
        findsOneWidget,
      );
      expect(find.text('Recomendación para el vaciado'), findsOneWidget);
      expect(
        find.text(
          'Oruro tiene 45 puntos porcentuales menos de humedad que Cochabamba.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('no se puede determinar dónde secará más rápido'),
        findsOneWidget,
      );
    },
  );
}

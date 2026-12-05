import 'dart:async';

import 'package:concreto_obra/device.dart';
import 'package:concreto_obra/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(device, null));

  Future<void> choose(WidgetTester tester, Ciudad city) async {
    await tester.tap(find.byType(DropdownButtonFormField<Ciudad>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(city.nombre).last);
    await tester.pumpAndSettle();
  }

  testWidgets('City selection stays available after denying GPS', (
    tester,
  ) async {
    final queries = <(double, double)>[];
    messenger.setMockMethodCallHandler(device, (call) async {
      expect(call.method, 'location');
      throw PlatformException(code: 'denied');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ClimaObra(
          consultar: (lat, lon, [hora]) async {
            queries.add((lat, lon));
            return const Clima('2026-12-03 · 14:30', 21, 50, 8, 0);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar mi ubicación'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permiso denegado'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<Ciudad>));
    await tester.pumpAndSettle();
    for (final city in Ciudad.values) {
      expect(find.text(city.nombre), findsWidgets);
    }
    await tester.tap(find.text(Ciudad.tarija.nombre).last);
    await tester.pumpAndSettle();
    expect(queries.last, (Ciudad.tarija.latitud, Ciudad.tarija.longitud));
    expect(find.textContaining('Hora del dato meteorológico'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('Estimar resistencia'), findsOneWidget);
    expect(find.text('Comparar escenarios de curado'), findsNothing);
  });

  testWidgets('GPS uses raw coordinates and old weather cannot override a city', (
    tester,
  ) async {
    final queries = <(double, double)>[];
    final gpsWeather = Completer<Clima>();
    const point = (-19.1207, -66.7812);
    messenger.setMockMethodCallHandler(
      device,
      (_) async => {'latitude': point.$1, 'longitude': point.$2},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ClimaObra(
          consultar: (lat, lon, [hora]) async {
            queries.add((lat, lon));
            if ((lat, lon) == point) return gpsWeather.future;
            return const Clima('2026-12-03 · 14:30', 21, 50, 8, 0);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar mi ubicación'));
    await tester.pump();
    await tester.pump();
    expect(queries.last, point);
    expect(find.text('Mi ubicación'), findsOneWidget);
    // Settle the menu transition with fixed frames while GPS weather is pending.
    await tester.tap(find.byType(DropdownButtonFormField<Ciudad>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text(Ciudad.tarija.nombre).last);
    await tester.pumpAndSettle();
    gpsWeather.complete(const Clima('2026-12-03 · 14:15', 27, 60, 8, 0));
    await tester.pumpAndSettle();
    expect(find.text('21 °C'), findsOneWidget);
    expect(find.text('27 °C'), findsNothing);
    await choose(tester, Ciudad.oruro);
    expect(queries.last, (Ciudad.oruro.latitud, Ciudad.oruro.longitud));
  });
}

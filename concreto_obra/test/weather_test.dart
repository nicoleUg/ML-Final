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

  testWidgets('The demo shows the weather notice for the selected site', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ClimaObra(
          consultar: (lat, lon) async =>
              const Clima('2026-12-03 · 14:30', 33, 32, 24, 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await choose(tester, Ciudad.tarija);
    await tester.tap(find.text('Estimar resistencia'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Demostración automática'));
    await tester.pumpAndSettle();
    expect(find.text('Tarija'), findsOneWidget);
    expect(find.textContaining('Posible secado rápido'), findsOneWidget);
    expect(find.textContaining('grietas superficiales'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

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
          consultar: (lat, lon) async {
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
          consultar: (lat, lon) async {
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

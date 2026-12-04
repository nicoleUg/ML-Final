import 'package:concreto_obra/curing.dart';
import 'package:concreto_obra/strength.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Shows measured comparisons and reports unmatched ages', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(540, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <Map<String, Object>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: CuringPage(
          request: (base, path, {body}) async {
            expect(base, renderEndpoint);
            if (path == '/curing-designs') {
              return {
                'designs': [
                  {
                    'id': 'I_II_objetivo',
                    'family': 'I_II',
                    'variant': 'objetivo',
                    'ages_days': [7, 28],
                    'mix_kg_m3': {'cemento': 307.9105},
                  },
                ],
                'regimes': {
                  '10c_50rh': '10 °C / 50 %',
                  '20c_50rh': '20 °C / 50 %',
                },
              };
            }
            expect(path, '/compare-curing');
            requests.add(body!);
            if (body['age_days'] != 28) {
              throw const ServiceException(
                'Datos insuficientes para comparar.',
              );
            }
            return {
              'kind': 'measured',
              'regimes': [
                {'label': '10 °C / 50 %', 'mpa': 29.96453, 'pairs': 1},
                {'label': '20 °C / 50 %', 'mpa': 22.930285, 'pairs': 1},
              ],
              'difference_mpa': -7.034245,
              'source': {'title': 'UC Davis / Caltrans'},
              'limitations': ['Etapa inicial en agua con cal.'],
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comparar regímenes'));
    await tester.pumpAndSettle();
    expect(requests.single, {
      'design': 'I_II_objetivo',
      'age_days': 28,
      'regime_a': '10c_50rh',
      'regime_b': '20c_50rh',
    });
    expect(find.text('MPa medidos en laboratorio'), findsOneWidget);
    expect(find.text('-7,03 MPa'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1,5');
    await tester.tap(find.text('Comparar regímenes'));
    await tester.pumpAndSettle();
    expect(requests.last['age_days'], 1.5);
    expect(find.text('Datos insuficientes para comparar.'), findsOneWidget);
    expect(find.text('MPa medidos en laboratorio'), findsNothing);
  });
}

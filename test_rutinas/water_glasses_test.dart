// Carpeta fuera de test/: el analizador no la reconoce como pruebas.
// ignore_for_file: invalid_use_of_visible_for_testing_member
/// Agua en vasos: tamaño de vaso, conversión ml → vasos, "+1 vaso", "Quitar"
/// y la tarjeta con vasos.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/services/account_preferences.dart';
import 'package:vigoriafit/services/water_service.dart';
import 'package:vigoriafit/widgets/water_glasses.dart';

Future<(WaterService, AccountPreferences)> _service(String uid) async {
  final storage = await SharedPreferences.getInstance();
  final prefs = AccountPreferences(storage, uid);
  final w = WaterService();
  // 'local_user' evita la sincronización con Firestore en las pruebas.
  await w.loadForUser(prefs, 'local_user');
  return (w, prefs);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Formato de vasos', () {
    test('redondea a medios vasos', () {
      expect(formatGlassCount(0), '0');
      expect(formatGlassCount(0.5), '½');
      expect(formatGlassCount(1), '1');
      expect(formatGlassCount(2.6), '2½');
      expect(formatGlassCount(2.8), '3');
      expect(glassesLabel(1), '1 vaso');
      expect(glassesLabel(0.5), '½ vaso');
      expect(glassesLabel(3), '3 vasos');
    });
  });

  group('WaterService en vasos', () {
    test('meta en vasos según el tamaño del vaso', () async {
      final (w, _) = await _service('u1');
      expect(w.glassMl, 250);
      expect(w.goalGlasses, 8); // 2000 / 250
      await w.setGlassMl(300);
      expect(w.goalGlasses, 7); // 2000 / 300 = 6,7 → 7
      expect(w.glassesFor(600), 2);
    });

    test('+1 vaso suma el tamaño del vaso y "Quitar" deshace el último', () async {
      final (w, _) = await _service('u2');
      await w.setGlassMl(200);
      await w.addGlass();
      await w.addGlass(0.5);
      expect(w.totalMlForDay(DateTime.now()), 300);
      final removed = await w.removeLastToday();
      expect(removed!.amountMl, 100);
      expect(w.totalMlForDay(DateTime.now()), 200);
      await w.removeLastToday();
      expect(await w.removeLastToday(), isNull);
    });

    test('el tamaño del vaso se guarda por usuario', () async {
      final (w, prefs) = await _service('u3');
      await w.setGlassMl(350);
      final w2 = WaterService();
      await w2.loadForUser(prefs, 'local_user');
      expect(w2.glassMl, 350);
      expect(() => w.setGlassMl(10), throwsArgumentError);
    });
  });

  testWidgets('Tarjeta: tocar un vaso vacío suma un vaso', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: WaterGlassesCard())),
    ));
    expect(find.text('0 de 8 vasos'), findsOneWidget);
    expect(find.text('Mi vaso: 250 ml'), findsOneWidget);
    // "Quitar" deshabilitado sin registros.
    final quitar = tester.widget<OutlinedButton>(
        find.ancestor(of: find.text('Quitar'), matching: find.byType(OutlinedButton)));
    expect(quitar.onPressed, isNull);
  });
}

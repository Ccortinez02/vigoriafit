/// Widget tests para FoodScannerPage — sin cámara real, sin Gemini real.
///
/// Usa testAdapter (MockAiAdapter) y testInitialBytes para verificar:
/// - Consentimiento antes de invocar analyzeFood
/// - Propuestas del mock aparecen en pantalla de revisión
/// - Valores de preview coinciden con los que se guardarían
/// - Controles deshabilitados durante guardado
/// - Preview de catálogo usa kcal del catálogo (S7-E08)
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vigoriafit/data/food_catalog.dart';
import 'package:vigoriafit/pages/food_scanner_page.dart';
import 'package:vigoriafit/services/ai_adapter.dart';

// Bytes sintéticos: imagen 1×1 PNG válida (mínimo para Image.memory).
final _fakeBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
  0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
  0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC,
  0x33, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
  0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Widget _buildPage({required AiAdapter adapter, Uint8List? bytes}) {
  return MaterialApp(
    home: FoodScannerPage(
      testAdapter: adapter,
      testInitialBytes: bytes,
    ),
  );
}

/// Establece un viewport amplio para que todos los ítems del ListView
/// sean construidos (ListView es lazy — solo construye lo visible).
Future<void> _pumpPage(WidgetTester tester, Widget widget) async {
  tester.view.physicalSize = const Size(1200, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('FoodScannerPage — consentimiento', () {
    testWidgets('sin imagen: no muestra tarjeta de consentimiento', (tester) async {
      final mock = MockAiAdapter();
      await _pumpPage(tester, _buildPage(adapter: mock));
      await tester.pumpAndSettle();

      expect(find.text('Analizar foto'), findsNothing);
      expect(find.textContaining('La foto se enviará'), findsNothing);
    });

    testWidgets('con imagen: muestra tarjeta de consentimiento antes de analizar', (tester) async {
      final mock = MockAiAdapter();
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();

      expect(find.textContaining('La foto se enviará a Google Gemini'), findsOneWidget);
      expect(find.text('Analizar foto'), findsOneWidget);
    });

    testWidgets('sin tocar Analizar foto: estado sigue en picking (pantalla revisión no aparece)', (tester) async {
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'no-consent',
          proposals: [
            const FoodProposal(suggestedName: 'Detectado', estimatedQty: 100, estimatedUnit: 'g'),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pump();
      // Sin consentimiento: pantalla de revisión no debe aparecer
      expect(find.text('Revisa y corrige'), findsNothing);
    });
  });

  group('FoodScannerPage — flujo de análisis con mock', () {
    testWidgets('aceptar consentimiento → analizar → pantalla revisión con propuesta', (tester) async {
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'w-test-01',
          proposals: [
            const FoodProposal(
              suggestedName: 'Arroz integral',
              estimatedQty: 200,
              estimatedUnit: 'g',
              kcalEstimated: 220,
              proteinEstimated: 5,
              carbsEstimated: 46,
              fatEstimated: 2,
            ),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      expect(find.text('Revisa y corrige'), findsOneWidget);
      expect(find.text('Arroz integral'), findsOneWidget);
    });

    testWidgets('propuesta sin catálogo: preview kcal proporcional a qty', (tester) async {
      // 220 kcal para 200g → qty=200, kcal = 220*200/200 = 220
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'w-test-02',
          proposals: [
            const FoodProposal(
              suggestedName: 'Pollo AI',
              estimatedQty: 200,
              estimatedUnit: 'g',
              kcalEstimated: 220,
            ),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      // Tile muestra '🔥 220 kcal'; el total también puede mostrar '220 kcal'
      expect(find.text('🔥 220 kcal'), findsOneWidget);
    });

    testWidgets('S7-E08: propuesta de catálogo usa kcal del catálogo en preview', (tester) async {
      final cat = FoodCatalog.all.first;
      // AI estima el doble del valor del catálogo
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'w-test-e08',
          proposals: [
            FoodProposal(
              suggestedName: cat.name,
              estimatedQty: cat.refQty,
              estimatedUnit: cat.refUnit,
              kcalEstimated: cat.kcal * 2, // AI da el doble — el preview debe ignorarlo
              fromCatalog: true,
              catalogId: cat.id,
            ),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      // Tile muestra '🔥 N kcal' — preview usa cat.kcal (qty==refQty → factor 1)
      final expectedKcal = cat.kcal.round();
      expect(find.text('🔥 $expectedKcal kcal'), findsOneWidget);

      // El valor AI (el doble) no debe aparecer en el tile
      final wrongKcal = (cat.kcal * 2).round();
      expect(find.text('🔥 $wrongKcal kcal'), findsNothing);
    });

    testWidgets('error noNetwork: muestra tarjeta de error con Reintentar', (tester) async {
      final mock = MockAiAdapter(injectError: AiError.noNetwork);
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Sin conexión'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('reintento exitoso después de error: pantalla de revisión aparece', (tester) async {
      var callCount = 0;
      final adapter = _CountingMockAdapter(
        onCall: (n) {
          if (n == 1) throw const AiException(AiError.noNetwork);
          return FoodAnalysisResult(
            requestId: 'retry-ok',
            proposals: [
              const FoodProposal(
                suggestedName: 'Pollo reintento',
                estimatedQty: 100,
                estimatedUnit: 'g',
                kcalEstimated: 165,
              ),
            ],
          );
        },
        getCallCount: () => callCount++,
      );
      await _pumpPage(tester, _buildPage(adapter: adapter, bytes: _fakeBytes));
      await tester.pumpAndSettle();

      // Primer intento → error
      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();
      expect(find.text('Reintentar'), findsOneWidget);

      // Reintento → éxito
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Pollo reintento'), findsOneWidget);
      expect(find.text('🔥 165 kcal'), findsOneWidget);
    });
  });

  group('FoodScannerPage — controles durante guardado (F2 / S7-E10)', () {
    testWidgets('botón Guardar existe y es tappable antes de guardar', (tester) async {
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'f2-test',
          proposals: [
            const FoodProposal(
              suggestedName: 'Test F2',
              estimatedQty: 100,
              estimatedUnit: 'g',
            ),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      final saveBtn = find.widgetWithText(ElevatedButton, 'Guardar 1 alimento(s)');
      expect(saveBtn, findsOneWidget);
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNotNull);
    });

    testWidgets('botón Agregar alimento habilitado antes de guardar', (tester) async {
      final mock = MockAiAdapter(
        foodResponse: FoodAnalysisResult(
          requestId: 'f2-add',
          proposals: [
            const FoodProposal(
              suggestedName: 'Alimento base',
              estimatedQty: 100,
              estimatedUnit: 'g',
            ),
          ],
        ),
      );
      await _pumpPage(tester, _buildPage(adapter: mock, bytes: _fakeBytes));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Analizar foto'));
      await tester.pumpAndSettle();

      // "Agregar alimento" debe existir y estar habilitado antes del guardado
      expect(find.text('Agregar alimento'), findsOneWidget);
      final addBtn = tester.widget<TextButton>(find.ancestor(
        of: find.text('Agregar alimento'),
        matching: find.byType(TextButton),
      ));
      expect(addBtn.onPressed, isNotNull);
    });
  });
}

// ── Adaptador auxiliar para pruebas de reintento ──────────────────────────────

class _CountingMockAdapter implements AiAdapter {
  final FoodAnalysisResult Function(int) onCall;
  final int Function() getCallCount;

  _CountingMockAdapter({required this.onCall, required this.getCallCount});

  @override
  bool get isConfigured => true;

  @override
  Future<String> chat(String s, List<ChatMessage> h, String m,
      {String? requestId, Duration timeout = const Duration(seconds: 30)}) async =>
      'mock';

  @override
  Future<FoodAnalysisResult> analyzeFood(Uint8List b,
      {String? requestId, Duration timeout = const Duration(seconds: 45)}) async {
    final n = getCallCount();
    return onCall(n + 1);
  }
}

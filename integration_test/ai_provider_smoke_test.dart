/// Ejecutar explícitamente con --dart-define=QA_REAL_AI=true.
/// No crea cuentas ni modifica Firebase: solo envía un prompt sintético.
library;

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vigoriafit/firebase_options.dart';
import 'package:vigoriafit/services/ai_adapter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  bool providerReady = false;
  test(
    'Firebase AI Logic real: respuesta a consulta sintética',
    () async {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      await FirebaseAppCheck.instance.activate(
        appleProvider: AppleProvider.debug,
        androidProvider: AndroidProvider.debug,
      );
      final response = await GeminiAdapter().chat(
        'Responde en español brevemente. No uses datos personales.',
        [],
        'Caso sintético de QA: sugiere una actividad física recreativa.',
        requestId: 'qa-synthetic-coach',
        timeout: const Duration(seconds: 30),
      );
      expect(response.trim(), isNotEmpty);
      providerReady = true;
    },
    skip: !const bool.fromEnvironment('QA_REAL_AI'),
  );
  test(
    'Firebase AI Logic real: imagen de alimento del catálogo de la app',
    () async {
      if (!providerReady) {
        markTestSkipped(
          'No se acreditó conexión/App Check en la consulta de texto.',
        );
        return;
      }
      // Asset de prueba incorporado al proyecto; no se envían fotos personales.
      final image = await rootBundle.load('assets/food/chicken_rice_salad.jpg');
      final result = await GeminiAdapter().analyzeFood(
        image.buffer.asUint8List(),
        requestId: 'qa-catalog-food',
        timeout: const Duration(seconds: 45),
      );
      expect(result.proposals, isNotEmpty);
      expect(
        result.proposals.every(
          (p) => p.estimatedQty.isFinite && p.estimatedQty > 0,
        ),
        isTrue,
      );
    },
    skip: !const bool.fromEnvironment('QA_REAL_AI'),
  );
}

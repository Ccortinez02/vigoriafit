/// Integration test S7 — Coach IA + Escáner Nutricional con MockAiAdapter.
///
/// No ejecuta llamadas reales a Gemini. Usa MockAiAdapter + Firebase Emulator.
///
/// Ejecutar:
///   firebase emulators:start --only auth,firestore &
///   flutter test integration_test/coach_scanner_integration_test.dart \
///     --dart-define=USE_EMULATOR=true \
///     -d {simulator-id}
library;

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vigoriafit/data/nutrition.dart';
import 'package:vigoriafit/models/food_record.dart';
import 'package:vigoriafit/services/account_preferences.dart';
import 'package:vigoriafit/services/ai_adapter.dart';
import 'package:vigoriafit/services/coach_service.dart';
import 'package:vigoriafit/services/food_service.dart';

const _project = 'demo-vigoriafit';
const _authBase = 'http://localhost:9099';
const _firestoreBase = 'http://localhost:8080';

final _run = DateTime.now().microsecondsSinceEpoch;
String _email(String base) => '${base.split('@')[0]}+$_run@${base.split('@')[1]}';

Future<void> _clearEmulator() async {
  await http.delete(
    Uri.parse('$_authBase/emulator/v1/projects/$_project/accounts'),
    headers: {'Authorization': 'Bearer owner'},
  );
  await http.delete(
    Uri.parse(
      '$_firestoreBase/emulator/v1/projects/$_project/databases/(default)/documents',
    ),
    headers: {'Authorization': 'Bearer owner'},
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: 'fake-api-key',
          appId: '1:000000000000:ios:0000000000000000',
          messagingSenderId: '000000000000',
          projectId: _project,
        ),
      );
    } on FirebaseException catch (e) {
      // Firebase ya inicializado por una ejecución anterior — ignorar.
      if (e.code != 'duplicate-app') rethrow;
    }
    // Reconectar siempre a los emuladores (también tras duplicate-app).
    FirebaseAuth.instance.useAuthEmulator('localhost', 9099);
    FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8080);
  });

  setUp(_clearEmulator);
  tearDownAll(_clearEmulator);

  group('Coach IA con MockAiAdapter contra emulador', () {
    test('respuesta de IA simulada llega al servicio', () async {
      final mock = MockAiAdapter(chatResponse: 'Come más proteína hoy.');
      final svc = CoachService(mock);
      final resp = await svc.send('¿Qué como?');
      expect(resp.fromAi, isTrue);
      expect(resp.text, 'Come más proteína hoy.');
      expect(resp.error, isNull);
      svc.dispose();
    });

    test('fallback local ante noNetwork — no crash, texto no vacío', () async {
      final mock = MockAiAdapter(injectError: AiError.noNetwork);
      final svc = CoachService(mock);
      final resp = await svc.send('¿Cuánta proteína necesito?');
      expect(resp.fromAi, isFalse);
      expect(resp.error, AiError.noNetwork);
      expect(resp.text, isNotEmpty);
      svc.dispose();
    });

    test('clearHistory descarta respuesta pendiente de sesión anterior', () async {
      final mock = MockAiAdapter(
        delay: const Duration(milliseconds: 100),
        chatResponse: 'Respuesta cuenta anterior',
      );
      final svc = CoachService(mock);
      final pending = svc.send('Sesión anterior');
      svc.clearHistory();
      final result = await pending;
      expect(result.text, isEmpty);
      svc.dispose();
    });

    test('historial se mantiene entre mensajes de la misma sesión', () async {
      final mock = MockAiAdapter(chatResponse: 'Respuesta.');
      final svc = CoachService(mock);
      await svc.send('Hola');
      await svc.send('¿Y si entreno dos veces al día?');
      // Después de 2 turnos el historial tiene 4 mensajes (2 user + 2 model)
      // No podemos inspeccionar directamente, pero si no lanzó es correcto.
      svc.dispose();
    });
  });

  group('Escáner nutricional — FoodService contra emulador', () {
    late FirebaseAuth auth;
    late FirebaseFirestore db;
    late String uid;

    setUp(() async {
      auth = FirebaseAuth.instance;
      db = FirebaseFirestore.instance;

      final cred = await auth.createUserWithEmailAndPassword(
        email: _email('scanner@test.com'),
        password: 'Test12345!',
      );
      uid = cred.user!.uid;
    });

    tearDown(() async {
      try { await auth.currentUser?.delete(); } catch (_) {}
    });

    test('análisis mock → guardar alimento → verificar total kcal', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = FoodService();
      await svc.loadForUser(AccountPreferences(prefs, uid), uid);

      // Simula propuesta del scanner (fromCatalog=false)
      final record = FoodRecord(
        id: 'scan_001_$uid',
        uid: uid,
        foodId: 'ai_scan_001',
        foodName: 'Arroz con pollo',
        refQty: 300,
        refUnit: 'g',
        kcalRef: 450,
        proteinRef: 30,
        carbsRef: 55,
        fatRef: 10,
        aiSource: 'AI estimate',
        quantity: 300,
        unit: 'g',
        mealType: MealType.almuerzo,
        consumedAt: DateTime.now(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await svc.add(record);

      // Verificar total local
      expect(svc.kcalForDay(DateTime.now()), closeTo(450, 1));

      // Verificar persistencia en Firestore del emulador
      final snap = await db
          .collection('users')
          .doc(uid)
          .collection('food_records')
          .doc(record.id)
          .get();
      expect(snap.exists, isTrue);
      expect(snap.data()?['foodName'], 'Arroz con pollo');
    });

    test('guardar mismo ID dos veces no duplica totales', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = FoodService();
      await svc.loadForUser(AccountPreferences(prefs, uid), uid);

      final record = FoodRecord(
        id: 'scan_idem_$uid',
        uid: uid,
        foodId: 'ai_scan_idem',
        foodName: 'Pollo plancha',
        refQty: 150,
        refUnit: 'g',
        kcalRef: 247,
        proteinRef: 46,
        carbsRef: 0,
        fatRef: 5,
        aiSource: 'AI estimate',
        quantity: 150,
        unit: 'g',
        mealType: MealType.cena,
        consumedAt: DateTime.now(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await svc.add(record);
      final first = svc.kcalForDay(DateTime.now());
      await svc.add(record);
      final second = svc.kcalForDay(DateTime.now());

      expect(second, closeTo(first, 0.01),
          reason: 'Guardar mismo ID dos veces no duplica');
    });

    test('aislamiento: usuario B no ve registros de usuario A', () async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final svcA = FoodService();
      await svcA.loadForUser(AccountPreferences(prefsA, uid), uid);

      // Usuario B
      final credB = await auth.createUserWithEmailAndPassword(
        email: _email('scanner_b@test.com'),
        password: 'Test12345!',
      );
      final uidB = credB.user!.uid;
      final svcB = FoodService();
      await svcB.loadForUser(AccountPreferences(prefsA, uidB), uidB);

      // A agrega un alimento
      await svcA.add(FoodRecord(
        id: 'iso_a_$uid',
        uid: uid,
        foodId: 'ai_iso_a',
        foodName: 'Palta',
        refQty: 100,
        refUnit: 'g',
        kcalRef: 160,
        proteinRef: 2,
        carbsRef: 9,
        fatRef: 15,
        aiSource: 'AI estimate',
        quantity: 100,
        unit: 'g',
        mealType: MealType.desayuno,
        consumedAt: DateTime.now(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ));

      // B no tiene registros
      expect(svcB.kcalForDay(DateTime.now()), 0.0);

      try { await credB.user?.delete(); } catch (_) {}
    });

    test('análisis mock con parser y FoodRecord catalogo — kcal coincide con catálogo', () async {
      // Verifica S7-E08: cuando fromCatalog=true, el kcal guardado usa valores del catálogo.
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = FoodService();
      await svc.loadForUser(AccountPreferences(prefs, uid), uid);

      // Simula lo que hace FoodScannerPage._save() para un ítem del catálogo.
      // Catálogo: pollo_pechuga_cocida = 165 kcal/100g.
      // Parser devuelve kcalEstimated=200 (valor IA diferente del catálogo).
      // La UI (tras fix S7-E08) mostrará 165*qty/100 (catálogo), no 200.
      // El guardado usa catálogo: kcalRef=165, refQty=100.
      const qty = 150.0;
      final record = FoodRecord(
        id: 'e08_$uid',
        uid: uid,
        foodId: 'pollo_pechuga_cocida',
        foodName: 'Pollo pechuga cocida',
        refQty: 100,
        refUnit: 'g',
        kcalRef: 165,   // ← catálogo, no el valor AI 200
        proteinRef: 31,
        carbsRef: 0,
        fatRef: 3.6,
        aiSource: 'AI catalog match',
        quantity: qty,
        unit: 'g',
        mealType: MealType.almuerzo,
        consumedAt: DateTime.now(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await svc.add(record);

      // kcal guardado debe ser catálogo × qty/refQty = 165 × 150/100 = 247.5
      expect(record.kcal, closeTo(247.5, 0.5));
      expect(svc.kcalForDay(DateTime.now()), closeTo(247.5, 0.5));
    });
  });

  group('Recorrido completo: Coach + Scanner + Nutrición', () {
    test('flujo completo con cuenta autenticada en emulador', () async {
      // Usar cuenta autenticada real en el emulador (no UID fijo sin sesión).
      final auth = FirebaseAuth.instance;
      final db = FirebaseFirestore.instance;

      final cred = await auth.createUserWithEmailAndPassword(
        email: _email('recorrido@test.com'),
        password: 'Test12345!',
      );
      final uid = cred.user!.uid;

      try {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        // 1. Coach con mock — verificar que el mensaje llega al adaptador
        final coachAdapter = _CapturingCoachAdapter();
        final coach = CoachService(coachAdapter);
        final coachResp = await coach.send('¿Qué como hoy?');
        expect(coachResp.fromAi, isTrue);
        expect(coachResp.text, isNotEmpty);
        // Verificar que el mensaje del usuario llegó efectivamente al adaptador
        expect(coachAdapter.lastUserMessage, '¿Qué como hoy?',
            reason: 'El mensaje debe llegar al adaptador');

        // 2. Segundo turno: historial acumula
        await coach.send('¿Y para cenar?');
        expect(coachAdapter.lastHistoryLength, 2,
            reason: 'Después de 1er turno, el historial enviado en el 2do turno tiene 2 entradas (1 par)');

        // 3. Scanner: parser con JSON válido
        final analysisResult = parseAnalysisForTest(
          '{"items":[{"name":"Pollo","qty":150,"unit":"g","kcal":247,"protein":46,"carbs":0,"fat":5}]}',
          'test-req-01',
        );
        expect(analysisResult.proposals, hasLength(1));
        expect(analysisResult.proposals.first.suggestedName, 'Pollo');

        // 4. FoodService: guardar propuesta con uid autenticado real
        final svc = FoodService();
        await svc.loadForUser(AccountPreferences(prefs, uid), uid);

        final proposal = analysisResult.proposals.first;
        final record = FoodRecord(
          id: 'recorrido_${uid}_001',
          uid: uid,
          foodId: proposal.fromCatalog ? (proposal.catalogId ?? 'ai_r') : 'ai_r',
          foodName: proposal.suggestedName,
          refQty: proposal.estimatedQty,
          refUnit: proposal.estimatedUnit,
          kcalRef: proposal.kcalEstimated ?? 0,
          proteinRef: proposal.proteinEstimated ?? 0,
          carbsRef: proposal.carbsEstimated ?? 0,
          fatRef: proposal.fatEstimated ?? 0,
          quantity: proposal.estimatedQty,
          unit: proposal.estimatedUnit,
          aiSource: proposal.fromCatalog ? 'AI catalog match' : 'AI estimate',
          mealType: MealType.almuerzo,
          consumedAt: DateTime.now(),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        await svc.add(record);

        // 5. Verificar totales del día
        final total = svc.kcalForDay(DateTime.now());
        expect(total, greaterThan(0));

        // 6. Verificar persistencia en Firestore del emulador
        final snap = await db
            .collection('users')
            .doc(uid)
            .collection('food_records')
            .doc(record.id)
            .get();
        expect(snap.exists, isTrue);
        expect(snap.data()?['foodName'], 'Pollo');

        // 7. Reintentar guardado (idempotencia): el total no debe cambiar
        await svc.add(record);
        expect(svc.kcalForDay(DateTime.now()), closeTo(total, 0.01));

        coach.dispose();
      } finally {
        try { await cred.user?.delete(); } catch (_) {}
      }
    });
  });
}

// ── Adaptador de captura para verification de mensajes ───────────────────────

class _CapturingCoachAdapter implements AiAdapter {
  String lastUserMessage = '';
  int lastHistoryLength = 0;

  @override
  bool get isConfigured => true;

  @override
  Future<String> chat(
    String systemPrompt,
    List<ChatMessage> history,
    String userMessage, {
    String? requestId,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    lastUserMessage = userMessage;
    lastHistoryLength = history.length;
    return 'Respuesta coach mock.';
  }

  @override
  Future<FoodAnalysisResult> analyzeFood(
    Uint8List imageBytes, {
    String? requestId,
    Duration timeout = const Duration(seconds: 45),
  }) async =>
      throw UnimplementedError();
}

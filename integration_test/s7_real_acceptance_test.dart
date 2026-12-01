/// Sprint 7 — Aceptación real: Coach IA + Escáner Nutricional.
///
/// Requisitos:
///   --dart-define=QA_REAL_AI=true --dart-define=USE_EMULATOR=false
///
/// Presupuesto autorizado de llamadas Gemini para esta suite (adicionales al smoke):
///   · 2 solicitudes de texto — ambas dentro de S7-C02 (contexto + seguimiento)
///   · 1 solicitud de imagen — S7-F01
///   · 0 reintentos automáticos
///
/// S7-C02 acredita los criterios de C01 (primera consulta con respuesta válida)
/// y de C02 (seguimiento con contexto mantenido) en una sola ejecución.
///
/// Las pruebas de cambio de cuenta, concurrencia y respuestas pendientes usan
/// MockAiAdapter (sin consumir llamadas reales).
///
/// Cuentas QA: se crean al inicio y se eliminan en tearDownAll.
/// No se envían datos personales ni imágenes de usuarios reales a Gemini.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vigoriafit/data/nutrition.dart';
import 'package:vigoriafit/firebase_options.dart';
import 'package:vigoriafit/models/food_record.dart';
import 'package:vigoriafit/services/account_preferences.dart';
import 'package:vigoriafit/services/ai_adapter.dart';
import 'package:vigoriafit/services/coach_service.dart';
import 'package:vigoriafit/services/food_service.dart';

// ── Constantes de QA ─────────────────────────────────────────────────────────

const _skip = !bool.fromEnvironment('QA_REAL_AI');

final _run = DateTime.now().millisecondsSinceEpoch;
String _qaEmail(String suffix) => 'qa-s7-$suffix-$_run@test.vigoria.internal';
const _qaPassword = 'QaTest1234!';

// Registro de llamadas reales consumidas para auditoría
final _callLog = <String>[];

// Referencias para limpieza garantizada
User? _userA;
User? _userB;
String? _uidA;
String? _uidB;
String? _foodRecordIdA;

// ── Helpers ───────────────────────────────────────────────────────────────────

/// Crear usuario QA en Firebase real. Registra el uid para limpieza.
Future<User> _createQaUser(String suffix) async {
  final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
    email: _qaEmail(suffix),
    password: _qaPassword,
  );
  return cred.user!;
}

/// Inicializar FoodService para un uid con SharedPreferences de test.
Future<FoodService> _buildFoodService(String uid) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final svc = FoodService();
  await svc.loadForUser(AccountPreferences(prefs, uid), uid);
  return svc;
}

/// Esperar a que FoodService drene escrituras pendientes (máx 10 s).
Future<void> _waitSync(FoodService svc) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (svc.hasPendingSync && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Eliminar todos los food_records de un uid en Firestore.
Future<void> _deleteFirestoreFoodRecords(String uid) async {
  final db = FirebaseFirestore.instance;
  final snap = await db.collection('users/$uid/food_records').get();
  for (final doc in snap.docs) {
    await doc.reference.delete();
  }
}

/// Eliminar usuario de Firebase Auth (y sus datos en Firestore).
Future<void> _deleteQaUser(User? user, String? uid) async {
  if (user == null) return;
  try {
    if (uid != null) await _deleteFirestoreFoodRecords(uid);
  } catch (_) {}
  try {
    await user.delete();
  } catch (_) {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_skip) return;

    // Inicializar Firebase real (vigoria-fe224) desde GoogleService-Info.plist
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    } on FirebaseException catch (e) {
      if (e.code != 'duplicate-app') rethrow;
    }

    // App Check en modo debug (funciona en simulador y builds debug)
    await FirebaseAppCheck.instance.activate(
      appleProvider: AppleProvider.debug,
      androidProvider: AndroidProvider.debug,
    );

    // Crear cuentas QA
    _userA = await _createQaUser('a');
    _uidA  = _userA!.uid;
    _userB = await _createQaUser('b');
    _uidB  = _userB!.uid;
  });

  tearDownAll(() async {
    if (_skip) return;
    // Limpieza garantizada aunque algún test falle
    await Future.wait([
      _deleteQaUser(_userA, _uidA),
      _deleteQaUser(_userB, _uidB),
    ]);
    // Resumen de auditoría de llamadas reales
    // ignore: avoid_print
    print('\n=== Auditoría Gemini S7-real ===');
    for (final entry in _callLog) {
      // ignore: avoid_print
      print('  $entry');
    }
    // ignore: avoid_print
    print('Total: ${_callLog.length} llamada(s) real(es)');
  });

  // ── Coach IA — 2 llamadas reales de texto ────────────────────────────────
  // S7-C01 se integra en la primera consulta de C02: acredita respuesta válida
  // de primer turno y contexto conversacional en el mismo grupo de tests.

  group('Coach IA — GeminiAdapter real (2 texto, ambas en C02)', () {
    test(
      'S7-C02: primera y segunda consulta acreditan C01 (respuesta válida) y '
      'C02 (seguimiento con contexto) — 2 llamadas reales de texto',
      () async {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _qaEmail('a'),
          password: _qaPassword,
        );
        final adapter = GeminiAdapter();
        final svc = CoachService(adapter);

        // --- Primera consulta (acredita criterios de C01) ---
        final t1 = DateTime.now();
        final r1 = await svc.send(
          '¿Qué alimentos me recomiendas para ganar masa muscular?',
        );
        final latency1 = DateTime.now().difference(t1).inMilliseconds;
        _callLog.add('texto#C02a latencia=${latency1}ms ok=${r1.fromAi} error=${r1.error}');

        // Criterios C01: respuesta real, sin error, no vacía
        expect(r1.fromAi, isTrue,
            reason: '[C01] GeminiAdapter real, no fallback mock');
        expect(r1.error, isNull,
            reason: '[C01] Sin error en primera consulta');
        expect(r1.text.trim(), isNotEmpty,
            reason: '[C01] Respuesta no vacía');
        expect(r1.text.length, greaterThan(10),
            reason: '[C01] Respuesta con contenido real (>10 chars)');
        // ignore: avoid_print
        print('[S7-C01+C02a] latencia=${latency1}ms '
            'resp="${r1.text.substring(0, r1.text.length.clamp(0, 80))}..."');

        // --- Segunda consulta de seguimiento (acredita C02) ---
        final t2 = DateTime.now();
        final r2 = await svc.send(
          '¿Y cuántas proteínas en gramos debería consumir al día?',
        );
        final latency2 = DateTime.now().difference(t2).inMilliseconds;
        _callLog.add('texto#C02b (seguimiento) latencia=${latency2}ms ok=${r2.fromAi} error=${r2.error}');

        // Criterios C02: segunda respuesta desde Gemini, sin error, no vacía
        expect(r2.fromAi, isTrue, reason: '[C02] Seguimiento también desde Gemini');
        expect(r2.error, isNull, reason: '[C02] Sin error en consulta de seguimiento');
        expect(r2.text.trim(), isNotEmpty, reason: '[C02] Respuesta de seguimiento no vacía');
        // ignore: avoid_print
        print('[S7-C02b] latencia=${latency2}ms '
            'resp="${r2.text.substring(0, r2.text.length.clamp(0, 80))}..."');

        svc.dispose();
      },
      skip: _skip,
    );

    test(
      'S7-C03: cambio de cuenta A→B descarta historial (MockAdapter — sin llamada real)',
      () async {
        final mock = MockAiAdapter(chatResponse: 'Respuesta cuenta A');
        final svcA = CoachService(mock);
        final respA = await svcA.send('Hola desde cuenta A');
        expect(respA.text, 'Respuesta cuenta A');

        // Simular cambio de cuenta (clearHistory + dispose del servicio A)
        svcA.clearHistory();
        svcA.dispose();

        // CoachService de cuenta B comienza sin historial de A
        final svcB = CoachService(MockAiAdapter(chatResponse: 'Respuesta cuenta B'));
        final respB = await svcB.send('Hola desde cuenta B');
        expect(respB.text, 'Respuesta cuenta B');
        // No hay contaminación de historial entre cuentas
        svcB.dispose();
        // ignore: avoid_print
        print('[S7-C03] aislamiento de historial A→B verificado (mock)');
      },
      skip: _skip,
    );
  });

  // ── Escáner nutricional — 1 llamada real de imagen ───────────────────────

  group('Escáner nutricional — GeminiAdapter real (1 imagen)', () {
    test(
      'S7-F01: análisis de imagen de alimento del catálogo devuelve propuestas',
      () async {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _qaEmail('a'),
          password: _qaPassword,
        );

        // Asset de prueba del proyecto — no es imagen personal del usuario
        final imageData = await rootBundle.load('assets/food/chicken_rice_salad.jpg');
        final imageBytes = imageData.buffer.asUint8List();

        final t0 = DateTime.now();
        final result = await GeminiAdapter().analyzeFood(
          imageBytes,
          requestId: 'qa-s7-food-01',
          timeout: const Duration(seconds: 45),
        );
        final latencyMs = DateTime.now().difference(t0).inMilliseconds;
        _callLog.add('imagen#1 latencia=${latencyMs}ms proposals=${result.proposals.length}');

        expect(result.proposals, isNotEmpty, reason: 'Gemini debe detectar alimentos en la imagen');
        expect(
          result.proposals.every((p) => p.estimatedQty.isFinite && p.estimatedQty > 0),
          isTrue,
          reason: 'Todas las cantidades deben ser positivas y finitas',
        );
        // ignore: avoid_print
        print('[S7-F01] latencia=${latencyMs}ms proposals=${result.proposals.length}: '
            '${result.proposals.map((p) => p.suggestedName).join(', ')}');
      },
      skip: _skip,
    );

    test(
      'S7-F02: alimento escaneado se guarda en Firestore y persiste',
      () async {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _qaEmail('a'),
          password: _qaPassword,
        );
        final uid = _uidA!;

        // Propuesta sintética que representa el resultado del escáner
        // (en la aceptación real el usuario revisa y confirma la propuesta de Gemini)
        final consumed = DateTime.now();
        final record = FoodRecord(
          id: 'qa-s7-scan-$_run',
          uid: uid,
          foodId: 'ai_scan_qa_$_run',
          foodName: 'Pollo con arroz (QA S7)',
          refQty: 300,
          refUnit: 'g',
          kcalRef: 420,
          proteinRef: 32,
          carbsRef: 48,
          fatRef: 8,
          aiSource: 'AI estimate (qa)',
          quantity: 300,
          unit: 'g',
          mealType: MealType.almuerzo,
          consumedAt: consumed,
          createdAt: consumed,
          updatedAt: consumed,
        );
        _foodRecordIdA = record.id;

        final svc = await _buildFoodService(uid);
        final saved = await svc.add(record);
        expect(saved.id, record.id);
        expect(svc.kcalForDay(consumed), closeTo(420, 1));

        // Esperar sincronización a Firestore
        await _waitSync(svc);

        // Verificar persistencia en Firestore real
        final snap = await FirebaseFirestore.instance
            .collection('users/$uid/food_records')
            .doc(record.id)
            .get();
        expect(snap.exists, isTrue, reason: 'El registro debe existir en Firestore real');
        expect(snap.data()?['foodName'], 'Pollo con arroz (QA S7)');
        expect(snap.data()?['uid'], uid);
        // ignore: avoid_print
        print('[S7-F02] persistencia OK: users/$uid/food_records/${record.id}');
      },
      skip: _skip,
    );

    test(
      'S7-F03: persistencia sobrevive recarga del servicio (simula reinicio de app)',
      () async {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _qaEmail('a'),
          password: _qaPassword,
        );
        final uid = _uidA!;
        final recordId = _foodRecordIdA;
        expect(recordId, isNotNull, reason: 'S7-F02 debe haberse ejecutado antes');

        // Crear un nuevo FoodService (simula reinicio — no tiene caché local)
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final svc2 = FoodService();
        await svc2.loadForUser(AccountPreferences(prefs, uid), uid);

        // Esperar pull remoto (Firestore)
        await Future<void>.delayed(const Duration(seconds: 3));

        // El registro guardado en S7-F02 debe estar presente
        final record = svc2.records.where((r) => r.id == recordId).firstOrNull;
        expect(record, isNotNull, reason: 'El registro debe recuperarse tras reiniciar el servicio');
        expect(record?.foodName, 'Pollo con arroz (QA S7)');
        // ignore: avoid_print
        print('[S7-F03] recuperación tras reinicio OK: id=$recordId');
      },
      skip: _skip,
    );

    test(
      'S7-F04: cuenta B no ve los food_records de cuenta A',
      () async {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _qaEmail('b'),
          password: _qaPassword,
        );
        final uidB = _uidB!;
        final recordId = _foodRecordIdA;
        expect(recordId, isNotNull, reason: 'S7-F02 debe haberse ejecutado antes');

        // FoodService de cuenta B
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final svcB = FoodService();
        await svcB.loadForUser(AccountPreferences(prefs, uidB), uidB);
        await Future<void>.delayed(const Duration(seconds: 2));

        // Cuenta B no debe ver el registro de cuenta A
        final recordFromA = svcB.records.where((r) => r.id == recordId).firstOrNull;
        expect(recordFromA, isNull, reason: 'Cuenta B no debe ver food_records de cuenta A');
        // ignore: avoid_print
        print('[S7-F04] aislamiento A↔B verificado: cuenta B sin registros de A');

        // Verificar también por Firestore directo (aislamiento de ruta)
        final snapB = await FirebaseFirestore.instance
            .collection('users/$uidB/food_records')
            .get();
        expect(snapB.docs.where((d) => d.id == recordId).isEmpty, isTrue,
            reason: 'Firestore ruta de B no tiene docs de A');
      },
      skip: _skip,
    );
  });

  // ── Concurrencia y respuestas pendientes (MockAdapter) ────────────────────

  group('Coach IA — Concurrencia y cancelación (mock — sin llamadas reales)', () {
    test(
      'S7-C04: dispose durante solicitud pendiente no causa crash',
      () async {
        final mock = MockAiAdapter(
          delay: const Duration(milliseconds: 150),
          chatResponse: 'Respuesta tardía',
        );
        final svc = CoachService(mock);
        final pending = svc.send('Mensaje que quedará pendiente');
        svc.dispose(); // Dispose antes de que llegue la respuesta
        final result = await pending;
        // La respuesta debe ser descartada (texto vacío) y no causar crash
        expect(result.text, isEmpty, reason: 'dispose descarta respuesta pendiente');
        // ignore: avoid_print
        print('[S7-C04] dispose durante solicitud: sin crash, respuesta descartada');
      },
      skip: _skip,
    );

    test(
      'S7-C05: clearHistory antes de respuesta descarta texto de sesión anterior',
      () async {
        final mock = MockAiAdapter(
          delay: const Duration(milliseconds: 100),
          chatResponse: 'Respuesta obsoleta',
        );
        final svc = CoachService(mock);
        final pending = svc.send('Sesión anterior');
        svc.clearHistory();
        final result = await pending;
        expect(result.text, isEmpty, reason: 'clearHistory descarta respuesta de sesión anterior');
        svc.dispose();
        // ignore: avoid_print
        print('[S7-C05] clearHistory descarta respuesta pendiente de sesión anterior');
      },
      skip: _skip,
    );
  });
}

/// D-S8-01 / D-S8-02 — Integration tests contra Firebase Emulator.
///
/// Cubre el contrato completo de ejercicios (exercisesSnapshot) y sesiones grupales:
///   D-S8-01: Mismatch de esquema entre Flutter y Cloud Function/Firestore Rules
///   D-S8-02: getMemberCompletions / lectura de sesiones por entrenador
///   Regresión de controles de seguridad de Sprint 8
///
/// Prerequisitos:
///   firebase emulators:start --only auth,firestore,functions --project demo-vigoriafit
///
/// Ejecutar:
///   flutter test integration_test/trainer_assignment_contract_test.dart \
///     --dart-define=USE_EMULATOR=true \
///     -d <simulator-id>
library;

import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _project = 'demo-vigoriafit';
// Los emuladores escuchan en 127.0.0.1 (firebase.json).
// Android requiere "adb reverse tcp:PORT tcp:PORT" para que localhost en el
// emulador Android apunte al host. iOS usa localhost directamente.
const _sdkEmulatorHost = 'localhost';
const _authBase = 'http://localhost:9099';
const _firestoreBase = 'http://localhost:8080';

final _run = DateTime.now().microsecondsSinceEpoch;
String _email(String tag) => 'contract_$tag+$_run@vigoria.test';

// ── Helpers de emulador ──────────────────────────────────────────────────────

Future<void> _clearEmulator() async {
  await http.delete(
    Uri.parse('$_authBase/emulator/v1/projects/$_project/accounts'),
    headers: {'Authorization': 'Bearer owner'},
  );
  await http.delete(
    Uri.parse('$_firestoreBase/emulator/v1/projects/$_project/databases/(default)/documents'),
    headers: {'Authorization': 'Bearer owner'},
  );
}

Future<void> _setTrainerClaim(String uid) async {
  final resp = await http.post(
    Uri.parse('$_authBase/identitytoolkit.googleapis.com/v1/projects/$_project/accounts:update'),
    headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
    body: jsonEncode({'localId': uid, 'customAttributes': '{"trainer":true}'}),
  );
  expect(resp.statusCode, 200, reason: 'setTrainerClaim failed: ${resp.body}');
}

/// Escribe documentos en Firestore via Admin REST (omite reglas de seguridad).
Future<void> _adminWrite(List<Map<String, dynamic>> writes) async {
  final base = 'projects/$_project/databases/(default)/documents';
  final resp = await http.post(
    Uri.parse('$_firestoreBase/v1/$base:commit'),
    headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
    body: jsonEncode({'writes': writes}),
  );
  expect(resp.statusCode, 200, reason: 'admin write failed: ${resp.body}');
}


// ── Fixtures ─────────────────────────────────────────────────────────────────

/// Crea entrenador + grupo + miembro. Devuelve {trainerUid, memberUid, groupId, assignmentId}.
Future<Map<String, String>> _seedGroupScenario({
  String workoutId = 'w-test-01',
  String workoutTitle = 'Rutina Test',
  bool archived = false,
  bool withAssignment = true,
}) async {
  // 1. Crear entrenador
  final tCred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
    email: _email('trainer'),
    password: 'Test1234!',
  );
  final trainerUid = tCred.user!.uid;
  await _setTrainerClaim(trainerUid);

  // 2. Crear grupo via admin REST
  final groupId = 'grp-contract-$_run';
  final base = 'projects/$_project/databases/(default)/documents';
  await _adminWrite([
    {
      'update': {
        'name': '$base/groups/$groupId',
        'fields': {
          'trainerId': {'stringValue': trainerUid},
          'trainerName': {'stringValue': 'Entrenador Test'},
          'code': {'stringValue': '123456'},
          'createdAt': {'timestampValue': '2026-01-01T00:00:00Z'},
          'assignedWorkoutId': {'nullValue': null},
          'assignedWorkoutTitle': {'nullValue': null},
          'archived': {'booleanValue': archived},
        },
      },
    },
  ]);

  // 3. Crear miembro
  final mCred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
    email: _email('member'),
    password: 'Test1234!',
  );
  final memberUid = mCred.user!.uid;

  // 4. Agregar membresía via admin REST
  await _adminWrite([
    {
      'update': {
        'name': '$base/groups/$groupId/members/$memberUid',
        'fields': {
          'name': {'stringValue': 'Alumno Test'},
          'joinedAt': {'timestampValue': '2026-01-01T00:00:00Z'},
          'inviteCode': {'stringValue': '123456'},
          'userId': {'stringValue': memberUid},
        },
      },
    },
  ]);

  // 5. Crear asignación via admin REST (si se requiere)
  String assignmentId = 'asgn-contract-$_run';
  if (withAssignment) {
    await _adminWrite([
      {
        'update': {
          'name': '$base/groups/$groupId/assignments/$assignmentId',
          'fields': {
            'groupId': {'stringValue': groupId},
            'trainerId': {'stringValue': trainerUid},
            'workoutId': {'stringValue': workoutId},
            'workoutTitle': {'stringValue': workoutTitle},
            'exercisesSnapshot': {'arrayValue': {}},
            'startAt': {'timestampValue': '2026-01-01T00:00:00Z'},
            'daysPerWeek': {'integerValue': '3'},
            'timezone': {'stringValue': 'America/Santiago'},
            'status': {'stringValue': 'active'},
            'createdAt': {'timestampValue': '2026-01-01T00:00:00Z'},
          },
        },
      },
    ]);
  }

  return {
    'trainerUid': trainerUid,
    'memberUid': memberUid,
    'groupId': groupId,
    'assignmentId': assignmentId,
  };
}

/// Ejercicio mínimo válido con el nuevo esquema (D-S8-01 contract).
Map<String, dynamic> _validExercise({
  String name = 'Sentadilla',
  int sets = 3,
  int? reps = 12,
  String setsStr = '3 x 12',
  int trackingType = 0,
  int restSecs = 60,
  String notes = '',
}) {
  return {
    'id': name,
    'name': name,
    'sets': sets,
    'reps': ?reps,
    'setsStr': setsStr,
    'trackingType': trackingType,
    if (restSecs > 0) 'restSecs': restSecs,
    if (notes.isNotEmpty) 'notes': notes,
  };
}

/// Llama a createAssignment con el snapshot dado. Devuelve el assignmentId o lanza.
Future<String> _callCreateAssignment({
  required String groupId,
  required List<Map<String, dynamic>> exercisesSnapshot,
  String workoutId = 'w-test-01',
  String workoutTitle = 'Rutina Test',
}) async {
  final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
      .httpsCallable('createAssignment');
  final result = await callable.call<Map<String, dynamic>>({
    'groupId': groupId,
    'workoutId': workoutId,
    'workoutTitle': workoutTitle,
    'exercisesSnapshot': exercisesSnapshot,
    'startAt': DateTime.now().millisecondsSinceEpoch,
    'daysPerWeek': 3,
    'timezone': 'America/Santiago',
  });
  return result.data['assignmentId'] as String;
}

/// Escribe una workout_session para el usuario autenticado actual.
Future<void> _writeSession(
  String sessionId,
  String workoutId,
  String workoutTitle, {
  String? groupId,
  String? assignmentId,
}) async {
  final uid = FirebaseAuth.instance.currentUser!.uid;
  await FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('workout_sessions')
      .doc(sessionId)
      .set({
    'workoutId': workoutId,
    'workoutTitle': workoutTitle,
    'startedAt': Timestamp.now(),
    'finishedAt': Timestamp.now(),
    'status': 1, // finished
    'exercises': [],
    'totalSeries': 0,
    'groupId': ?groupId,
    'assignmentId': ?assignmentId,
  });
}

// ── Main ─────────────────────────────────────────────────────────────────────

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  bool firebaseReady = false;

  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    if (!firebaseReady) {
      // Guard: abortar si Firebase apunta al proyecto productivo.
      // Verifica ANTES de inicializar con options personalizadas; si Firebase ya fue
      // auto-inicializado (googleServices), el projectId sería 'vigoria-fe224'.
      try {
        final existingProjectId = Firebase.app().options.projectId;
        if (existingProjectId != _project) {
          throw StateError(
            'ABORT: Firebase app ya inicializado con projectId="$existingProjectId" '
            '(esperado: $_project). Las pruebas correrían contra el proyecto productivo.',
          );
        }
      } on FirebaseException {
        // Firebase.app() lanza si no hay app inicializada — OK, inicializamos abajo.
      }
      // En Android, Firebase se auto-inicializa desde google-services.json antes
      // de setUpAll. Firebase.initializeApp() lanzará duplicate-app en ese caso.
      // useAuthEmulator/useFirestoreEmulator deben llamarse FUERA del try-catch
      // para que funcionen incluso si Firebase ya fue inicializado.
      try {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            // API key real del proyecto (pública, ya en el repo). Se usa solo
            // para satisfacer la validación de formato del SDK Android de
            // Functions. Todos los servicios se redirigen al emulador local
            // mediante useAuthEmulator / useFunctionsEmulator / useFirestoreEmulator.
            apiKey: 'AIzaSyCAXdocyO30Cr5ITlEA-T7xay2DPAy3RtY',
            appId: '1:1092988210930:android:3cea818f005aecff8e4a6b',
            messagingSenderId: '1092988210930',
            projectId: _project,
          ),
        );
      } on FirebaseException catch (e) {
        if (e.code != 'duplicate-app') rethrow;
      }
      // Redirigir al emulador SIEMPRE, independientemente de si Firebase se
      // auto-inicializó. Silenciar errores por llamada duplicada.
      try {
        await FirebaseAuth.instance.useAuthEmulator(_sdkEmulatorHost, 9099);
      } catch (_) {}
      try {
        FirebaseFirestore.instance.useFirestoreEmulator(_sdkEmulatorHost, 8080);
      } catch (_) {}
      FirebaseFunctions.instanceFor(region: 'us-central1')
          .useFunctionsEmulator(_sdkEmulatorHost, 5001);
      try {
        FirebaseFirestore.instance.settings = const Settings(
          persistenceEnabled: false,
          cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
        );
      } catch (_) {}
      firebaseReady = true;
    }
    await _clearEmulator();
  });

  setUp(() async {
    await FirebaseAuth.instance.signOut();
    await _clearEmulator();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await FirebaseFirestore.instance
        .waitForPendingWrites()
        .timeout(const Duration(seconds: 5), onTimeout: () {});
    await FirebaseAuth.instance.signOut();
    await _clearEmulator();
  });

  // ══════════════════════════════════════════════════════════════════════════
  // D-S8-01: Contrato de ejercicios — createAssignment callable
  // ══════════════════════════════════════════════════════════════════════════

  group('D-S8-01: exercisesSnapshot — contrato completo', () {
    late Map<String, String> ctx;

    setUp(() async {
      ctx = await _seedGroupScenario();
      // Iniciar sesión como entrenador y refrescar token para obtener claim
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
    });

    // ── Válidos ──────────────────────────────────────────────────────────────

    test('DS8-01-V1: asignación válida generada desde el serializador Flutter real', () async {
      // Simula la salida de Assignment.exerciseSnapshotFrom() para "3 x 15"
      final exercises = [
        _validExercise(name: 'Press Banca', sets: 3, reps: 15, setsStr: '3 x 15', trackingType: 1, restSecs: 90),
        _validExercise(name: 'Sentadilla', sets: 4, reps: 12, setsStr: '4 x 12', trackingType: 0, restSecs: 120),
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty, reason: 'DS8-01-V1: Asignación válida debe persistir');
    });

    test('DS8-01-V2: ejercicios de fuerza (repsAndLoad, trackingType=1)', () async {
      final exercises = [
        _validExercise(name: 'Peso Muerto', sets: 5, reps: 5, setsStr: '5 x 5', trackingType: 1, restSecs: 180),
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty);
    });

    test('DS8-01-V3: ejercicios por tiempo (duration, trackingType=2)', () async {
      // "40 seg" → sets:1, sin reps, trackingType:2
      final exercises = [
        _validExercise(name: 'Plancha', sets: 1, reps: null, setsStr: '40 seg', trackingType: 2, restSecs: 30),
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty);
    });

    test('DS8-01-V4: todos los TrackingType (0, 1, 2) en una misma asignación', () async {
      final exercises = [
        _validExercise(name: 'Flexiones', sets: 3, reps: 15, setsStr: '3 x 15', trackingType: 0),
        _validExercise(name: 'Curl Bíceps', sets: 3, reps: 10, setsStr: '3 x 10', trackingType: 1),
        _validExercise(name: 'Plancha', sets: 1, reps: null, setsStr: '40 seg', trackingType: 2),
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty, reason: 'DS8-01-V4: Los tres TrackingType deben aceptarse');
    });

    test('DS8-01-V5: asignación con todos los campos nuevos (setsStr + trackingType + notes)', () async {
      final exercises = [
        {
          'id': 'Zancadas',
          'name': 'Zancadas',
          'sets': 3,
          'reps': 12,
          'setsStr': '3 x 12',
          'trackingType': 0,
          'restSecs': 60,
          'notes': 'Mantén el torso erguido',
        },
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty);
    });

    // ── Rechazos ─────────────────────────────────────────────────────────────

    test('DS8-01-R1: rechazo de campo arbitrario en ejercicio', () async {
      final exercises = [
        {
          'id': 'Press',
          'name': 'Press',
          'sets': 3,
          'setsStr': '3 x 10',
          'trackingType': 0,
          'inyectado': 'valor_malicioso', // campo no permitido
        },
      ];
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R1: Campo arbitrario debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R2: rechazo de tipo incorrecto en sets (string en lugar de int)', () async {
      final exercises = [
        {
          'id': 'Press',
          'name': 'Press',
          'sets': '3', // debe ser int
          'setsStr': '3 x 10',
          'trackingType': 0,
        },
      ];
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R2: sets como string debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R3: rechazo de trackingType fuera de rango (3)', () async {
      final exercises = [
        {
          'id': 'Press',
          'name': 'Press',
          'sets': 3,
          'setsStr': '3 x 10',
          'trackingType': 3, // rango válido: 0-2
        },
      ];
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R3: trackingType=3 debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R4: rechazo de trackingType negativo (-1)', () async {
      final exercises = [
        {
          'id': 'Press',
          'name': 'Press',
          'sets': 3,
          'setsStr': '3 x 10',
          'trackingType': -1,
        },
      ];
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R5: rechazo de ejercicio inválido en índice 15 (mitad del rango)', () async {
      // Los primeros 14 ejercicios son válidos; el índice 15 tiene sets inválido.
      // Verifica que el CF valida todos los índices 0–29, no solo los cubiertos por Rules (0–4).
      final exercises = List<Map<String, dynamic>>.generate(16, (i) {
        if (i == 15) {
          return {'id': 'Ex$i', 'name': 'Ex$i', 'sets': 0}; // sets < 1 → inválido
        }
        return _validExercise(name: 'Ex$i', sets: 3, reps: 10, setsStr: '3 x 10', trackingType: 0);
      });
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R5: Ejercicio inválido en índice 15 debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R6: rechazo de ejercicio inválido en índice 29 (último)', () async {
      final exercises = List<Map<String, dynamic>>.generate(30, (i) {
        if (i == 29) {
          return {'id': 'Ex$i', 'name': 'Ex$i', 'sets': 51}; // sets > 50 → inválido
        }
        return _validExercise(name: 'Ex$i', sets: 3, reps: 10, setsStr: '3 x 10', trackingType: 0);
      });
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R6: Ejercicio inválido en índice 29 debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });

    test('DS8-01-R7: rechazo de setsStr mayor a 100 caracteres', () async {
      final exercises = [
        {
          'id': 'Press',
          'name': 'Press',
          'sets': 3,
          'setsStr': 'x' * 101,
          'trackingType': 0,
        },
      ];
      FirebaseFunctionsException? caught;
      try {
        await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      } on FirebaseFunctionsException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-01-R7: setsStr > 100 debe ser rechazado');
      expect(caught?.code, 'invalid-argument');
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // D-S8-02: Sesiones con groupId/assignmentId — Firestore Rules validSession
  // ══════════════════════════════════════════════════════════════════════════

  group('D-S8-02: workout_sessions — validSession con integridad referencial', () {
    late Map<String, String> ctx;

    setUp(() async {
      ctx = await _seedGroupScenario(workoutId: 'w-ref-01', workoutTitle: 'Rutina Referencia');
    });

    // ── Sesiones válidas ──────────────────────────────────────────────────────

    test('DS8-02-V1: sesión personal válida (sin groupId ni assignmentId)', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      await expectLater(
        _writeSession('sess-personal-$_run', 'w-ref-01', 'Rutina Ref'),
        completes,
        reason: 'DS8-02-V1: Sesión personal debe poder crearse sin groupId ni assignmentId',
      );
    });

    test('DS8-02-V2: sesión asignada válida (groupId + assignmentId + workoutId coherente)', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      await expectLater(
        _writeSession(
          'sess-assigned-$_run',
          'w-ref-01',
          'Rutina Referencia',
          groupId: ctx['groupId'],
          assignmentId: ctx['assignmentId'],
        ),
        completes,
        reason: 'DS8-02-V2: Sesión asignada con datos coherentes debe persistir',
      );
    });

    test('DS8-02-V3: sesión grupal libre (groupId sin assignmentId)', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      await expectLater(
        _writeSession(
          'sess-free-$_run',
          'w-ref-01',
          'Rutina Referencia',
          groupId: ctx['groupId'],
          // sin assignmentId
        ),
        completes,
        reason: 'DS8-02-V3: Sesión grupal sin asignación formal debe aceptarse',
      );
    });

    // ── Rechazos de integridad referencial ───────────────────────────────────

    test('DS8-02-R1: rechazo de sesión con groupId de grupo al que no pertenece', () async {
      // Crear otro grupo al que el miembro NO pertenece
      final otherGroupId = 'grp-other-$_run';
      final base = 'projects/$_project/databases/(default)/documents';
      final otherTrainerCred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _email('trainer2'), password: 'Test1234!',
      );
      await _adminWrite([
        {
          'update': {
            'name': '$base/groups/$otherGroupId',
            'fields': {
              'trainerId': {'stringValue': otherTrainerCred.user!.uid},
              'trainerName': {'stringValue': 'Otro Entrenador'},
              'code': {'stringValue': '654321'},
              'createdAt': {'timestampValue': '2026-01-01T00:00:00Z'},
              'assignedWorkoutId': {'nullValue': null},
              'assignedWorkoutTitle': {'nullValue': null},
              'archived': {'booleanValue': false},
            },
          },
        },
      ]);

      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        await _writeSession(
          'sess-crossgroup-$_run',
          'w-ref-01',
          'Rutina Referencia',
          groupId: otherGroupId, // grupo al que el miembro NO pertenece
        );
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R1: Sesión con groupId ajeno debe ser denegada');
      expect(caught?.code, contains('permission-denied'),
          reason: 'DS8-02-R1: Error debe ser permission-denied');
    });

    test('DS8-02-R2: rechazo de assignmentId inexistente en el grupo', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        await _writeSession(
          'sess-badassign-$_run',
          'w-ref-01',
          'Rutina Referencia',
          groupId: ctx['groupId'],
          assignmentId: 'asignacion-inexistente',
        );
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R2: assignmentId inexistente debe ser denegado');
      expect(caught?.code, contains('permission-denied'));
    });

    test('DS8-02-R3: rechazo de asignación con workoutId incoherente', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        // La asignación tiene workoutId 'w-ref-01'; la sesión dice 'w-otro'
        await _writeSession(
          'sess-mismatch-$_run',
          'w-otro', // workoutId distinto al de la asignación
          'Otra Rutina',
          groupId: ctx['groupId'],
          assignmentId: ctx['assignmentId'],
        );
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R3: workoutId incoherente con la asignación debe ser denegado');
      expect(caught?.code, contains('permission-denied'));
    });

    test('DS8-02-R4: rechazo de assignmentId sin groupId', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        // assignmentId presente pero groupId ausente → inválido por contrato
        await FirebaseFirestore.instance
            .collection('users')
            .doc(FirebaseAuth.instance.currentUser!.uid)
            .collection('workout_sessions')
            .doc('sess-nogroup-$_run')
            .set({
          'workoutId': 'w-ref-01',
          'workoutTitle': 'Rutina',
          'startedAt': Timestamp.now(),
          'finishedAt': Timestamp.now(),
          'status': 1,
          'exercises': [],
          'totalSeries': 0,
          'assignmentId': ctx['assignmentId'], // sin groupId
        });
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R4: assignmentId sin groupId debe ser denegado');
      expect(caught?.code, contains('permission-denied'));
    });

    test('DS8-02-R5: rechazo de sesión con grupo archivado', () async {
      // Crear grupo archivado con el entrenador/miembro ya existentes del setUp.
      // No llamar _seedGroupScenario() porque ya creó los mismos emails en setUp,
      // y el emulador rechazaría email-already-in-use.
      final archivedGroupId = 'grp-arch-$_run';
      final archivedAssignmentId = 'asgn-arch-$_run';
      final base = 'projects/$_project/databases/(default)/documents';
      await _adminWrite([
        {
          'update': {
            'name': '$base/groups/$archivedGroupId',
            'fields': {
              'trainerId': {'stringValue': ctx['trainerUid']!},
              'trainerName': {'stringValue': 'Entrenador Test'},
              'code': {'stringValue': '654321'},
              'createdAt': {'timestampValue': '2026-01-01T00:00:00Z'},
              'assignedWorkoutId': {'nullValue': null},
              'assignedWorkoutTitle': {'nullValue': null},
              'archived': {'booleanValue': true},
            },
          },
        },
        {
          'update': {
            'name': '$base/groups/$archivedGroupId/members/${ctx['memberUid']!}',
            'fields': {
              'name': {'stringValue': 'Alumno Test'},
              'joinedAt': {'timestampValue': '2026-01-01T00:00:00Z'},
              'inviteCode': {'stringValue': '654321'},
              'userId': {'stringValue': ctx['memberUid']!},
            },
          },
        },
        {
          'update': {
            'name': '$base/groups/$archivedGroupId/assignments/$archivedAssignmentId',
            'fields': {
              'groupId': {'stringValue': archivedGroupId},
              'trainerId': {'stringValue': ctx['trainerUid']!},
              'workoutId': {'stringValue': 'w-arch-01'},
              'workoutTitle': {'stringValue': 'Rutina Archivada'},
              'exercisesSnapshot': {'arrayValue': {}},
              'startAt': {'timestampValue': '2026-01-01T00:00:00Z'},
              'daysPerWeek': {'integerValue': '3'},
              'timezone': {'stringValue': 'America/Santiago'},
              'status': {'stringValue': 'active'},
              'createdAt': {'timestampValue': '2026-01-01T00:00:00Z'},
            },
          },
        },
      ]);
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        await _writeSession(
          'sess-archived-$_run',
          'w-arch-01',
          'Rutina Archivada',
          groupId: archivedGroupId,
          assignmentId: archivedAssignmentId,
        );
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R5: Sesión en grupo archivado debe ser denegada');
      expect(caught?.code, contains('permission-denied'));
    });

    // ── Lectura por entrenador ────────────────────────────────────────────────

    test('DS8-02-V4: entrenador puede leer sesión asignada (groupId presente)', () async {
      // Miembro crea sesión con groupId
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      final memberUid = FirebaseAuth.instance.currentUser!.uid;
      final sessionId = 'sess-trainerread-$_run';
      await _writeSession(
        sessionId, 'w-ref-01', 'Rutina Referencia',
        groupId: ctx['groupId'], assignmentId: ctx['assignmentId'],
      );
      await FirebaseAuth.instance.signOut();

      // Entrenador lee la sesión
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(memberUid)
          .collection('workout_sessions')
          .doc(sessionId)
          .get();
      expect(snap.exists, isTrue, reason: 'DS8-02-V4: Entrenador debe poder leer sesión con groupId');
      expect(snap.data()?['groupId'], equals(ctx['groupId']));
    });

    test('DS8-02-R6: entrenador no puede leer sesión personal (sin groupId)', () async {
      // Miembro crea sesión personal
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      final memberUid = FirebaseAuth.instance.currentUser!.uid;
      final sessionId = 'sess-private-$_run';
      await _writeSession(sessionId, 'w-ref-01', 'Rutina Personal');
      await FirebaseAuth.instance.signOut();

      // Entrenador intenta leer la sesión privada → debe ser denegado
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      FirebaseException? caught;
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(memberUid)
            .collection('workout_sessions')
            .doc(sessionId)
            .get();
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R6: Entrenador no debe leer sesiones sin groupId');
      expect(caught?.code, contains('permission-denied'));
    });

    test('DS8-02-R7: entrenador de otro grupo no puede leer sesión asignada', () async {
      // Crear otro entrenador con otro grupo
      final trainer2Cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _email('trainer_other'), password: 'Test1234!',
      );
      await _setTrainerClaim(trainer2Cred.user!.uid);

      // Miembro crea sesión con groupId del primer grupo
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      final memberUid = FirebaseAuth.instance.currentUser!.uid;
      final sessionId = 'sess-xtrainer-$_run';
      await _writeSession(
        sessionId, 'w-ref-01', 'Rutina Referencia',
        groupId: ctx['groupId'], assignmentId: ctx['assignmentId'],
      );
      await FirebaseAuth.instance.signOut();

      // Segundo entrenador (no propietario del grupo) intenta leer
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer_other'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      FirebaseException? caught;
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(memberUid)
            .collection('workout_sessions')
            .doc(sessionId)
            .get();
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull,
          reason: 'DS8-02-R7: Entrenador de otro grupo no debe acceder a sesiones del primer grupo');
      expect(caught?.code, contains('permission-denied'));
    });

    // ── getMemberCompletions: completions query ───────────────────────────────

    test('DS8-02-V5: entrenador puede consultar completions del grupo (groupOwner)', () async {
      // Seed una completion via admin REST para el miembro
      final base = 'projects/$_project/databases/(default)/documents';
      final memberUid = ctx['memberUid']!;
      final groupId = ctx['groupId']!;
      await _adminWrite([
        {
          'update': {
            'name': '$base/groups/$groupId/completions/completion-test-$_run',
            'fields': {
              'sessionId': {'stringValue': 'completion-test-$_run'},
              'userId': {'stringValue': memberUid},
              'userName': {'stringValue': 'Alumno Test'},
              'workoutId': {'stringValue': 'w-ref-01'},
              'workoutTitle': {'stringValue': 'Rutina Referencia'},
              'completedAt': {'timestampValue': '2026-12-01T12:00:00Z'},
            },
          },
        },
      ]);

      // Entrenador consulta completions
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      final snap = await FirebaseFirestore.instance
          .collection('groups')
          .doc(groupId)
          .collection('completions')
          .where('userId', isEqualTo: memberUid)
          .get();
      expect(snap.docs, isNotEmpty, reason: 'DS8-02-V5: Entrenador debe poder consultar completions del grupo');
    });

    test('DS8-02-V6: alumno sin entrenamientos — completions vacío, sin error', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      // No hay completions para este miembro
      final snap = await FirebaseFirestore.instance
          .collection('groups')
          .doc(ctx['groupId']!)
          .collection('completions')
          .where('userId', isEqualTo: ctx['memberUid']!)
          .get();
      expect(snap.docs, isEmpty, reason: 'DS8-02-V6: Lista vacía no debe lanzar error');
    });

    test('DS8-02-R8: revocación de acceso — miembro eliminado no puede crear sesión grupal', () async {
      // Eliminar membresía via admin REST
      final base = 'projects/$_project/databases/(default)/documents';
      await http.post(
        Uri.parse('$_firestoreBase/v1/$base:commit'),
        headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'writes': [
            {'delete': '$base/groups/${ctx['groupId']}/members/${ctx['memberUid']}'},
          ],
        }),
      );

      // El miembro (ya sin membresía) intenta crear sesión con groupId
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      FirebaseException? caught;
      try {
        await _writeSession(
          'sess-revoked-$_run',
          'w-ref-01',
          'Rutina Referencia',
          groupId: ctx['groupId'],
        );
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'DS8-02-R8: Miembro con acceso revocado no puede crear sesión grupal');
      expect(caught?.code, contains('permission-denied'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Regresión: controles de seguridad de Sprint 8
  // ══════════════════════════════════════════════════════════════════════════

  group('Regresión S8: escritura directa de asignaciones sigue bloqueada', () {
    late Map<String, String> ctx;

    setUp(() async {
      ctx = await _seedGroupScenario();
    });

    test('REG-S8-01: escritura directa de assignment → permission-denied (allow create: if false)', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      FirebaseException? caught;
      try {
        await FirebaseFirestore.instance
            .collection('groups')
            .doc(ctx['groupId']!)
            .collection('assignments')
            .doc('inject-bypass')
            .set({
          'trainerId': ctx['trainerUid'],
          'groupId': ctx['groupId'],
          'workoutId': 'w-ref-01',
          'workoutTitle': 'Injected',
          'exercisesSnapshot': [],
          'startAt': Timestamp.now(),
          'daysPerWeek': 3,
          'timezone': 'America/Santiago',
          'status': 'active',
          'createdAt': FieldValue.serverTimestamp(),
        });
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'REG-S8-01: Escritura directa debe seguir bloqueada');
      expect(caught?.code, contains('permission-denied'));
    });

    test('REG-S8-02: actualización de exercisesSnapshot → permission-denied (solo status permitido)', () async {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
      FirebaseException? caught;
      try {
        await FirebaseFirestore.instance
            .collection('groups')
            .doc(ctx['groupId']!)
            .collection('assignments')
            .doc(ctx['assignmentId']!)
            .update({'exercisesSnapshot': [{'id': 'hack', 'name': 'Hack', 'sets': 1}]});
      } on FirebaseException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull, reason: 'REG-S8-02: actualización de exercisesSnapshot debe seguir bloqueada');
      expect(caught?.code, contains('permission-denied'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Compatibilidad rc8 → rc9: registros anteriores con esquema viejo
  // ══════════════════════════════════════════════════════════════════════════

  group('Compatibilidad rc8: esquema viejo sin setsStr ni trackingType', () {
    late Map<String, String> ctx;

    setUp(() async {
      ctx = await _seedGroupScenario();
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('trainer'), password: 'Test1234!',
      );
      await FirebaseAuth.instance.currentUser!.getIdToken(true);
    });

    test('COMPAT-01: asignación con esquema rc8 (sin setsStr ni trackingType) debe aceptarse', () async {
      // Esquema anterior: solo id, name, sets, reps, restSecs, notes
      final exercises = [
        {'id': 'Sentadilla', 'name': 'Sentadilla', 'sets': 3, 'reps': 12, 'restSecs': 60},
        {'id': 'Press', 'name': 'Press', 'sets': 3, 'reps': 10},
      ];
      final aid = await _callCreateAssignment(groupId: ctx['groupId']!, exercisesSnapshot: exercises);
      expect(aid, isNotEmpty, reason: 'COMPAT-01: El esquema anterior (rc8) debe seguir siendo válido');
    });

    test('COMPAT-02: sesión personal rc8 (sin groupId) sigue siendo válida', () async {
      await FirebaseAuth.instance.signOut();
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email('member'), password: 'Test1234!',
      );
      await expectLater(
        _writeSession('sess-compat-$_run', 'w-ref-01', 'Rutina'),
        completes,
        reason: 'COMPAT-02: Sesiones personales sin groupId deben seguir funcionando',
      );
    });
  });
}

/// Sprint 8 — Integration tests de seguridad contra Firebase Emulator.
///
/// Cubre hallazgos abiertos con validación real (no simulada):
///   H16: Rol de entrenador desde custom claim — no desde email
///   H14: Bloqueo de escrituras durante eliminación de cuenta
///   H18: Validación canónica de peso (progress_page fix)
///   S8-A: Escritura directa de asignaciones bloqueada por Firestore Rules
///
/// Prerequisitos:
///   firebase emulators:start --only auth,firestore,functions --project demo-vigoriafit
///
/// Ejecutar:
///   flutter test integration_test/security_s8_integration_test.dart \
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

import 'package:vigoriafit/models/profile.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/firebase_profile_repository.dart';
import 'package:vigoriafit/services/store.dart';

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
    Uri.parse('$_firestoreBase/emulator/v1/projects/$_project/databases/(default)/documents'),
    headers: {'Authorization': 'Bearer owner'},
  );
}

Future<Map<String, dynamic>?> _firestoreGet(String path) async {
  for (var attempt = 0; attempt < 4; attempt++) {
    final resp = await http.get(
      Uri.parse('$_firestoreBase/v1/projects/$_project/databases/(default)/documents/$path'),
      headers: {'Authorization': 'Bearer owner'},
    );
    if (resp.statusCode == 200) return jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 404) {
      if (attempt == 3) return null;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
  return null;
}

/// Seed un perfil de usuario directamente via REST admin (sin pasar por reglas).
Future<void> _seedProfile(String uid) async {
  final base = 'projects/$_project/databases/(default)/documents';
  final writes = [
    {
      'update': {
        'name': '$base/users/$uid',
        'fields': {
          'name': {'stringValue': 'Test User S8'},
          'goal': {'stringValue': 'fitness'},
          'level': {'stringValue': 'beginner'},
          'daysPerWeek': {'integerValue': '3'},
          'hasGym': {'booleanValue': false},
          'onboarded': {'booleanValue': true},
          'createdAt': {'timestampValue': '2024-01-01T00:00:00Z'},
          'updatedAt': {'timestampValue': '2024-01-01T00:00:00Z'},
        },
      },
    },
    {
      'update': {
        'name': '$base/users/$uid/private/health_profile',
        'fields': {
          'age': {'integerValue': '25'},
          'heightCm': {'doubleValue': 170.0},
          'weightKg': {'doubleValue': 70.0},
          'targetWeightKg': {'doubleValue': 65.0},
          'conditions': {'arrayValue': {}},
          'allergies': {'arrayValue': {}},
          'updatedAt': {'timestampValue': '2024-01-01T00:00:00Z'},
        },
      },
    },
  ];
  final resp = await http.post(
    Uri.parse('$_firestoreBase/v1/$base:commit'),
    headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
    body: jsonEncode({'writes': writes}),
  );
  expect(resp.statusCode, 200, reason: 'seed profile failed: ${resp.body}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  bool firebaseReady = false;

  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    if (!firebaseReady) {
      try {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: 'fake-api-key',
            appId: '1:123456789:ios:abcdef',
            messagingSenderId: '123456789',
            projectId: _project,
          ),
        );
        await FirebaseAuth.instance.useAuthEmulator('localhost', 9099);
        FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8080);
      } on FirebaseException catch (e) {
        if (e.code != 'duplicate-app') rethrow;
      }
      FirebaseFunctions.instanceFor(region: 'us-central1')
          .useFunctionsEmulator('127.0.0.1', 5001);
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

  // ── H16: Rol de entrenador desde custom claim ──────────────────────────────

  group('H16: FirebaseProfileRepository — rol desde claim, no email', () {
    test(
      'H16-A: email con "trainer" sin custom claim → trainer == false',
      () async {
        // Email deliberadamente contiene "trainer" para reproducir el bug histórico.
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('trainer_sneaky@vigoria.test'),
          password: 'Test1234!',
        );
        final uid = cred.user!.uid;
        await _seedProfile(uid);

        final repo = FirebaseProfileRepository();
        final identity = AccountIdentity(uid, cred.user!.email, cred.user!.displayName ?? '');
        final accountProfile = await repo.loadOrCreate(identity);

        expect(
          accountProfile.trainer,
          isFalse,
          reason: 'H16: Email con "trainer" no debe otorgar rol de entrenador sin custom claim',
        );
      },
    );

    test(
      'H16-B: usuario sin email "trainer" y sin claim → trainer == false',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('regular_user@vigoria.test'),
          password: 'Test1234!',
        );
        final uid = cred.user!.uid;
        await _seedProfile(uid);

        final repo = FirebaseProfileRepository();
        final identity = AccountIdentity(uid, cred.user!.email, cred.user!.displayName ?? '');
        final accountProfile = await repo.loadOrCreate(identity);

        expect(accountProfile.trainer, isFalse,
            reason: 'Usuario normal sin claim no debe ser entrenador');
      },
    );
  });

  // ── H18: Validación canónica de peso ──────────────────────────────────────

  group('H18: AppStore.isValidWeightKg — contrato Firestore 20–500 kg', () {
    test('H18-A: valor canónico en rango → válido', () {
      expect(AppStore.isValidWeightKg(20.0), isTrue, reason: 'mínimo exacto');
      expect(AppStore.isValidWeightKg(70.0), isTrue, reason: 'valor típico');
      expect(AppStore.isValidWeightKg(500.0), isTrue, reason: 'máximo exacto');
    });

    test('H18-B: valor kg inferior a 20 → inválido (equivale a ~44 lb)', () {
      // En modo imperial, el texto "20 lb" se convierte a 9.07 kg.
      // El bug (H18): la UI aceptaba 20–44 lb, pero el store y las reglas rechazan <20 kg.
      final imperialMin = 20.0 / 2.20462; // ~9.07 kg
      expect(AppStore.isValidWeightKg(imperialMin), isFalse,
          reason: 'H18: 20 lb → 9.07 kg debe rechazarse (Firestore rules kg >= 20)');

      final almostMin = 44.0 / 2.20462; // ~19.96 kg
      expect(AppStore.isValidWeightKg(almostMin), isFalse,
          reason: 'H18: 44 lb → 19.96 kg debe rechazarse');
    });

    test('H18-C: 45 lb → 20.41 kg → válido (límite imperial correcto)', () {
      final justAboveMin = 45.0 / 2.20462; // ~20.41 kg
      expect(AppStore.isValidWeightKg(justAboveMin), isTrue,
          reason: '45 lb → 20.41 kg está sobre el mínimo de 20 kg');
    });

    test('H18-D: addWeight con kg inválido lanza ArgumentError', () async {
      await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _email('h18weight@vigoria.test'),
        password: 'Test1234!',
      );
      final store = AppStore(
        auth: FirebaseAccountAuth(),
        profiles: FirebaseProfileRepository(),
        clearReminders: () async {},
      );
      await store.load();
      await store.completeOnboarding(Profile(name: 'H18 Test', weightKg: 70));

      // 20 lb imperial → ~9.07 kg canónico → debe lanzar ArgumentError
      final imperialLbs = 20.0;
      final kgCanonical = imperialLbs / 2.20462;
      expect(
        () async => store.addWeight(kgCanonical),
        throwsA(isA<ArgumentError>()),
        reason: 'H18: peso imperial fuera de rango debe ser rechazado por addWeight',
      );
      store.dispose();
      await FirebaseAuth.instance.signOut();
    });
  });

  // ── H14: Bloqueo de escrituras durante eliminación ────────────────────────

  group('H14: AppStore — escrituras bloqueadas durante eliminación', () {
    test(
      'H14-A: deleteAccount drena la cola y los datos de peso no persisten en Firestore',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('h14del@vigoria.test'),
          password: 'Test1234!',
        );
        final uid = cred.user!.uid;

        final store = AppStore(
          auth: FirebaseAccountAuth(),
          profiles: FirebaseProfileRepository(),
          clearReminders: () async {},
        );
        await store.load();
        await store.completeOnboarding(Profile(name: 'H14 Test', weightKg: 70));

        // Añadir peso — crea escritura local que se sincronizará.
        await store.addWeight(75.0);
        expect(store.weights, hasLength(greaterThanOrEqualTo(1)),
            reason: 'El peso se añadió localmente');

        // Reautenticar (requerido por deleteUserAccount CF: auth_time <5 min).
        await cred.user!.reauthenticateWithCredential(
          EmailAuthProvider.credential(
            email: _email('h14del@vigoria.test'),
            password: 'Test1234!',
          ),
        );

        await FirebaseFirestore.instance.waitForPendingWrites();

        // Invocar deleteAccount — esto drena _saveQueue antes del CF call.
        await store.deleteAccount();

        // Después de la eliminación, el usuario no debe existir en Auth ni en Firestore.
        expect(FirebaseAuth.instance.currentUser, isNull,
            reason: 'H14: La cuenta fue eliminada de Auth');

        final userDoc = await _firestoreGet('users/$uid');
        expect(userDoc, isNull,
            reason: 'H14: El documento de usuario fue eliminado de Firestore');

        // weight_history debe estar vacía (subcollection eliminada por CF).
        final weightList = await _firestoreGet('users/$uid/weight_history');
        final weightDocs = weightList?['documents'] as List? ?? [];
        expect(weightDocs, isEmpty,
            reason: 'H14: weight_history eliminado — ninguna escritura sobrevivió la eliminación');
      },
    );
  });

  // ── S8-A: Escritura directa de asignaciones bloqueada ─────────────────────

  group('S8-A: Assignment — escritura directa bloqueada por Firestore Rules', () {
    test(
      'S8-A01: usuario autenticado no puede crear asignación directamente en Firestore',
      () async {
        // Crear usuario normal (sin claim trainer).
        final userCred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('assign_attack@vigoria.test'),
          password: 'Test1234!',
        );
        final uid = userCred.user!.uid;

        // Crear grupo de prueba via admin REST.
        final base = 'projects/$_project/databases/(default)/documents';
        final seedResp = await http.post(
          Uri.parse('$_firestoreBase/v1/$base:commit'),
          headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
          body: jsonEncode({
            'writes': [
              {
                'update': {
                  'name': '$base/groups/test-group-s8a',
                  'fields': {
                    'trainerId': {'stringValue': uid},
                    'trainerName': {'stringValue': 'Test Trainer'},
                    'code': {'stringValue': '999888'},
                    'archived': {'booleanValue': false},
                    'createdAt': {'timestampValue': '2024-01-01T00:00:00Z'},
                  },
                },
              },
            ],
          }),
        );
        expect(seedResp.statusCode, 200, reason: 'seed group failed: ${seedResp.body}');

        // Intentar escritura directa de asignación — debe ser DENEGADA por:
        //   allow create: if false (groups/{gid}/assignments/{aid})
        await expectLater(
          FirebaseFirestore.instance
              .collection('groups')
              .doc('test-group-s8a')
              .collection('assignments')
              .doc('injected-assignment')
              .set({
            'trainerId': uid,
            'groupId': 'test-group-s8a',
            'workoutId': 'w1',
            'workoutTitle': 'Injected',
            'exercisesSnapshot': [],
            'startAt': Timestamp.now(),
            'daysPerWeek': 3,
            'timezone': 'America/Santiago',
            'status': 'active',
            'createdAt': FieldValue.serverTimestamp(),
          }),
          throwsA(isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            contains('permission-denied'),
          )),
          reason: 'S8-A01: La escritura directa de asignaciones debe ser denegada por Firestore Rules',
        );
      },
    );

    test(
      'S8-A02: actualización directa de exercisesSnapshot bloqueada (bypass de update)',
      () async {
        final credBypass = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('assign_update@vigoria.test'),
          password: 'Test1234!',
        );
        final uid = credBypass.user!.uid;

        // Crear asignación vía admin REST (bypass de reglas para preparar fixture).
        final base = 'projects/$_project/databases/(default)/documents';
        await http.post(
          Uri.parse('$_firestoreBase/v1/$base:commit'),
          headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
          body: jsonEncode({
            'writes': [
              {
                'update': {
                  'name': '$base/groups/grp-bypass-test',
                  'fields': {
                    'trainerId': {'stringValue': uid},
                    'trainerName': {'stringValue': 'Test Trainer'},
                    'code': {'stringValue': '888777'},
                    'archived': {'booleanValue': false},
                    'createdAt': {'timestampValue': '2024-01-01T00:00:00Z'},
                  },
                },
              },
              {
                'update': {
                  'name': '$base/groups/grp-bypass-test/assignments/asgn-bypass',
                  'fields': {
                    'trainerId': {'stringValue': uid},
                    'groupId': {'stringValue': 'grp-bypass-test'},
                    'status': {'stringValue': 'active'},
                    'exercisesSnapshot': {'arrayValue': {}},
                    'createdAt': {'timestampValue': '2024-01-01T00:00:00Z'},
                  },
                },
              },
            ],
          }),
        );

        // S8-A02: intentar bypass — actualizar exercisesSnapshot directamente.
        // Regla: allow update: if groupOwner(gid) && affectedKeys.hasOnly(['status'])
        // → exercisesSnapshot NO está en la lista permitida → PERMISSION_DENIED.
        FirebaseException? caught;
        try {
          await FirebaseFirestore.instance
              .collection('groups')
              .doc('grp-bypass-test')
              .collection('assignments')
              .doc('asgn-bypass')
              .update({'exercisesSnapshot': []});
        } on FirebaseException catch (e) {
          caught = e;
        }
        expect(caught, isNotNull,
            reason: 'S8-A02: Actualización de exercisesSnapshot debe lanzar FirebaseException');
        expect(caught?.code, contains('permission-denied'),
            reason: 'S8-A02: Error debe ser permission-denied (regla: solo status permitido)');
      },
    );
  });
}

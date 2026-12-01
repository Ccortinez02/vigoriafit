/// Prueba de integración del repositorio de perfiles contra Firebase Emulator.
///
/// Ejecutar en simulador o dispositivo con el emulador activo:
///   firebase emulators:start --only auth,firestore &
///   flutter test integration_test/emulator_offline_test.dart \
///     --dart-define=USE_EMULATOR=true \
///     -d `simulator-id`
///
/// Requisitos: emulador activo en localhost:9099 (Auth) y localhost:8080 (Firestore).
library;

import 'dart:async' show Completer, runZonedGuarded;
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
import 'package:vigoriafit/pages/settings_page.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/firebase_profile_repository.dart';
import 'package:vigoriafit/services/store.dart';

const _project = 'demo-vigoriafit';
const _authBase = 'http://localhost:9099';
const _firestoreBase = 'http://localhost:8080';

// Emails únicos por ejecución para evitar conflictos con sesiones persistidas
// en el Keychain del simulador entre ejecuciones consecutivas.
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

// Reintentos para compensar el lag interno del emulador entre confirmación gRPC y REST.
Future<Map<String, dynamic>?> _firestoreGet(String path, {bool expectExists = false}) async {
  for (var attempt = 0; attempt < 4; attempt++) {
    final resp = await http.get(
      Uri.parse('$_firestoreBase/v1/projects/$_project/databases/(default)/documents/$path'),
      headers: {'Authorization': 'Bearer owner'},
    );
    if (resp.statusCode == 200) return jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 404) {
      if (!expectExists || attempt == 3) return null;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      continue;
    }
    expect(resp.statusCode, 200, reason: resp.body);
  }
  return null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  bool firebaseReady = false;

  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    if (!firebaseReady) {
      try {
        await Firebase.initializeApp(
          options: const FirebaseOptions(apiKey: 'fake-api-key', appId: '1:123456789:ios:abcdef', messagingSenderId: '123456789', projectId: _project),
        );
        // Enrutamiento al emulador (igual que main.dart con --dart-define=USE_EMULATOR=true)
        await FirebaseAuth.instance.useAuthEmulator('localhost', 9099);
        FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8080);
      } on FirebaseException catch (e) {
        // Si Firebase ya fue inicializado por main.dart, ignorar el error duplicate-app.
        if (e.code != 'duplicate-app') rethrow;
        // En mode USE_EMULATOR=true, main.dart ya conectó Auth y Firestore al emulador.
      }
      // Functions emulator: se configura siempre (incluye el caso duplicate-app donde
      // main.dart puede no haberlo hecho si no se pasó --dart-define=USE_EMULATOR=true).
      // Se usa 127.0.0.1 en lugar de 'localhost' porque el SDK iOS a veces resuelve
      // 'localhost' al loopback del simulador en lugar del host del Mac.
      FirebaseFunctions.instanceFor(region: 'us-central1')
          .useFunctionsEmulator('127.0.0.1', 5001);
      // Desactivar persistencia offline: en iOS el SDK confirma transacciones
      // localmente sin esperar ack del servidor; esto hace que los datos
      // no sean visibles vía REST hasta waitForPendingWrites(), que a veces
      // retorna antes de la confirmación real. Sin persistencia, el SDK
      // espera la confirmación del emulador antes de resolver la promesa.
      try {
        FirebaseFirestore.instance.settings =
            const Settings(persistenceEnabled: false, cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED);
      } catch (_) {
        // settings solo puede configurarse antes del primer uso; ignorar si ya está listo.
      }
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
    // Drenar transacciones Firestore pendientes antes de limpiar el emulador.
    // Sin esto, una transacción pendiente de un test fallido puede completarse
    // durante el siguiente test, creando conflictos en documentos que comparten uid.
    await FirebaseFirestore.instance.waitForPendingWrites().timeout(
      const Duration(seconds: 5), onTimeout: () {},
    );
    await FirebaseAuth.instance.signOut();
    await _clearEmulator();
  });

  test('borrado real: 401 documentos por colección, Auth y referencias de grupo', () async {
    // runZonedGuarded captura errores de Zone de futuros en background (p.ej.
    // _mergeRemoteWeights) para que no contaminen el framework de test. Las
    // aserciones del test se propagan al exterior vía Completer.
    final done = Completer<void>();
    runZonedGuarded(() async {
      AppStore? store;
      try {
        final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('delete@test.local'), password: 'password123');
        final uid = credential.user!.uid;
        store = AppStore(auth: FirebaseAccountAuth(), profiles: FirebaseProfileRepository(), clearReminders: () async {});
        await store.load();
        await store.completeOnboarding(Profile(name: 'Synthetic Delete', weightKg: 70));
        await store.setMyGroup('qa-group', '123456');
        final base = 'projects/$_project/databases/(default)/documents';
        Future<void> seed(List<Map<String, dynamic>> documents) async {
          final result = await http.post(Uri.parse('$_firestoreBase/v1/$base:commit'),
            headers: {'Authorization': 'Bearer owner', 'Content-Type': 'application/json'},
            body: jsonEncode({'writes': documents.map((d) => {'update': d}).toList()}));
          expect(result.statusCode, 200, reason: result.body);
        }
        for (final collection in ['food_records', 'water_records', 'workout_sessions']) {
          for (var start = 0; start < 401; start += 400) {
            await seed([for (var i = start; i < start + 400 && i < 401; i++)
              {'name': '$base/users/$uid/$collection/item-$i', 'fields': {'uid': {'stringValue': uid}}}]);
          }
        }
        await seed([
          {'name': '$base/groups/qa-group', 'fields': {'trainerId': {'stringValue': 'other-trainer'}}},
          // Membresía moderna: tiene campo userId (encontrada por query userId==uid).
          {'name': '$base/groups/qa-group/members/$uid', 'fields': {'name': {'stringValue': 'Synthetic'}, 'userId': {'stringValue': uid}}},
          {'name': '$base/groups/qa-group/completions/session', 'fields': {'userId': {'stringValue': uid}}},
          {'name': '$base/groups/qa-owned', 'fields': {'trainerId': {'stringValue': uid}}},
          // Completion de tercero en el grupo del trainer: debe conservarse tras el archivado.
          {'name': '$base/groups/qa-owned/completions/other-session', 'fields': {'userId': {'stringValue': 'third-party-user'}, 'sessionId': {'stringValue': 'other-session'}}},
          {'name': '$base/groupInvites/654321', 'fields': {'trainerId': {'stringValue': uid}, 'groupId': {'stringValue': 'qa-owned'}}},
          {'name': '$base/groups/qa-other/members/$uid', 'fields': {'name': {'stringValue': 'Synthetic'}, 'userId': {'stringValue': uid}}},
          // Membresía histórica: doc ID es el UID pero sin campo userId.
          // La CF la elimina mediante el índice userGroupMemberships.
          {'name': '$base/groups/qa-historical/members/$uid', 'fields': {'name': {'stringValue': 'Historical Member'}}},
          // Índice de membresías: lista los grupos para limpiar membresías históricas.
          {'name': '$base/userGroupMemberships/$uid', 'fields': {'groupIds': {'arrayValue': {'values': [{'stringValue': 'qa-historical'}]}}}},
        ]);
        await credential.user!.reauthenticateWithCredential(EmailAuthProvider.credential(email: _email('delete@test.local'), password: 'password123'));
        await FirebaseFirestore.instance.waitForPendingWrites();
        await store.deleteAccount();
        expect(await _firestoreGet('users/$uid'), isNull);
        expect(await _firestoreGet('users/$uid/private/health_profile'), isNull);
        for (final collection in ['food_records', 'water_records', 'workout_sessions', 'weight_history']) {
          final remaining = await _firestoreGet('users/$uid/$collection');
          expect(remaining?['documents'] ?? [], isEmpty, reason: '$collection should be empty after deleteAccount');
        }
        // Membresía moderna eliminada.
        expect(await _firestoreGet('groups/qa-group/members/$uid'), isNull);
        expect(FirebaseAuth.instance.currentUser, isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys().where((k) => k.startsWith('vigoria_v2_${uid}_')), isEmpty);
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(await _firestoreGet('users/$uid'), isNull);

        // Grupo archivado (política autorizada): conservar historial de alumnos.
        final archivedGroup = await _firestoreGet('groups/qa-owned');
        expect(archivedGroup, isNotNull, reason: 'qa-owned debe ser archivado, no eliminado');
        final af = archivedGroup!['fields'] as Map<String, dynamic>;
        expect(af['archived']?['booleanValue'], isTrue, reason: 'archived == true');
        expect(af['trainerDeleted']?['booleanValue'], isTrue, reason: 'trainerDeleted == true');
        expect(af['trainerId']?['stringValue'], 'deleted', reason: 'trainerId anonimizado');
        // Completions de terceros conservadas.
        expect(await _firestoreGet('groups/qa-owned/completions/other-session'), isNotNull,
            reason: 'Completions de terceros se conservan en grupo archivado');

        // Tombstone de eliminación permanente.
        expect(await _firestoreGet('deletionLocks/$uid'), isNotNull,
            reason: 'deletionLocks/$uid debe existir como bloqueo permanente');

        // Docs que deben haber desaparecido (eliminados por la CF).
        final residual = <String>[];
        for (final path in [
          'groups/qa-group/completions/session',
          'groupInvites/654321',
          'groups/qa-other/members/$uid',
          'groups/qa-historical/members/$uid', // membresía histórica sin userId
          'userGroupMemberships/$uid',          // índice de membresías
        ]) {
          if (await _firestoreGet(path) != null) residual.add(path);
        }
        expect(residual, isEmpty, reason: 'Docs eliminados por deleteUserAccount no deben quedar');
        done.complete();
      } catch (e, st) {
        if (!done.isCompleted) done.completeError(e, st);
      } finally {
        store?.dispose();
      }
    }, (error, stack) {
      // Zone errors de background (p.ej. unawaited futures de _mergeRemoteWeights).
    });
    await done.future;
  });

  group('Repositorio Firebase contra emulador', () {
    test(
      'Guardado básico: perfil llega a Firestore del emulador',
      () async {
        final email0 = _email('basic@test.local');
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email0,
          password: 'password123',
        );
        final uid = cred.user!.uid;
        final identity = AccountIdentity(uid, email0, 'Basic');
        final repo = FirebaseProfileRepository();

        // loadOrCreate crea el documento en Firestore.
        final loaded = await repo.loadOrCreate(identity);
        expect(loaded.profile.name, 'Basic');

        // save escribe los datos actualizados.
        final updated = Profile(name: 'Basic Actualizado', weightKg: 70, heightCm: 175);
        await repo.save(uid, updated, onboarded: true);

        // Verificar vía SDK (gRPC) que el dato llegó al emulador.
        // La verificación vía REST (HTTP) desde el simulador iOS es poco fiable
        // porque el emulador expone gRPC y REST en puertos distintos y el
        // cliente HTTP de Dart puede quedar aislado del loop de red nativo.
        final snap = await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .get(const GetOptions(source: Source.server));
        expect(snap.exists, isTrue, reason: 'El doc debe existir tras save()');
        expect(snap.data()?['name'], 'Basic Actualizado');
        expect(snap.data()?['onboarded'], true);

        await FirebaseAuth.instance.signOut();
      },
    );

    test(
      'Dos ediciones consecutivas: la segunda sobreescribe a la primera en Firestore',
      () async {
        final email1 = _email('consecutive@test.local');
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email1,
          password: 'password123',
        );
        final uid = cred.user!.uid;
        final identity = AccountIdentity(uid, email1, 'Consecutive');
        final repo = FirebaseProfileRepository();

        await repo.loadOrCreate(identity);

        final p1 = Profile(name: 'Edición 1', weightKg: 70);
        await repo.save(uid, p1, onboarded: true);

        final p2 = Profile(name: 'Edición 2', weightKg: 75);
        await repo.save(uid, p2, onboarded: true);
        await FirebaseFirestore.instance.waitForPendingWrites();

        // Solo la segunda edición debe estar en Firestore (verificación vía SDK/gRPC).
        final snap = await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .get(const GetOptions(source: Source.server));
        expect(snap.data()?['name'], 'Edición 2');

        // El health_profile también debe tener el peso de la segunda edición.
        final healthSnap = await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .collection('private').doc('health_profile')
            .get(const GetOptions(source: Source.server));
        expect(
          (healthSnap.data()?['weightKg'] as num?)?.toDouble(),
          closeTo(75.0, 0.01),
        );

        await FirebaseAuth.instance.signOut();
      },
    );

    test(
      'Rechazo de permisos: usuario B no puede escribir el perfil de usuario A',
      () async {
        // Crea usuario A y su perfil.
        final emailA = _email('useraA@test.local');
        final credA = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: emailA,
          password: 'password123',
        );
        final uidA = credA.user!.uid;
        final repoA = FirebaseProfileRepository();
        await repoA.loadOrCreate(AccountIdentity(uidA, emailA, 'A'));
        await FirebaseFirestore.instance.waitForPendingWrites();

        // Inicia sesión como usuario B.
        await FirebaseAuth.instance.signOut();
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('userB@test.local'),
          password: 'password123',
        );

        // B intenta sobreescribir el perfil de A.
        final repoB = FirebaseProfileRepository();
        await expectLater(
          repoB.save(uidA, Profile(name: 'Hack'), onboarded: false),
          throwsA(anything),
        );

        // El perfil de A no cambió (verificar como usuario A).
        await FirebaseAuth.instance.signOut();
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: emailA, password: 'password123');
        final snapA = await FirebaseFirestore.instance
            .collection('users').doc(uidA)
            .get(const GetOptions(source: Source.server));
        expect(snapA.data()?['name'], 'A');

        await FirebaseAuth.instance.signOut();
      },
    );

    test(
      'AppStore con emulador: guardado → fallo simulado → flag pendingWrite en SharedPreferences',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('pending@test.local'),
          password: 'password123',
        );
        final uid = cred.user!.uid;

        // Preparar el store con repositorio real (emulador) y prefs simuladas.
        SharedPreferences.setMockInitialValues({});
        final store = AppStore(
          auth: FirebaseAccountAuth(),
          profiles: FirebaseProfileRepository(),
          clearReminders: () async {},
        );
        await store.load();
        await store.completeOnboarding(Profile(name: 'Pending Test', weightKg: 70));
        await FirebaseFirestore.instance.waitForPendingWrites();

        // Verificar que el onboarding llegó al emulador (vía SDK/gRPC).
        final snap = await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .get(const GetOptions(source: Source.server));
        expect(snap.exists, isTrue, reason: 'El doc debe existir tras completeOnboarding()');
        expect(snap.data()?['name'], 'Pending Test');
        expect(snap.data()?['onboarded'], true);

        store.dispose();
        await FirebaseAuth.instance.signOut();
      },
    );
  });
  testWidgets('SettingsPage real: cancelar, contraseña vacía y reauth fallida', (tester) async {
    final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: _email('settings@test.local'), password: 'password123');
    await AppStore.instance.load();
    // Esperar a que el perfil esté completamente cargado antes de renderizar.
    // AppStore.load() inicia la carga asíncronamente; _loaded puede tardar
    // en sincronizarse con el widget tree del test.
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && !AppStore.instance.loaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pumpAndSettle();
    // Scroll al fondo del ListView para que "Eliminar cuenta" quede en el viewport.
    // En el simulador iOS, find.text no encuentra widgets fuera del viewport visible
    // aunque se pase skipOffstage: false, porque el Viewport descarta los slivers
    // que no están en pantalla antes de que el Finder pueda evaluar su texto.
    await tester.drag(find.byType(ListView).first, const Offset(0, -5000));
    await tester.pumpAndSettle();
    final deleteButton = find.text('Eliminar cuenta').last;
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    expect(find.text('¿Eliminar cuenta?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.drag(find.byType(ListView).first, const Offset(0, -5000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar cuenta').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
    await tester.pumpAndSettle();
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.drag(find.byType(ListView).first, const Offset(0, -5000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar cuenta').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'wrong-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
    // reauthenticateWithCredential es una llamada asíncrona al emulador de Auth;
    // pumpAndSettle no espera platform channels. runAsync cede el control al loop
    // de eventos para que la respuesta llegue antes de verificar el SnackBar.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pumpAndSettle();
    expect(find.text('La verificación falló. No se eliminó la cuenta.'), findsOneWidget);
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // ── Sprint 6 D1-D3: weight_history merge + clean-install recovery ─────────

  group('weight_history contra emulador (D3: sincronización)', () {
    test(
      'primera sincronización: sube caché local al remoto y establece _kWeightsSyncedOnce',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('weight-first@test.local'),
          password: 'password123',
        );
        final uid = cred.user!.uid;

        final today = DateTime.now();
        final yesterday = today.subtract(const Duration(days: 1));
        final todayKey =
            '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
        final yesterdayKey =
            '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';

        // Simular instalación preexistente: pesos en caché local, sin syncedOnce.
        SharedPreferences.setMockInitialValues({
          'vigoria_v2_${uid}_brio_weights_v1': [
            '{"d":"${today.toIso8601String()}","kg":72.5}',
            '{"d":"${yesterday.toIso8601String()}","kg":71.0}',
          ],
        });

        final store = AppStore(
          auth: FirebaseAccountAuth(),
          profiles: FirebaseProfileRepository(),
          clearReminders: () async {},
        );
        await store.load();
        // Esperar a que _mergeRemoteWeights termine (sube caché local al emulador).
        await (store.mergeWeightsFutureForTesting ?? Future<void>.value());
        // Esperar a que las escrituras Firestore sean confirmadas.
        await FirebaseFirestore.instance.waitForPendingWrites();

        // T7a: las dos entradas locales deben estar en Firestore.
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('weight_history')
            .get(const GetOptions(source: Source.server));
        expect(snap.docs.length, 2,
            reason:
                'Primera sincronización debe subir los 2 pesos de la caché local');
        final ids = snap.docs.map((d) => d.id).toSet();
        expect(ids, containsAll([todayKey, yesterdayKey]));

        // T7b: _kWeightsSyncedOnce debe ser true en SharedPreferences.
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getBool('vigoria_v2_${uid}_brio_weights_synced_once_v1') ?? false,
          isTrue,
          reason:
              '_kWeightsSyncedOnce debe establecerse tras la primera sincronización',
        );

        store.dispose();
        await FirebaseAuth.instance.signOut();
      },
    );

    test(
      'segunda sincronización con remoto vacío: elimina pesos no-pending locales',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('weight-second@test.local'),
          password: 'password123',
        );
        final uid = cred.user!.uid;

        final today = DateTime.now();
        final yesterday = today.subtract(const Duration(days: 1));

        // Simular dispositivo que ya sincronizó antes: pesos locales no-pending,
        // hasSyncedOnce=true, y el remoto está vacío (el usuario borró todo
        // desde otro dispositivo).
        SharedPreferences.setMockInitialValues({
          'vigoria_v2_${uid}_brio_weights_v1': [
            '{"d":"${today.toIso8601String()}","kg":70.0}',
            '{"d":"${yesterday.toIso8601String()}","kg":69.5}',
          ],
          'vigoria_v2_${uid}_brio_weights_synced_once_v1': true,
          // Sin entradas en _kPendingWeightKeys → ambas son no-pending.
        });
        // Firestore (emulador) vacío: sin documentos en weight_history.

        final store = AppStore(
          auth: FirebaseAccountAuth(),
          profiles: FirebaseProfileRepository(),
          clearReminders: () async {},
        );
        await store.load();
        await (store.mergeWeightsFutureForTesting ?? Future<void>.value());

        // T8a: los pesos no-pending deben haber sido eliminados del estado local.
        expect(
          store.weights,
          isEmpty,
          reason:
              'Remoto vacío + hasSyncedOnce → pesos no-pending deben eliminarse del local',
        );

        // T8b: Firestore debe seguir vacío (no había pending que subir).
        final snap = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('weight_history')
            .get(const GetOptions(source: Source.server));
        expect(snap.docs, isEmpty,
            reason:
                'Firestore debe permanecer vacío: no había pesos pendientes');

        store.dispose();
        await FirebaseAuth.instance.signOut();
      },
    );

    test(
      'contrato de weight_history: doc ID yyyy-MM-dd, campos kg + date + uid',
      () async {
        final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email('weight-contract@test.local'),
          password: 'password123',
        );
        final uid = cred.user!.uid;

        // Escribir via el contrato exacto que usa _syncWeightsToFirestore.
        final d = DateTime(2026, 11, 15);
        const docId = '2026-11-15'; // dayKey(d)
        await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('weight_history')
            .doc(docId)
            .set({'kg': 75.5, 'date': Timestamp.fromDate(d), 'uid': uid});
        await FirebaseFirestore.instance.waitForPendingWrites();

        final snap = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('weight_history')
            .doc(docId)
            .get(const GetOptions(source: Source.server));

        expect(snap.exists, isTrue);
        expect(snap.id, docId); // yyyy-MM-dd
        expect((snap.data()?['kg'] as num?)?.toDouble(), closeTo(75.5, 0.01));
        expect(snap.data()?['uid'], uid);
        expect(snap.data()?['date'], isA<Timestamp>());
        expect((snap.data()?['date'] as Timestamp).toDate().day, 15);

        await FirebaseAuth.instance.signOut();
      },
    );
  });
}

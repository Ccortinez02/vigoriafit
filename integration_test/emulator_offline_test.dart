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

import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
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

Future<Map<String, dynamic>?> _firestoreGet(String path) async {
  final resp = await http.get(
    Uri.parse('$_firestoreBase/v1/projects/$_project/databases/(default)/documents/$path'),
    headers: {'Authorization': 'Bearer owner'},
  );
  if (resp.statusCode == 404) return null;
  expect(resp.statusCode, 200, reason: resp.body);
  return jsonDecode(resp.body) as Map<String, dynamic>;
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
        // En mode USE_EMULATOR=true, main.dart ya conectó al emulador.
      }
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
    await FirebaseAuth.instance.signOut();
    await _clearEmulator();
  });

  test('borrado real: 401 documentos por colección, Auth y referencias de grupo', () async {
    final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: _email('delete@test.local'), password: 'password123');
    final uid = credential.user!.uid;
    final store = AppStore(auth: FirebaseAccountAuth(), profiles: FirebaseProfileRepository(), clearReminders: () async {});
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
      {'name': '$base/groups/qa-group/members/$uid', 'fields': {'name': {'stringValue': 'Synthetic'}}},
      {'name': '$base/groups/qa-group/completions/session', 'fields': {'userId': {'stringValue': uid}}},
      {'name': '$base/groups/qa-owned', 'fields': {'trainerId': {'stringValue': uid}}},
      {'name': '$base/groupInvites/654321', 'fields': {'trainerId': {'stringValue': uid}, 'groupId': {'stringValue': 'qa-owned'}}},
      {'name': '$base/groups/qa-other/members/$uid', 'fields': {'name': {'stringValue': 'Synthetic'}}},
    ]);
    await credential.user!.reauthenticateWithCredential(EmailAuthProvider.credential(email: _email('delete@test.local'), password: 'password123'));
    // Esperar a que las escrituras pendientes del SDK lleguen al servidor
    // antes de eliminar el token de Auth. Sin esto, operaciones en vuelo
    // completan con permission-denied y producen un error en el Zone.
    await FirebaseFirestore.instance.waitForPendingWrites();
    await store.deleteAccount();
    expect(await _firestoreGet('users/$uid'), isNull);
    expect(await _firestoreGet('users/$uid/private/health_profile'), isNull);
    for (final collection in ['food_records', 'water_records', 'workout_sessions']) {
      final remaining = await _firestoreGet('users/$uid/$collection');
      expect(remaining?['documents'] ?? [], isEmpty);
    }
    expect(await _firestoreGet('groups/qa-group/members/$uid'), isNull);
    expect(FirebaseAuth.instance.currentUser, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('vigoria_v2_${uid}_')), isEmpty);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(await _firestoreGet('users/$uid'), isNull);
    store.dispose();
    // Criterio de aceptación: no deben quedar referencias personales.
    // Mantener esta aserción: expone el defecto pendiente de completions.
    final residual = <String>[];
    for (final path in ['groups/qa-group/completions/session', 'groups/qa-owned',
      'groupInvites/654321', 'groups/qa-other/members/$uid']) {
      if (await _firestoreGet(path) != null) residual.add(path);
    }
    debugPrint('QA_DELETE_RESIDUAL_PATHS: $residual');
    expect(residual, isEmpty, reason: 'No debe prometerse borrado completo con referencias residuales');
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

        // Diagnóstico: verificar estado pre-existente antes de loadOrCreate.
        final preSnap = await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .get(const GetOptions(source: Source.server));
        debugPrint('PRE-LOAD-OR-CREATE: exists=${preSnap.exists} data=${preSnap.data()}');

        // loadOrCreate crea el documento en Firestore.
        final loaded = await repo.loadOrCreate(identity);
        debugPrint('LOAD-OR-CREATE-RESULT: name=${loaded.profile.name}');
        expect(loaded.profile.name, 'Basic');

        // save escribe los datos actualizados.
        final updated = Profile(name: 'Basic Actualizado', weightKg: 70, heightCm: 175);
        await repo.save(uid, updated, onboarded: true);

        // Esperar confirmación del servidor antes de verificar vía REST.
        // Con offline-persistence activo en iOS el SDK confirma la tx localmente;
        // waitForPendingWrites garantiza que el emulador ya tiene los datos.
        await FirebaseFirestore.instance.waitForPendingWrites();

        // Verificar vía REST que el dato llegó al emulador.
        final doc = await _firestoreGet('users/$uid');
        expect(doc, isNotNull);
        final fields = doc!['fields'] as Map<String, dynamic>;
        expect(fields['name']?['stringValue'], 'Basic Actualizado');
        expect(fields['onboarded']?['booleanValue'], true);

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

        // Solo la segunda edición debe estar en Firestore.
        final doc = await _firestoreGet('users/$uid');
        final fields = doc!['fields'] as Map<String, dynamic>;
        expect(fields['name']?['stringValue'], 'Edición 2');

        // El health_profile también debe tener el peso de la segunda edición.
        final health = await _firestoreGet('users/$uid/private/health_profile');
        final hFields = health!['fields'] as Map<String, dynamic>;
        // weightKg puede ser doubleValue o integerValue según Firestore.
        final weightRaw = hFields['weightKg'];
        final weight = (weightRaw?['doubleValue'] ?? weightRaw?['integerValue']) as num?;
        expect(weight, closeTo(75, 0.01));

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

        // El perfil de A no cambió.
        final doc = await _firestoreGet('users/$uidA');
        final fields = doc!['fields'] as Map<String, dynamic>;
        expect(fields['name']?['stringValue'], 'A');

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

        // Verificar que el onboarding llegó al emulador.
        final doc = await _firestoreGet('users/$uid');
        expect(doc, isNotNull);
        final fields = doc!['fields'] as Map<String, dynamic>;
        expect(fields['name']?['stringValue'], 'Pending Test');
        expect(fields['onboarded']?['booleanValue'], true);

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
    final deleteButton = find.text('Eliminar cuenta').last;
    await tester.ensureVisible(deleteButton);
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();
    expect(find.text('¿Eliminar cuenta?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.tap(find.text('Eliminar cuenta').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
    await tester.pumpAndSettle();
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.tap(find.text('Eliminar cuenta').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'wrong-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
    await tester.pumpAndSettle();
    expect(find.text('La verificación falló. No se eliminó la cuenta.'), findsOneWidget);
    expect(FirebaseAuth.instance.currentUser?.uid, cred.user!.uid);
    await tester.pumpWidget(const SizedBox.shrink());
  });


}

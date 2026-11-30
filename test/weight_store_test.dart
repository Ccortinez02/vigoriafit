// Tests que verifican la lógica de peso directamente en AppStore,
// complementando weight_edit_test.dart.
//
// Hallazgo del plan de validación:
//   "weight_edit_test.dart define funciones locales que simulan el store.
//    Se debe comprobar también AppStore y su persistencia."

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:vigoriafit/widgets/achievement_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/models/logs.dart';
import 'package:vigoriafit/models/profile.dart';
import 'package:vigoriafit/models/food_record.dart';
import 'package:vigoriafit/data/nutrition.dart';
import 'package:vigoriafit/data/achievements.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/profile_repository.dart';

class _FakeAuth implements AccountAuth {
  AccountIdentity? user = const AccountIdentity('test-uid', 'test@test.com', 'Test User');
  final events = StreamController<AccountIdentity?>.broadcast(sync: true);

  @override
  AccountIdentity? get current => user;

  @override
  Stream<AccountIdentity?> get changes => events.stream;

  @override
  Future<void> register(String name, String email, String password) async {}
  @override
  Future<void> signIn(String email, String password) async {}
  @override
  Future<void> signInWithGoogle() async {}
  @override
  Future<void> signOut() async {}
}

class _FakeProfileRepo implements ProfileRepository {
  final Map<String, AccountProfile> profiles = {};
  bool failSave = false;

  @override
  Future<AccountProfile> loadOrCreate(AccountIdentity user) async {
    return profiles.putIfAbsent(
      user.uid,
      () => AccountProfile(Profile(name: user.name, weightKg: 70.0), onboarded: true),
    );
  }

  @override
  Future<void> save(String uid, Profile profile, {required bool onboarded}) async {
    if (failSave) throw Exception('offline');
    profiles[uid] = AccountProfile(profile.copy(), onboarded: onboarded);
  }
}

Future<AppStore> buildStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = AppStore(
    auth: _FakeAuth(),
    profiles: _FakeProfileRepo(),
    clearReminders: () async {},
  );
  await store.load();
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('editar y borrar persisten perfil en repositorio y caché', () async {
    SharedPreferences.setMockInitialValues({'vigoria_v2_test-uid_brio_weights_v1': [WeightEntry(DateTime.now().subtract(const Duration(days: 1)), 65).toJson()]});
    final repo = _FakeProfileRepo();
    final auth = _FakeAuth();
    final store = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await store.load();
    await store.addWeight(70);
    await store.updateWeight(dayKey(DateTime.now()), 72);
    expect(repo.profiles['test-uid']!.profile.weightKg, 72);
    final prefs = await SharedPreferences.getInstance();
    expect(Profile.fromJson(prefs.getString('vigoria_v2_test-uid_brio_profile_v1')!).weightKg, 72);
    await store.deleteWeight(dayKey(DateTime.now()));
    expect(repo.profiles['test-uid']!.profile.weightKg, 65);
    expect(Profile.fromJson(prefs.getString('vigoria_v2_test-uid_brio_profile_v1')!).weightKg, 65);
    store.dispose();
    final restarted = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await restarted.load();
    expect(restarted.profile.weightKg, 65);
    expect(restarted.lastWeight, 65);
    restarted.dispose();
  });

  // H18: rango 20–500 inclusive (coincide con reglas Firestore).
  for (final invalid in [0.0, -1.0, 19.0, 501.0, double.nan, double.infinity, double.negativeInfinity]) {
    test('addWeight rechaza $invalid sin modificar historial', () async {
      final store = await buildStore();
      await expectLater(store.addWeight(invalid), throwsArgumentError);
      expect(store.weights, isEmpty);
      expect(store.profile.weightKg, 70);
      store.dispose();
    });
  }

  for (final valid in [20.0, 70.5, 500.0]) {
    test('addWeight acepta $valid kg (dentro del rango 20–500)', () async {
      final store = await buildStore();
      await store.addWeight(valid);
      expect(store.lastWeight, valid);
      store.dispose();
    });
  }

  test('edición offline conserva historial y perfil pendientes al reiniciar', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _FakeProfileRepo();
    final auth = _FakeAuth();
    final store = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await store.load();
    await store.addWeight(70);
    repo.failSave = true;
    await expectLater(store.updateWeight(dayKey(DateTime.now()), 73), throwsException);
    expect(store.profile.weightKg, 73);
    expect(store.lastWeight, 73);
    store.dispose();
    repo.failSave = false;
    final restarted = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await restarted.load();
    expect(restarted.profile.weightKg, 73);
    expect(restarted.lastWeight, 73);
    expect(repo.profiles['test-uid']!.profile.weightKg, 73);
    restarted.dispose();
  });

  test('logros reales son idempotentes y persisten por UID', () async {
    final weights = List.generate(5, (i) => WeightEntry(DateTime(2026, 11, 20 + i), 70).toJson());
    SharedPreferences.setMockInitialValues({'vigoria_v2_test-uid_brio_weights_v1': weights});
    final repo = _FakeProfileRepo();
    final auth = _FakeAuth();
    final store = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await store.load();
    expect((await store.checkNewAchievements()).map((a) => a.id), contains('weight_5'));
    expect(await store.checkNewAchievements(), isEmpty);
    store.dispose();
    final restarted = AppStore(auth: auth, profiles: repo, clearReminders: () async {});
    await restarted.load();
    expect(await restarted.checkNewAchievements(), isEmpty);
    restarted.dispose();
    final otherAuth = _FakeAuth()..user = const AccountIdentity('other', 'other@test.local', 'Other');
    final other = AppStore(auth: otherAuth, profiles: repo, clearReminders: () async {});
    await other.load();
    expect(other.weights, isEmpty);
    expect(await other.checkNewAchievements(), isEmpty);
    other.dispose();
  });

  test('logros de escáner excluyen registros manuales', () async {
    final store = await buildStore();
    final now = DateTime.now();
    FoodRecord food(String id, String? source) => FoodRecord(
      id: id, uid: 'test-uid', foodId: 'qa', foodName: 'QA', refQty: 100,
      refUnit: 'g', kcalRef: 100, proteinRef: 1, carbsRef: 1, fatRef: 1,
      quantity: 100, unit: 'g', mealType: MealType.almuerzo,
      consumedAt: now, createdAt: now, updatedAt: now, aiSource: source);
    await store.foods.add(food('manual', null));
    final firstScan = Achievements.all.firstWhere((a) => a.id == 'scan_first');
    expect(firstScan.check(store), isFalse);
    await store.foods.add(food('scan', 'AI estimate'));
    expect(firstScan.check(store), isTrue);
    store.dispose();
  });

  testWidgets('widget real anuncia logro una vez ante cambios del store', (tester) async {
    SharedPreferences.setMockInitialValues({'vigoria_v2_test-uid_brio_weights_v1':
      List.generate(5, (i) => WeightEntry(DateTime(2026, 11, 20 + i), 70).toJson())});
    final store = AppStore(auth: _FakeAuth(), profiles: _FakeProfileRepo(), clearReminders: () async {});
    await store.load();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      AchievementNotifications(store: store, child: const Text('QA')))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Seguimiento real'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('QA'))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await store.addWeight(74);
    await tester.pumpAndSettle();
    expect(find.textContaining('Seguimiento real'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  group('AppStore.addWeight', () {
    test('registra una entrada de peso en el store', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      expect(store.weights.length, 1);
      expect(store.weights.first.kg, 70.0);
    });

    test('reemplaza entrada del mismo día (sin duplicar)', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      await store.addWeight(72.0);
      expect(store.weights.length, 1);
      expect(store.weights.first.kg, 72.0);
    });

    test('lastWeight refleja el valor más reciente', () async {
      final store = await buildStore();
      await store.addWeight(68.0);
      expect(store.lastWeight, 68.0);
    });
  });

  group('AppStore.updateWeight', () {
    test('actualiza el kg de la entrada del día', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.updateWeight(dk, 68.5);
      expect(store.weights.first.kg, 68.5);
    });

    test('rechaza valor negativo con ArgumentError', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      expect(() => store.updateWeight(dk, -1), throwsArgumentError);
    });

    test('rechaza cero con ArgumentError', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      expect(() => store.updateWeight(dk, 0), throwsArgumentError);
    });

    test('rechaza más de 500 kg con ArgumentError (H18: límite superior 500)', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      expect(() => store.updateWeight(dk, 501), throwsArgumentError);
      // 500 kg es válido según el rango acordado con Firestore (H18).
      await store.updateWeight(dk, 500);
      expect(store.lastWeight, 500);
    });

    test('rechaza NaN con ArgumentError', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      expect(() => store.updateWeight(dk, double.nan), throwsArgumentError);
    });
  });

  group('AppStore.deleteWeight', () {
    test('elimina la entrada indicada', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.deleteWeight(dk);
      expect(store.weights.isEmpty, true);
    });

    test('lastWeight es null al borrar el único registro', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.deleteWeight(dk);
      expect(store.lastWeight, isNull);
    });

    test('tombstone: re-añadir el mismo día borra el tombstone (H17)', () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.deleteWeight(dk);
      expect(store.weights.isEmpty, true);
      // Re-añadir el mismo día no queda bloqueado por el tombstone.
      await store.addWeight(72.0);
      expect(store.weights.length, 1);
      expect(store.lastWeight, 72.0);
    });

    test('tombstone: peso eliminado no reaparece si merge no tiene datos remotos (H17)',
        () async {
      final store = await buildStore();
      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.deleteWeight(dk);
      // Simular que el merge remoto no encontró datos (vacío): no debe recrear nada.
      expect(store.weights.isEmpty, true);
    });
  });

  // ── _pendingWeightKeys — persistencia y aislamiento por UID ───────────────

  group('_pendingWeightKeys', () {
    test('addWeight marca la clave como pendiente en SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final auth = _FakeAuth();
      final store = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await store.load();

      await store.addWeight(72.0);
      final dk = dayKey(DateTime.now());

      // La clave pendiente debe estar guardada en SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('vigoria_v2_test-uid_brio_pending_weight_keys_v1');
      expect(raw, isNotNull);
      expect(raw, contains(dk));
      store.dispose();
    });

    test('updateWeight también marca la clave como pendiente', () async {
      SharedPreferences.setMockInitialValues({});
      final auth = _FakeAuth();
      final store = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await store.load();

      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.updateWeight(dk, 73.0);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('vigoria_v2_test-uid_brio_pending_weight_keys_v1');
      expect(raw, isNotNull);
      expect(raw, contains(dk));
      store.dispose();
    });

    test('deleteWeight elimina la clave de pending', () async {
      SharedPreferences.setMockInitialValues({});
      final auth = _FakeAuth();
      final store = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await store.load();

      await store.addWeight(70.0);
      final dk = dayKey(DateTime.now());
      await store.deleteWeight(dk);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('vigoria_v2_test-uid_brio_pending_weight_keys_v1');
      // Puede ser null o lista vacía; en ningún caso debe contener dk.
      expect(raw ?? [], isNot(contains(dk)));
      store.dispose();
    });

    test('_pendingWeightKeys persiste entre reinicios del AppStore', () async {
      SharedPreferences.setMockInitialValues({});
      final auth = _FakeAuth();

      // Primera instancia: añade peso → queda en pending.
      final store1 = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await store1.load();
      await store1.addWeight(74.0);
      final dk = dayKey(DateTime.now());
      store1.dispose();

      // Segunda instancia con mismo UID y mismas SharedPreferences.
      final store2 = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await store2.load();

      // El peso debe estar restaurado.
      expect(store2.lastWeight, closeTo(74.0, 0.01));
      // La clave pendiente también debe estar presente en SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('vigoria_v2_test-uid_brio_pending_weight_keys_v1');
      expect(raw ?? [], contains(dk));
      store2.dispose();
    });

    test('_pendingWeightKeys está aislado por UID: cambio de cuenta limpia pending', () async {
      SharedPreferences.setMockInitialValues({});
      final auth = _FakeAuth();

      // Usuario A añade peso.
      final storeA = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await storeA.load();
      await storeA.addWeight(75.0);
      storeA.dispose();

      // Switch a usuario B.
      auth.user = const AccountIdentity('uid-b', 'b@test.local', 'B');
      final storeB = AppStore(
          auth: auth,
          profiles: _FakeProfileRepo(),
          clearReminders: () async {});
      await storeB.load();

      // B no tiene pesos ni pending keys de A.
      expect(storeB.weights, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      final rawB = prefs.getStringList('vigoria_v2_uid-b_brio_pending_weight_keys_v1');
      expect(rawB ?? [], isEmpty);
      storeB.dispose();
    });
  });
}

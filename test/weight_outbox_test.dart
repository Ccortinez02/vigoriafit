// Controlled SDK doubles deliberately implement sealed reference types.
// ignore_for_file: subtype_of_sealed_class

import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/profile_repository.dart';
import 'package:vigoriafit/models/profile.dart';
import 'package:vigoriafit/models/logs.dart';

class Auth implements AccountAuth {
  AccountIdentity? user = const AccountIdentity('A', 'a@test.local', 'A');
  final events = StreamController<AccountIdentity?>.broadcast(sync: true);
  @override
  AccountIdentity? get current => user;
  @override
  Stream<AccountIdentity?> get changes => events.stream;
  void switchTo(String uid) {
    user = AccountIdentity(uid, '$uid@test.local', uid);
    events.add(user);
  }

  @override
  Future<void> register(String n, String e, String p) async {}
  @override
  Future<void> signIn(String e, String p) async {}
  @override
  Future<void> signInWithGoogle() async {}
  @override
  Future<void> signOut() async {}
}

class Profiles implements ProfileRepository {
  @override
  Future<AccountProfile> loadOrCreate(AccountIdentity u) async =>
      AccountProfile(Profile(name: u.name, weightKg: 70), onboarded: true);
  @override
  Future<void> save(String uid, Profile p, {required bool onboarded}) async {}
}

class Write {
  final String path;
  final Map<String, dynamic>? data;
  final done = Completer<void>();
  Write(this.path, this.data);
}

class Db extends Fake implements FirebaseFirestore {
  final data = <String, Map<String, dynamic>>{};
  final writes = <Write>[];
  Completer<void>? readGate;
  @override
  CollectionReference<Map<String, dynamic>> collection(String p) =>
      Col(this, p);
  Future<void> write(String p, Map<String, dynamic>? d) async {
    final w = Write(p, d);
    writes.add(w);
    await w.done.future;
    if (d == null) {
      data.remove(p);
    } else {
      data[p] = d;
    }
  }

  Future<QuerySnapshot<Map<String, dynamic>>> read(String p) async {
    final snapshot = Snap([
      for (final e in data.entries)
        if (e.key.startsWith('$p/'))
          Doc(e.key.split('/').last, Map.of(e.value)),
    ]);
    await readGate?.future;
    return snapshot;
  }
}

class Col extends Fake implements CollectionReference<Map<String, dynamic>> {
  final Db db;
  @override
  final String path;
  Col(this.db, this.path);
  @override
  DocumentReference<Map<String, dynamic>> doc([String? p]) =>
      Ref(db, '$path/$p');
  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => this;
  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? o]) =>
      db.read(path);
}

class Ref extends Fake implements DocumentReference<Map<String, dynamic>> {
  final Db db;
  @override
  final String path;
  Ref(this.db, this.path);
  @override
  CollectionReference<Map<String, dynamic>> collection(String p) =>
      Col(db, '$path/$p');
  @override
  Future<void> set(Map<String, dynamic> d, [SetOptions? o]) =>
      db.write(path, d);
  @override
  Future<void> delete() => db.write(path, null);
}

class Snap extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  Snap(this.docs);
}

class Doc extends Fake implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> value;
  Doc(this.id, this.value);
  @override
  Map<String, dynamic> data() => value;
}

String get key => dayKey(DateTime.now());
String path([String uid = 'A', String? k]) =>
    'users/$uid/weight_history/${k ?? key}';
String pref(String suffix, [String uid = 'A']) =>
    'vigoria_v2_${uid}_brio_${suffix}_v1';
Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<AppStore> build(Db db, {Auth? auth}) async {
  final s = AppStore(
    auth: auth ?? Auth(),
    profiles: Profiles(),
    clearReminders: () async {},
    weightFirestore: db,
  );
  await s.load();
  await s.mergeWeightsFutureForTesting;
  await settle();
  return s;
}

Future<List<String>> pending() async =>
    (await SharedPreferences.getInstance()).getStringList(
      pref('pending_weight_keys'),
    ) ??
    [];
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('failed offline deletion is retried after restart', () async {
    final db = Db();
    db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
    var s = await build(db);
    await s.deleteWeight(key);
    await settle();
    expect(db.writes.length, 1);
    db.writes[0].done.completeError(Exception('offline'));
    await settle();
    s.dispose();
    s = await build(db);
    expect(
      db.writes.length,
      2,
      reason: 'Persisted tombstone must issue delete on restart',
    );
    db.writes[1].done.complete();
    await settle();
    expect(db.data, isEmpty);
    s.dispose();
  });
  test(
    'set then delete then re-add preserves remote invocation order',
    () async {
      final db = Db();
      final s = await build(db);
      await s.addWeight(70);
      await settle();
      await s.deleteWeight(key);
      await s.addWeight(72);
      await settle();
      expect(
        db.writes.length,
        1,
        reason: 'Only one operation per remote path may be in flight',
      );
      db.writes[0].done.complete();
      await settle();
      expect(db.writes.last.data?['kg'], 72);
      db.writes.last.done.complete();
      await settle();
      expect(db.data[path()]?['kg'], 72);
      expect(await pending(), isEmpty);
      s.dispose();
    },
  );

  test(
    'old ACK cannot clear newer failed write; restart replays latest value',
    () async {
      final db = Db();
      var s = await build(db);
      await s.addWeight(70);
      await settle();
      await s.updateWeight(key, 72);
      await settle();
      expect(db.writes.length, 1);
      db.writes[0].done.complete();
      await settle();
      expect(await pending(), contains(key));
      expect(db.writes[1].data?['kg'], 72);
      db.writes[1].done.completeError(Exception('denied'));
      await settle();
      expect(await pending(), contains(key));
      s.dispose();
      s = await build(db);
      expect(s.weights.single.kg, 72);
      expect(db.writes.last.data?['kg'], 72);
      db.writes.last.done.complete();
      await settle();
      expect(await pending(), isEmpty);
      expect(db.data[path()]?['kg'], 72);
      s.dispose();
    },
  );
  test(
    'A to B late ACK leaves B pending and never writes A data into B',
    () async {
      final db = Db();
      final auth = Auth();
      final s = await build(db, auth: auth);
      await s.addWeight(70);
      await settle();
      auth.switchTo('B');
      await settle();
      await s.addWeight(80);
      await settle();
      db.writes[0].done.complete();
      await settle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(pref('pending_weight_keys', 'B')),
        contains(key),
      );
      expect(db.writes[1].path, path('B'));
      expect(db.writes[1].data?['uid'], 'B');
      db.writes[1].done.complete();
      await settle();
      s.dispose();
    },
  );
  test(
    'A to B to A invalidates old ACK and sends new value after it',
    () async {
      final db = Db();
      final auth = Auth();
      final s = await build(db, auth: auth);
      await s.addWeight(70);
      await settle();
      auth.switchTo('B');
      await settle();
      auth.switchTo('A');
      await settle();
      await s.updateWeight(key, 72);
      await settle();
      expect(db.writes.length, 1);
      db.writes[0].done.complete();
      await settle();
      expect(await pending(), contains(key));
      expect(db.writes[1].data?['kg'], 72);
      db.writes[1].done.completeError(Exception('denied'));
      await settle();
      expect(await pending(), contains(key));
      s.dispose();
    },
  );
  test(
    'delete in flight followed by recreate cannot erase recreated value',
    () async {
      final db = Db();
      db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
      final s = await build(db);
      await s.deleteWeight(key);
      await settle();
      expect(db.writes[0].data, isNull);
      await s.addWeight(72);
      await settle();
      expect(db.writes.length, 1);
      db.writes[0].done.complete();
      await settle();
      expect(await pending(), contains(key));
      db.writes[1].done.complete();
      await settle();
      expect(db.data[path()]?['kg'], 72);
      s.dispose();
    },
  );
  test(
    'partial migration preserves failed entries and retries after restart',
    () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final oldKey = dayKey(yesterday);
      SharedPreferences.setMockInitialValues({
        pref('weights'): [
          WeightEntry(yesterday, 69).toJson(),
          WeightEntry(DateTime.now(), 70).toJson(),
        ],
      });
      final db = Db();
      var s = await build(db);
      expect(db.writes.length, 2);
      final good = db.writes.firstWhere((w) => w.path.endsWith(oldKey));
      final bad = db.writes.firstWhere((w) => w.path.endsWith(key));
      good.done.complete();
      bad.done.completeError(Exception('denied'));
      await settle();
      expect(await pending(), [key]);
      s.dispose();
      s = await build(db);
      expect(s.weights.length, 2);
      expect(db.writes.length, 3);
      expect(db.writes.last.path, path());
      db.writes.last.done.complete();
      await settle();
      expect(await pending(), isEmpty);
      expect(db.data.length, 2);
      s.dispose();
    },
  );
  test('pending edit wins over old remote document during merge', () async {
    final db = Db();
    db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
    final s = await build(db);
    await s.updateWeight(key, 72);
    await settle();
    db.writes[0].done.completeError(Exception('denied'));
    await settle();
    await s.syncWeightHistory();
    await settle();
    expect(s.weights.single.kg, 72);
    expect(await pending(), contains(key));
    expect(db.writes[1].data?['kg'], 72);
    db.writes[1].done.complete();
    await settle();
    s.dispose();
  });
  test(
    'read started before edit and ACK cannot overwrite confirmed local value',
    () async {
      final db = Db();
      db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
      final s = await build(db);
      db.readGate = Completer<void>();
      final merge = s.syncWeightHistory();
      await settle();
      await s.updateWeight(key, 72);
      await settle();
      db.writes[0].done.complete();
      await settle();
      db.readGate!.complete();
      await merge;
      await settle();
      expect(s.weights.single.kg, 72);
      expect(db.data[path()]?['kg'], 72);
      s.dispose();
    },
  );
  test(
    'cross-install deletion and stale cache do not recreate non-pending day',
    () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final oldKey = dayKey(yesterday);
      final db = Db();
      db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
      db.data[path('A', oldKey)] = {
        'kg': 69.0,
        'date': Timestamp.fromDate(yesterday),
        'uid': 'A',
      };
      final s = await build(db);
      db.data.remove(path('A', oldKey));
      await s.updateWeight(key, 72);
      await settle();
      expect(db.writes.length, 1);
      expect(db.writes.single.path, path());
      db.writes.single.done.complete();
      await settle();
      await s.syncWeightHistory();
      await settle();
      expect(s.weights.length, 1);
      expect(db.data.containsKey(path('A', oldKey)), isFalse);
      s.dispose();
    },
  );
  test(
    'read failure does not block retrying retained delete on reconnect',
    () async {
      final db = Db();
      db.data[path()] = {'kg': 70.0, 'date': Timestamp.now(), 'uid': 'A'};
      final s = await build(db);
      await s.deleteWeight(key);
      await settle();
      db.writes[0].done.completeError(Exception('offline'));
      await settle();
      db.readGate = Completer<void>();
      final retry = s.syncWeightHistory();
      await settle();
      db.readGate!.completeError(Exception('read offline'));
      await retry;
      await settle();
      expect(db.writes.length, 2);
      db.writes[1].done.complete();
      await settle();
      expect(db.data, isEmpty);
      s.dispose();
    },
  );
}

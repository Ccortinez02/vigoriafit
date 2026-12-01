/// Reproducción independiente de Codex (commit dfa6012) — sonda final D3.
///
/// Archivo original: /Users/cristophercortinez/.codex/review-artifacts/
///                   vigoriafit-s6-dfa6012/codex_d3_final_probe_test.dart
/// Harness actualizado al cuerpo exacto post-corrección (arquitectura
/// _writeSeq global + _lastWriteSeq por dayKey). Los 5 tests son los mismos
/// que Codex definió; solo el harness refleja la implementación vigente.
library;

import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

class WeightEntry {
  final DateTime date;
  final double kg;
  WeightEntry(this.date, this.kg);
}

String dayKey(DateTime d) => '2026-11-30';

class Timestamp {
  static DateTime fromDate(DateTime d) => d;
}

class Account {
  String uid = 'A';
}

class Cache {
  Future<void> setStringList(String k, List<String> v) async {}
}

class Db {
  final writes = <Completer<void>>[];
  Db collection(String s) => this;
  Db doc(String s) => this;
  Future<void> set(Map<String, dynamic> d) {
    final c = Completer<void>();
    writes.add(c);
    return c.future;
  }
}

class Harness {
  final _account = Account();
  final _firestore = Db();
  final _deletionStarted = false;
  final _pendingWeightKeys = <String>{};
  int _writeSeq = 0;
  final _lastWriteSeq = <String, int>{};
  final _accountPrefs = Cache();
  static const _kPendingWeightKeys = 'pending';

  void _syncWeightsToFirestore(List<WeightEntry> entries) {
    final uid = _account.uid;
    final db = _firestore;
    if (_deletionStarted) return;
    final col = db.collection('users').doc(uid).collection('weight_history');
    for (final e in entries) {
      final dk = dayKey(e.date);
      final capturedUid = uid;
      _lastWriteSeq.putIfAbsent(dk, () => ++_writeSeq);
      final capturedSeq = _lastWriteSeq[dk]!;
      col.doc(dk).set({
        'kg': e.kg,
        'date': Timestamp.fromDate(e.date),
        'uid': uid,
      }).then((_) async {
        if (_account.uid != capturedUid) return;
        if ((_lastWriteSeq[dk] ?? -1) != capturedSeq) return;
        if (_pendingWeightKeys.remove(dk)) {
          _lastWriteSeq.remove(dk);
          await _accountPrefs.setStringList(
              _kPendingWeightKeys, _pendingWeightKeys.toList());
        }
      }).catchError((_) {});
    }
  }

  void _addPending(String dk) {
    _pendingWeightKeys.add(dk);
    _lastWriteSeq[dk] = ++_writeSeq;
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('D3 failed write retains pending', () async {
    final h = Harness();
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._firestore.writes[0].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'));
  });

  test('D3 earlier ACK must not clear newer same-day write', () async {
    final h = Harness();
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete();
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'),
        reason: '72kg failed after 70kg ACK: newer operation must remain pending');
  });

  test('D3 previous account ACK must not clear current account pending', () async {
    final h = Harness();
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._pendingWeightKeys.clear();
    h._lastWriteSeq.clear();
    h._account.uid = 'B';
    h._addPending('2026-11-30');
    h._firestore.writes[0].complete();
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'));
  });

  test('D3 A-B-A old ACK must not clear new A operation', () async {
    final h = Harness();
    const k = '2026-11-30';
    h._addPending(k);
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    // A→B: limpia sin resetear _writeSeq
    h._pendingWeightKeys.clear();
    h._lastWriteSeq.clear();
    h._account.uid = 'B';
    // B→A: limpia sin resetear _writeSeq
    h._pendingWeightKeys.clear();
    h._lastWriteSeq.clear();
    h._account.uid = 'A';
    h._addPending(k); // seq=2 (writeSeq nunca bajó)
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete();
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains(k),
        reason: 'Old A/version1 must not acknowledge new A/version1');
  });

  test('D3 delete and re-add must not reuse in-flight version', () async {
    final h = Harness();
    const k = '2026-11-30';
    h._addPending(k); // seq=1
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    // delete: quita key y lastWriteSeq pero NO resetea _writeSeq
    h._pendingWeightKeys.remove(k);
    h._lastWriteSeq.remove(k);
    h._addPending(k); // seq=2
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete();
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains(k),
        reason: 'Deleting/recreating a day must invalidate the older ACK');
  });
}

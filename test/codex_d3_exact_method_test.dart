/// Reproducción independiente de Codex para D3 (commit dfa6012 → corregido).
///
/// Extrae el cuerpo exacto de _syncWeightsToFirestore con la arquitectura de
/// identidad única (_writeSeq global + _lastWriteSeq por dayKey) y usa dobles
/// para Firestore, caché y cuenta. Verifica los 5 escenarios adversariales:
/// fallo aislado, ABA, cambio A→B, A→B→A y delete+re-add.
///
/// Ejecutar:
///   flutter test --no-pub test/codex_d3_exact_method_test.dart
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

/// Harness que extrae el cuerpo exacto de _syncWeightsToFirestore.
/// _writeSeq es el contador global que NUNCA se resetea (ni en cambio de cuenta
/// ni en delete), garantizando que A→B→A y delete+re-add siempre asignen seq
/// mayores que cualquier operación anterior en vuelo.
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
      // Capturar uid y número de secuencia ANTES del gap asíncrono de red.
      // _writeSeq nunca se resetea: incluso A→B→A o delete+re-add producen
      // un seq mayor que cualquier operación anterior en vuelo.
      final capturedUid = uid;
      _lastWriteSeq.putIfAbsent(dk, () => ++_writeSeq);
      final capturedSeq = _lastWriteSeq[dk]!;
      col.doc(dk).set({
        'kg': e.kg,
        'date': Timestamp.fromDate(e.date),
        'uid': uid,
      }).then((_) async {
        // Confirmar solo si esta operación sigue siendo la vigente para esta cuenta.
        if (_account.uid != capturedUid) return;
        if ((_lastWriteSeq[dk] ?? -1) != capturedSeq) return;
        if (_pendingWeightKeys.remove(dk)) {
          _lastWriteSeq.remove(dk);
          await _accountPrefs.setStringList(
              _kPendingWeightKeys, _pendingWeightKeys.toList());
        }
      }).catchError((_) {
        // Fallo de red: la clave permanece pendiente para reintento.
      });
    }
  }

  /// Registra una nueva operación pendiente e incrementa el seq global.
  void _addPending(String dk) {
    _pendingWeightKeys.add(dk);
    _lastWriteSeq[dk] = ++_writeSeq;
  }

  /// Simula el comportamiento de _acceptSession: limpia pending y lastWriteSeq
  /// pero NO resetea _writeSeq (garantía principal de identidad única).
  void _switchAccount(String newUid) {
    _pendingWeightKeys.clear();
    _lastWriteSeq.clear();
    _account.uid = newUid;
  }

  /// Simula deleteWeight: quita la clave de pending y lastWriteSeq
  /// pero NO resetea _writeSeq.
  void _deletePending(String dk) {
    _pendingWeightKeys.remove(dk);
    _lastWriteSeq.remove(dk);
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  // Escenario 1: fallo aislado conserva pending.
  test('D3 failed write retains pending', () async {
    final h = Harness();
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._firestore.writes[0].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'));
  });

  // Escenario 2 (ABA): ACK antiguo no elimina operación más reciente del mismo día.
  test('D3 earlier ACK must not clear newer same-day write', () async {
    final h = Harness();
    h._addPending('2026-11-30'); // seq=1
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._addPending('2026-11-30'); // seq=2 — nueva operación
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete(); // ACK de seq=1 (versión antigua)
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'),
        reason: '72 kg failed after 70 kg ACK: newer operation must remain pending');
  });

  // Escenario 3 (A→B): ACK de cuenta A no elimina pending de cuenta B.
  test('D3 previous account ACK must not clear current account pending', () async {
    final h = Harness();
    h._addPending('2026-11-30'); // A, seq=1
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._switchAccount('B'); // limpia pending y lastWriteSeq; writeSeq queda en 1
    h._addPending('2026-11-30'); // B, seq=2
    h._firestore.writes[0].complete(); // ACK de A/seq=1 → uid mismatch → no clear
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'));
  });

  // Escenario 4 (A→B→A): ACK de W1 de cuenta A no elimina W2 posterior de A.
  test('D3 A-B-A old ACK must not clear new A operation', () async {
    final h = Harness();
    h._addPending('2026-11-30'); // A, seq=1
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._switchAccount('B'); // writeSeq queda en 1
    h._switchAccount('A'); // writeSeq queda en 1; lastWriteSeq limpiado
    h._addPending('2026-11-30'); // A de nuevo, seq=2
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete(); // ACK de A/seq=1 → seq mismatch (actual=2) → no clear
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'),
        reason: 'Old A/seq=1 ACK must not confirm new A/seq=2 operation');
  });

  // Escenario 5 (delete+re-add): delete libera el slot pero no resetea _writeSeq.
  test('D3 delete and re-add must not reuse in-flight version', () async {
    final h = Harness();
    h._addPending('2026-11-30'); // seq=1
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    h._deletePending('2026-11-30'); // quita key y lastWriteSeq; writeSeq queda en 1
    h._addPending('2026-11-30'); // seq=2 (writeSeq nunca bajó)
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    h._firestore.writes[0].complete(); // ACK de seq=1 → lastWriteSeq[K]=2 → no clear
    await settle();
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'),
        reason: 'Deleting/recreating a day must not reuse the in-flight seq');
  });
}

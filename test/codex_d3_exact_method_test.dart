/// Reproducción independiente de Codex para D3 (commit 1e47466).
///
/// El harness extrae el cuerpo exacto de _syncWeightsToFirestore con la
/// corrección de identidad de operación (uid + versión) y usa dobles para
/// Firestore, caché y cuenta. Aísla el callback real y el orden de
/// confirmaciones sin requerir Firebase ni simulador.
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

class Harness {
  final _account = Account();
  final _firestore = Db();
  bool _deletionStarted = false;
  final _pendingWeightKeys = <String>{};
  final _pendingWeightVersions = <String, int>{};
  final _accountPrefs = Cache();
  static const _kPendingWeightKeys = 'pending';

  void _syncWeightsToFirestore(List<WeightEntry> entries) {
    final uid = _account.uid;
    final db = _firestore;
    if (_deletionStarted) return;
    final col = db
        .collection('users')
        .doc(uid)
        .collection('weight_history');
    for (final e in entries) {
      final dk = dayKey(e.date);
      // Capturar identidad de sesión y versión antes del gap asíncrono de red.
      final capturedUid = uid;
      final capturedVersion = _pendingWeightVersions[dk] ?? 0;
      col.doc(dk).set({
        'kg': e.kg,
        'date': Timestamp.fromDate(e.date),
        'uid': uid,
      }).then((_) async {
        // Confirmar solo si esta operación sigue siendo la vigente para esta cuenta.
        if (_account.uid != capturedUid) return;
        if ((_pendingWeightVersions[dk] ?? 0) != capturedVersion) return;
        if (_pendingWeightKeys.remove(dk)) {
          _pendingWeightVersions.remove(dk);
          await _accountPrefs.setStringList(
              _kPendingWeightKeys, _pendingWeightKeys.toList());
        }
      }).catchError((_) {
        // Fallo de red: la clave permanece pendiente para reintento.
      });
    }
  }

  void _addPending(String dk) {
    _pendingWeightKeys.add(dk);
    _pendingWeightVersions[dk] = (_pendingWeightVersions[dk] ?? 0) + 1;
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
    // W1: 70 kg
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    // W2: 72 kg (versión posterior — incrementa _pendingWeightVersions)
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 72)]);
    // W1 confirma (versión obsoleta → no debe limpiar pending).
    h._firestore.writes[0].complete();
    await settle();
    // W2 falla → pending debe sobrevivir.
    h._firestore.writes[1].completeError(Exception('denied'));
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'),
        reason: '72 kg failed after 70 kg ACK: newer operation must remain pending');
  });

  test('D3 previous account ACK must not clear current account pending',
      () async {
    final h = Harness();
    // Cuenta A inicia escritura.
    h._addPending('2026-11-30');
    h._syncWeightsToFirestore([WeightEntry(DateTime(2026, 11, 30), 70)]);
    // Cambio a cuenta B: limpiar y agregar pending de B.
    h._pendingWeightKeys.clear();
    h._pendingWeightVersions.clear();
    h._account.uid = 'B';
    h._addPending('2026-11-30');
    // Llega confirmación de la escritura de A (uid=A ≠ cuenta actual B).
    h._firestore.writes[0].complete();
    await settle();
    expect(h._pendingWeightKeys, contains('2026-11-30'));
  });
}

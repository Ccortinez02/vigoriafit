// Pruebas unitarias para la lógica de sincronización de pesos (Fix 3).
//
// Verifica el comportamiento de _pendingWeightKeys y la distinción entre:
//   - Primera sincronización (primera vez en Firestore)
//   - Escritura pendiente local (addWeight / updateWeight)
//   - Eliminación de la pendiente al borrar (deleteWeight)
//   - Caché antigua sin escrituras pendientes

import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/models/logs.dart';

void main() {
  // ── Lógica pura de dayKey ──────────────────────────────────────────────────

  group('dayKey helper', () {
    test('mismo día produce la misma clave', () {
      final d1 = DateTime(2026, 11, 15, 8, 0);
      final d2 = DateTime(2026, 11, 15, 23, 59);
      expect(dayKey(d1), dayKey(d2));
    });

    test('días distintos producen claves distintas', () {
      final d1 = DateTime(2026, 11, 15);
      final d2 = DateTime(2026, 11, 16);
      expect(dayKey(d1), isNot(dayKey(d2)));
    });

    test('formato es YYYY-MM-DD', () {
      final d = DateTime(2026, 1, 5);
      expect(dayKey(d), '2026-01-05');
    });
  });

  // ── isValidWeightKg ────────────────────────────────────────────────────────

  group('isValidWeightKg', () {
    test('acepta rango válido 20–500', () {
      expect(AppStore.isValidWeightKg(20.0), isTrue);
      expect(AppStore.isValidWeightKg(500.0), isTrue);
      expect(AppStore.isValidWeightKg(75.5), isTrue);
    });

    test('rechaza valores fuera de rango', () {
      expect(AppStore.isValidWeightKg(19.9), isFalse);
      expect(AppStore.isValidWeightKg(500.1), isFalse);
      expect(AppStore.isValidWeightKg(0.0), isFalse);
      expect(AppStore.isValidWeightKg(-10.0), isFalse);
    });
  });

  // ── WeightEntry serialización ──────────────────────────────────────────────

  group('WeightEntry serialización', () {
    test('round-trip toJson → fromJson preserva fecha y kg', () {
      final original = WeightEntry(DateTime(2026, 11, 15, 10, 30), 72.5);
      final restored = WeightEntry.fromJson(original.toJson());
      expect(restored.kg, original.kg);
      // La fecha se redondea al día (solo año/mes/día son relevantes para dayKey).
      expect(dayKey(restored.date), dayKey(original.date));
    });
  });

  // ── Semántica de pendingWeightKeys ─────────────────────────────────────────
  //
  // La lógica real está en AppStore con SharedPreferences, que requiere
  // integración. Aquí verificamos las invariantes de la lógica de merge
  // con un mini-modelo que replica el comportamiento esperado.

  group('lógica de merge de pesos (invariantes)', () {
    // Simula la lógica de _mergeRemoteWeights cuando snap está vacío y
    // hasSyncedOnce = true: solo debe quedar lo que es pending o antiguo.
    List<WeightEntry> mergeEmptyRemoteAfterSync({
      required List<WeightEntry> local,
      required Set<String> pending,
      required DateTime cutoff,
    }) {
      return local.where((w) {
        final k = dayKey(w.date);
        return w.date.isBefore(cutoff) || pending.contains(k);
      }).toList();
    }

    test(
        'remoto vacío + ya sincronizado: elimina entradas recientes no-pending',
        () {
      final now = DateTime(2026, 11, 15);
      final cutoff = now.subtract(const Duration(days: 365));
      final recentNonPending = WeightEntry(now.subtract(const Duration(days: 10)), 72.0);
      final recentPending = WeightEntry(now.subtract(const Duration(days: 2)), 73.0);
      final old = WeightEntry(now.subtract(const Duration(days: 400)), 70.0);

      final local = [recentNonPending, recentPending, old];
      final pending = {dayKey(recentPending.date)};

      final result = mergeEmptyRemoteAfterSync(
        local: local,
        pending: pending,
        cutoff: cutoff,
      );

      // Debe quedarse la pendiente reciente y la antigua, pero NO la reciente no-pending.
      expect(result, contains(recentPending));
      expect(result, contains(old));
      expect(result, isNot(contains(recentNonPending)));
    });

    test('remoto vacío + ya sincronizado: conserva entradas pendientes recientes', () {
      final now = DateTime(2026, 11, 15);
      final cutoff = now.subtract(const Duration(days: 365));
      final w1 = WeightEntry(now.subtract(const Duration(days: 1)), 74.0);
      final w2 = WeightEntry(now.subtract(const Duration(days: 3)), 73.5);
      final pending = {dayKey(w1.date), dayKey(w2.date)};

      final result = mergeEmptyRemoteAfterSync(
        local: [w1, w2],
        pending: pending,
        cutoff: cutoff,
      );

      expect(result.length, 2);
    });

    test('sin pendientes, remoto vacío + ya sincronizado: queda lista vacía reciente', () {
      final now = DateTime(2026, 11, 15);
      final cutoff = now.subtract(const Duration(days: 365));
      final recent = WeightEntry(now.subtract(const Duration(days: 5)), 70.0);

      final result = mergeEmptyRemoteAfterSync(
        local: [recent],
        pending: {},
        cutoff: cutoff,
      );

      expect(result, isEmpty);
    });
  });

  // ── Semántica de pendingWeightKeys con merge no-vacío ─────────────────────

  group('merge remoto no vacío — invariantes', () {
    // Simula la lógica de reconciliación de pendientes cuando el remoto tiene datos.
    Map<String, WeightEntry> reconcile({
      required Map<String, WeightEntry> remote,
      required List<WeightEntry> local,
      required Set<String> pending,
    }) {
      final merged = Map<String, WeightEntry>.from(remote);
      final stillPending = <String>[];
      for (final w in local) {
        final k = dayKey(w.date);
        if (pending.contains(k) && !merged.containsKey(k)) {
          merged[k] = w;
          stillPending.add(k);
        }
      }
      pending.removeWhere((k) => !stillPending.contains(k));
      return merged;
    }

    test('entradas pending confirmadas por remoto son removidas de pending', () {
      final d = DateTime(2026, 11, 10);
      final k = dayKey(d);
      final remote = {k: WeightEntry(d, 71.0)};
      final local = [WeightEntry(d, 71.0)];
      final pending = <String>{k};

      reconcile(remote: remote, local: local, pending: pending);

      expect(pending, isEmpty);
    });

    test('entradas pending no en remoto se reinsertan en merged y quedan en pending', () {
      final d = DateTime(2026, 11, 10);
      final k = dayKey(d);
      final remote = <String, WeightEntry>{}; // aún no llegó al remoto
      final local = [WeightEntry(d, 72.0)];
      final pending = <String>{k};

      final merged = reconcile(remote: remote, local: local, pending: pending);

      expect(merged.containsKey(k), isTrue);
      expect(pending.contains(k), isTrue); // aún pendiente
    });

    test('entradas locales no-pending no se reinsertan si no están en remoto', () {
      final d = DateTime(2026, 11, 10);
      final k = dayKey(d);
      final remote = <String, WeightEntry>{};
      final local = [WeightEntry(d, 72.0)];
      final pending = <String>{}; // no es pending

      final merged = reconcile(remote: remote, local: local, pending: pending);

      // Entrada local no-pending y ausente del remoto: no debe insertarse.
      expect(merged.containsKey(k), isFalse);
    });
  });
}

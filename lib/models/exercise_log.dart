/// Un registro de progreso en un ejercicio puntual (sobrecarga progresiva).
///
/// - Con carga: `kg` > 0 (+ series/reps opcionales).
/// - Peso corporal: `kg` = 0 con series/reps.
/// - Por tiempo (cardio, plancha): `kg` = 0 con `seconds` (+ series).
///
/// `sets`/`reps`/`seconds` son opcionales porque los registros antiguos solo
/// guardaban el peso.
class ExerciseWeightEntry {
  final DateTime date;
  final double kg;
  final int? sets;
  final int? reps;
  final int? seconds;

  ExerciseWeightEntry(this.date, this.kg, {this.sets, this.reps, this.seconds});

  bool get hasLoad => kg > 0;
  bool get isTimed => !hasLoad && seconds != null && seconds! > 0;

  Map<String, dynamic> toMap() => {
        'd': date.toIso8601String(),
        'k': kg,
        if (sets != null) 's': sets,
        if (reps != null) 'r': reps,
        if (seconds != null) 't': seconds,
      };

  factory ExerciseWeightEntry.fromMap(Map<String, dynamic> m) =>
      ExerciseWeightEntry(
        DateTime.parse(m['d'] as String),
        (m['k'] as num).toDouble(),
        sets: (m['s'] as num?)?.toInt(),
        reps: (m['r'] as num?)?.toInt(),
        seconds: (m['t'] as num?)?.toInt(),
      );

  /// Texto corto para mostrar el registro ("40 kg · 3x10", "3x15 reps",
  /// "3 x 45 s").
  String get label {
    if (hasLoad) {
      final k = kg == kg.roundToDouble() ? kg.toInt().toString() : kg.toStringAsFixed(1);
      final sr = (sets != null && reps != null) ? ' · ${sets}x$reps' : '';
      return '$k kg$sr';
    }
    if (isTimed) {
      final t = formatSeconds(seconds!);
      return sets != null && sets! > 1 ? '$sets x $t' : t;
    }
    if (reps != null) {
      return sets != null ? '${sets}x$reps reps' : '$reps reps';
    }
    return sets != null ? '$sets series' : '—';
  }
}

/// "45 s", "1:30 min", "15 min".
String formatSeconds(int s) {
  if (s < 60) return '$s s';
  final m = s ~/ 60;
  final r = s % 60;
  return r == 0 ? '$m min' : '$m:${r.toString().padLeft(2, '0')} min';
}

/// Sugerencia de progresión automática (sobrecarga progresiva) para un
/// ejercicio, calculada a partir de su historial.
class ExerciseSuggestion {
  final String message;
  /// Peso sugerido para la próxima vez, o null si aún no hay suficiente
  /// historial o el ejercicio no usa carga.
  final double? kg;

  ExerciseSuggestion(this.message, this.kg);
}

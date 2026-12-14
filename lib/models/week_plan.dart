import 'dart:convert';

import 'workout.dart';

/// Un día dentro del plan semanal.
class DayPlan {
  final String day; // "Lunes", "Martes", ...
  final String focus; // ej: "Empuje: pecho, hombros y tríceps" o "Descanso"
  final String workoutTip; // consejo breve de entrenamiento
  final String mealTip; // consejo breve de alimentación

  /// Rutina del día. null = día de descanso.
  final Workout? workout;

  DayPlan(this.day, this.focus, this.workoutTip, this.mealTip, {this.workout});

  bool get isRest => workout == null;

  DayPlan withWorkout(Workout? w) =>
      DayPlan(day, w?.title ?? focus, workoutTip, mealTip, workout: w);

  Map<String, dynamic> toMap() => {
        'd': day,
        'f': focus,
        'w': workoutTip,
        'm': mealTip,
        if (workout != null) 'wo': workout!.toMap(),
      };

  factory DayPlan.fromMap(Map<String, dynamic> m) => DayPlan(
        m['d'] ?? '',
        m['f'] ?? '',
        m['w'] ?? '',
        m['m'] ?? '',
        workout: m['wo'] is Map
            ? Workout.fromMap(Map<String, dynamic>.from(m['wo'] as Map))
            : null,
      );
}

/// Plan semanal: 7 días (lunes a domingo), con rutina real en los días de
/// entrenamiento elegidos por el usuario.
class WeekPlan {
  static const currentVersion = 2;
  static const dayNames = [
    'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'
  ];

  final DateTime generatedAt;
  final List<DayPlan> days;

  /// Versión del formato. Los planes v1 no tenían rutinas ni días elegidos.
  final int version;

  /// Índices de días de entrenamiento (0 = lunes … 6 = domingo).
  final List<int> trainingDays;

  /// Minutos por sesión elegidos.
  final int minutes;

  /// Índice de EquipmentAccess elegido.
  final int accessIndex;

  /// Huella del perfil con que se generó (objetivo, nivel, condiciones).
  final String signature;

  WeekPlan(
    this.generatedAt,
    this.days, {
    this.version = currentVersion,
    this.trainingDays = const [],
    this.minutes = 45,
    this.accessIndex = 0,
    this.signature = '',
  });

  /// True si el plan tiene más de 7 días de antigüedad (conviene regenerarlo).
  bool get isStale => DateTime.now().difference(generatedAt).inDays >= 7;

  bool get isLegacy => version < currentVersion;

  /// Día de hoy dentro del plan (null si el plan es antiguo o incompleto).
  DayPlan? get today {
    if (isLegacy || days.length != 7) return null;
    return days[DateTime.now().weekday - 1];
  }

  WeekPlan copyWithDay(int index, DayPlan day) {
    final list = List.of(days);
    list[index] = day;
    return WeekPlan(
      generatedAt,
      list,
      version: version,
      trainingDays: trainingDays,
      minutes: minutes,
      accessIndex: accessIndex,
      signature: signature,
    );
  }

  Map<String, dynamic> toMap() => {
        'v': version,
        'g': generatedAt.toIso8601String(),
        'days': days.map((d) => d.toMap()).toList(),
        'td': trainingDays,
        'mi': minutes,
        'ac': accessIndex,
        'sg': signature,
      };

  factory WeekPlan.fromMap(Map<String, dynamic> m) => WeekPlan(
        DateTime.parse(m['g']),
        (m['days'] as List)
            .map((e) => DayPlan.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
        version: (m['v'] as num?)?.toInt() ?? 1,
        trainingDays: ((m['td'] as List?) ?? const [])
            .whereType<num>()
            .map((n) => n.toInt())
            .where((i) => i >= 0 && i < 7)
            .toList(),
        minutes: (m['mi'] as num?)?.toInt() ?? 45,
        accessIndex: (m['ac'] as num?)?.toInt() ?? 0,
        signature: m['sg'] as String? ?? '',
      );

  String toJson() => jsonEncode(toMap());
  factory WeekPlan.fromJson(String s) =>
      WeekPlan.fromMap(jsonDecode(s) as Map<String, dynamic>);
}

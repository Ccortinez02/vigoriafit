import 'profile.dart';
import 'workout_session.dart';

/// Un ejercicio dentro de una rutina.
class Exercise {
  final String name;
  final String sets; // ej: "3 x 12" o "30 seg"
  final String note;
  /// Descripción breve de cómo ejecutar el ejercicio correctamente.
  final String description;
  /// Id del ejercicio en la biblioteca (ExerciseLibrary) o clave de una
  /// ilustración antigua en `assets/exercises/{pose}.png`.
  final String pose;
  /// Condiciones/lesiones con las que conviene evitar o adaptar.
  /// Orientativo, no reemplaza a un profesional de la salud.
  final List<HealthCondition> avoidConditions;
  /// Descanso sugerido entre series, en segundos.
  final int restSeconds;
  /// Tipo de registro durante la sesión.
  final TrackingType trackingType;

  const Exercise(
    this.name,
    this.sets, [
    this.note = '',
    this.pose = 'stretch',
    this.avoidConditions = const [],
    this.restSeconds = 60,
    this.trackingType = TrackingType.reps,
    this.description = '',
  ]);

  Exercise copyWith({String? sets, int? restSeconds, String? note}) => Exercise(
        name,
        sets ?? this.sets,
        note ?? this.note,
        pose,
        avoidConditions,
        restSeconds ?? this.restSeconds,
        trackingType,
        description,
      );

  Map<String, dynamic> toMap() => {
        'n': name,
        's': sets,
        if (note.isNotEmpty) 'no': note,
        'p': pose,
        if (avoidConditions.isNotEmpty)
          'av': avoidConditions.map((c) => c.index).toList(),
        'r': restSeconds,
        't': trackingType.index,
        if (description.isNotEmpty) 'd': description,
      };

  factory Exercise.fromMap(Map<String, dynamic> m) => Exercise(
        m['n'] as String? ?? '',
        m['s'] as String? ?? '',
        m['no'] as String? ?? '',
        m['p'] as String? ?? 'stretch',
        ((m['av'] as List?) ?? const [])
            .whereType<int>()
            .where((i) => i >= 0 && i < HealthCondition.values.length)
            .map((i) => HealthCondition.values[i])
            .toList(),
        (m['r'] as num?)?.toInt() ?? 60,
        TrackingType.values[((m['t'] as num?)?.toInt() ?? 0)
            .clamp(0, TrackingType.values.length - 1)],
        m['d'] as String? ?? '',
      );
}

/// Una rutina de entrenamiento sugerida.
class Workout {
  final String id;
  final String title;
  final String focus; // ej: "Tren superior", "Full body"
  final int minutes;
  final bool needsGym;
  final Goal goal;
  /// Nivel mínimo recomendado. null = apto para todos los niveles.
  final Level? level;
  final List<Exercise> exercises;

  const Workout({
    required this.id,
    required this.title,
    required this.focus,
    required this.minutes,
    required this.needsGym,
    required this.goal,
    this.level,
    required this.exercises,
  });

  /// Máximo de ejercicios por rutina (Firestore acepta hasta 30 por sesión).
  static const maxExercises = 20;

  /// Prefijo de las rutinas creadas por el usuario.
  static const customPrefix = 'custom_';

  /// Prefijo de las rutinas generadas para el plan semanal.
  static const planPrefix = 'plan_';

  bool get isCustom => id.startsWith(customPrefix);
  bool get isPlan => id.startsWith(planPrefix);

  /// Estimación simple de duración: series × (trabajo + descanso).
  static int estimateMinutes(List<Exercise> exercises) {
    var seconds = 0;
    for (final e in exercises) {
      final m = RegExp(r'^\s*(\d+)\s*x').firstMatch(e.sets);
      final series = m != null ? int.parse(m.group(1)!) : 1;
      final minMatch = RegExp(r'(\d+)\s*min').firstMatch(e.sets);
      if (minMatch != null && m == null) {
        seconds += int.parse(minMatch.group(1)!) * 60;
        continue;
      }
      seconds += series * (40 + e.restSeconds);
    }
    final minutes = (seconds / 60).round();
    return minutes < 5 ? 5 : minutes;
  }

  Workout copyWith({
    String? id,
    String? title,
    String? focus,
    int? minutes,
    bool? needsGym,
    Goal? goal,
    Level? level,
    List<Exercise>? exercises,
  }) =>
      Workout(
        id: id ?? this.id,
        title: title ?? this.title,
        focus: focus ?? this.focus,
        minutes: minutes ?? this.minutes,
        needsGym: needsGym ?? this.needsGym,
        goal: goal ?? this.goal,
        level: level ?? this.level,
        exercises: exercises ?? this.exercises,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'ti': title,
        'fo': focus,
        'mi': minutes,
        'gy': needsGym,
        'go': goal.index,
        if (level != null) 'le': level!.index,
        'ex': exercises.map((e) => e.toMap()).toList(),
      };

  factory Workout.fromMap(Map<String, dynamic> m) => Workout(
        id: m['id'] as String,
        title: m['ti'] as String? ?? 'Rutina',
        focus: m['fo'] as String? ?? '',
        minutes: (m['mi'] as num?)?.toInt() ?? 30,
        needsGym: m['gy'] as bool? ?? false,
        goal: Goal.values[((m['go'] as num?)?.toInt() ?? 3)
            .clamp(0, Goal.values.length - 1)],
        level: m['le'] == null
            ? null
            : Level.values[(m['le'] as num).toInt()
                .clamp(0, Level.values.length - 1)],
        exercises: ((m['ex'] as List?) ?? const [])
            .map((e) => Exercise.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

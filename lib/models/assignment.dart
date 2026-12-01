import 'dart:convert';

import '../data/workouts.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';

/// Asignación de una rutina a un grupo por parte del entrenador.
class Assignment {
  final String id;
  final String groupId;
  final String trainerId;
  final String workoutId;
  final String workoutTitle;

  /// Snapshot de los ejercicios en el momento de la asignación.
  /// Cada mapa contiene: name, sets, note, restSeconds, trackingType (index).
  final List<Map<String, dynamic>> exercisesSnapshot;

  final DateTime startAt;
  final DateTime? endAt;

  /// Días por semana recomendados (1–7).
  final int daysPerWeek;

  /// Zona horaria del grupo (ej. 'America/Santiago').
  final String timezone;

  /// 'active' | 'inactive'
  final String status;

  final DateTime createdAt;

  const Assignment({
    required this.id,
    required this.groupId,
    required this.trainerId,
    required this.workoutId,
    required this.workoutTitle,
    required this.exercisesSnapshot,
    required this.startAt,
    this.endAt,
    required this.daysPerWeek,
    required this.timezone,
    required this.status,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'groupId': groupId,
        'trainerId': trainerId,
        'workoutId': workoutId,
        'workoutTitle': workoutTitle,
        'exercisesSnapshot': exercisesSnapshot,
        'startAt': startAt.toIso8601String(),
        if (endAt != null) 'endAt': endAt!.toIso8601String(),
        'daysPerWeek': daysPerWeek,
        'timezone': timezone,
        'status': status,
        'createdAt': createdAt.toIso8601String(),
      };

  factory Assignment.fromMap(Map<String, dynamic> m) => Assignment(
        id: m['id'] as String,
        groupId: m['groupId'] as String,
        trainerId: m['trainerId'] as String,
        workoutId: m['workoutId'] as String,
        workoutTitle: m['workoutTitle'] as String,
        exercisesSnapshot: (m['exercisesSnapshot'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        startAt: DateTime.parse(m['startAt'] as String),
        endAt: m['endAt'] != null ? DateTime.parse(m['endAt'] as String) : null,
        daysPerWeek: m['daysPerWeek'] as int,
        timezone: m['timezone'] as String,
        status: m['status'] as String,
        createdAt: DateTime.parse(m['createdAt'] as String),
      );

  String toJson() => jsonEncode(toMap());

  factory Assignment.fromJson(String s) =>
      Assignment.fromMap(jsonDecode(s) as Map<String, dynamic>);

  /// Indica si la asignación está dentro de su ventana de vigencia temporal.
  bool isEffective([DateTime? now]) {
    final current = now ?? DateTime.now();
    if (status != 'active') return false;
    if (startAt.isAfter(current)) return false; // Asignación futura
    if (endAt != null && endAt!.isBefore(current)) return false; // Asignación vencida
    return true;
  }

  /// Indica si la asignación está programada para iniciar en el futuro.
  bool isFuture([DateTime? now]) {
    final current = now ?? DateTime.now();
    return status == 'active' && startAt.isAfter(current);
  }

  /// Indica si la asignación ya venció según su endAt o startAt.
  bool isExpired([DateTime? now]) {
    final current = now ?? DateTime.now();
    final effectiveEnd = endAt ?? startAt;
    return effectiveEnd.isBefore(current);
  }

  /// Indica si la asignación está retrasada (pasada pero dentro del límite de 3 días acumulables).
  bool isOverdue([DateTime? now]) {
    final current = now ?? DateTime.now();
    final effectiveEnd = endAt ?? startAt;
    final minDate = DateTime(current.year, current.month, current.day).subtract(const Duration(days: 3));
    return effectiveEnd.isBefore(current) && !effectiveEnd.isBefore(minDate);
  }

  /// Indica si la asignación está dentro de la ventana permitida:
  /// - No tiene más de 3 días de retraso hacia el pasado.
  /// - No está adelantada por más de 7 días hacia el futuro.
  bool isWithinWindow([DateTime? now]) {
    final current = now ?? DateTime.now();
    final effectiveEnd = endAt ?? startAt;
    final minDate = DateTime(current.year, current.month, current.day).subtract(const Duration(days: 3));
    if (effectiveEnd.isBefore(minDate)) return false; // Retrasada por más de 3 días
    final maxDate = DateTime(current.year, current.month, current.day).add(const Duration(days: 7, hours: 23, minutes: 59, seconds: 59));
    if (startAt.isAfter(maxDate)) return false; // Más de 7 días adelantada
    return true;
  }

  /// Indica si la asignación excedió los 3 días de retraso y debe purgarse.
  bool isPurgeable([DateTime? now]) {
    final current = now ?? DateTime.now();
    final effectiveEnd = endAt ?? startAt;
    final minDate = DateTime(current.year, current.month, current.day).subtract(const Duration(days: 3));
    return effectiveEnd.isBefore(minDate);
  }

  /// Parsea el string de series del catálogo ("3 x 15", "40 seg", "4 vueltas")
  /// y devuelve el número de series como entero 1–50 y, cuando aplica, las reps.
  static ({int sets, int? reps}) _parseSetsStr(String setsStr) {
    // "3 x 15", "4 x 8-10", "3 x 12 c/pierna" → sets:3/4, reps:15/8/12
    // Excluye patrones con unidad de tiempo tras el segundo número: "3 x 30 seg", "3 x 25 seg c/lado"
    // \b tras el segundo \d+ impide que el motor retroceda y capture un prefijo
    // numérico (ej. "3" de "30") cuando el lookahead bloquea la captura completa.
    final nxm = RegExp(r'^(\d+)\s*[xX]\s*(\d+)\b(?!\s*(?:seg|min|sec))', caseSensitive: false).firstMatch(setsStr);
    if (nxm != null) {
      final s = int.parse(nxm.group(1)!).clamp(1, 50);
      final r = int.parse(nxm.group(2)!);
      return (sets: s, reps: r > 0 ? r : null);
    }
    // "3 x 30 seg", "3 x AMRAP", "3 x 25 seg c/lado" → sets:3, reps:null
    final nx = RegExp(r'^(\d+)\s*[xX]').firstMatch(setsStr);
    if (nx != null) {
      return (sets: int.parse(nx.group(1)!).clamp(1, 50), reps: null);
    }
    // "40 seg", "4 vueltas", "AMRAP" — primer número si existe
    final n = RegExp(r'^(\d+)').firstMatch(setsStr);
    if (n != null) {
      return (sets: int.parse(n.group(1)!).clamp(1, 50), reps: null);
    }
    return (sets: 1, reps: null);
  }

  /// Construye un snapshot de ejercicios a partir de la lista de [Exercise].
  ///
  /// Contrato acordado con la Cloud Function createAssignment y Firestore Rules:
  /// - id (string, required): nombre del ejercicio como clave de catálogo
  /// - name (string, required)
  /// - sets (int, required): número de series extraído del string del catálogo
  /// - reps (int, optional): repeticiones por serie cuando el formato lo indica
  /// - restSecs (int, optional): descanso entre series en segundos
  /// - notes (string, optional): nota del ejercicio
  /// - setsStr (string, optional): texto original del catálogo ("3 x 15")
  /// - trackingType (int, optional): índice del enum TrackingType
  static List<Map<String, dynamic>> exerciseSnapshotFrom(
    List<Exercise> exercises,
  ) =>
      exercises.map((e) {
        final parsed = _parseSetsStr(e.sets);
        return <String, dynamic>{
          'id': e.name,
          'name': e.name,
          'sets': parsed.sets,
          if (parsed.reps != null) 'reps': parsed.reps,
          'restSecs': e.restSeconds,
          if (e.note.isNotEmpty) 'notes': e.note,
          'setsStr': e.sets,
          'trackingType': e.trackingType.index,
        };
      }).toList();

  /// Construye una copia del [catalogWorkout] con los ejercicios del snapshot.
  /// Usa el snapshot como fuente de verdad para sets/notes/restSecs/trackingType
  /// y el catálogo para pose e ilustración (preserva las imágenes de ejercicio).
  Workout workoutFromSnapshot(Workout catalogWorkout) {
    final allCatalogExercises = Workouts.all
        .expand((w) => w.exercises)
        .toList();
    final exercises = exercisesSnapshot.map((e) {
      final name = e['name'] as String? ?? '';
      final catalogEx = allCatalogExercises
          .where((ex) => ex.name == name)
          .firstOrNull;
      // setsStr preserva el texto original ("3 x 15"); si no existe (datos previos)
      // se reconstruye desde sets y reps.
      final setsStr = e['setsStr'] as String?
          ?? (e['sets'] != null
              ? (e['reps'] != null
                  ? '${e['sets']} x ${e['reps']}'
                  : '${e['sets']}')
              : (e['sets'] as String? ?? ''));
      return Exercise(
        name,
        setsStr,
        e['notes'] as String? ?? e['note'] as String? ?? '',
        catalogEx?.pose ?? 'stretch',
        catalogEx?.avoidConditions ?? const [],
        (e['restSecs'] as num?)?.toInt() ?? (e['restSeconds'] as num?)?.toInt() ?? 60,
        TrackingType.values[
          ((e['trackingType'] as int?) ?? 0)
              .clamp(0, TrackingType.values.length - 1)],
      );
    }).toList();

    return Workout(
      id: catalogWorkout.id,
      title: catalogWorkout.title,
      focus: catalogWorkout.focus,
      minutes: catalogWorkout.minutes,
      needsGym: catalogWorkout.needsGym,
      goal: catalogWorkout.goal,
      level: catalogWorkout.level,
      exercises: exercises,
    );
  }
}

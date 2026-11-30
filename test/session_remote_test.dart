// Pruebas unitarias para WorkoutSession.fromFirestoreMap (Fix 1)
// y WorkoutSessionService.extractExerciseWeights (Fix 2).
//
// No requieren Firebase ni Firestore real: las Timestamps se crean
// directamente con cloud_firestore ya disponible en el proyecto.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/models/workout_session.dart';
import 'package:vigoriafit/services/workout_session_service.dart';

// ── Helpers ──────────────────────────────────────────────────────────────────

Map<String, dynamic> _firestoreDoc({
  String workoutId = 'home_fullbody',
  String workoutTitle = 'Full body en casa',
  DateTime? startedAt,
  DateTime? finishedAt,
  int status = 1, // finished
  List<Map<String, dynamic>>? exercises,
  String? assignmentId,
  String? groupId,
}) {
  final start = startedAt ?? DateTime(2026, 10, 14, 10, 0);
  return {
    'workoutId': workoutId,
    'workoutTitle': workoutTitle,
    'startedAt': Timestamp.fromDate(start),
    'finishedAt': finishedAt != null ? Timestamp.fromDate(finishedAt) : null,
    'status': status,
    'exercises': exercises ?? [],
    'assignmentId': assignmentId,
    'groupId': groupId,
  };
}

// Serie completada con carga.
Map<String, dynamic> _doneSeries({
  String id = 's1',
  int setIndex = 0,
  int reps = 10,
  double loadKg = 60.0,
}) =>
    {
      'id': id,
      'si': setIndex,
      'ty': TrackingType.repsAndLoad.index,
      'r': reps,
      'k': loadKg,
      'st': SeriesStatus.done.index,
    };

// Ejercicio con series completadas.
Map<String, dynamic> _exercise({
  int index = 0,
  String name = 'Press banca',
  List<Map<String, dynamic>>? series,
}) =>
    {
      'ei': index,
      'n': name,
      'st': '4 x 8-10',
      'po': 'bench_press',
      'ty': TrackingType.repsAndLoad.index,
      'rs': 90,
      'sr': series ?? [],
    };

// ── Fix 1: WorkoutSession.fromFirestoreMap ────────────────────────────────────

void main() {
  group('WorkoutSession.fromFirestoreMap', () {
    test('deserializa campos básicos correctamente', () {
      final start = DateTime(2026, 10, 14, 10, 0);
      final finish = DateTime(2026, 10, 14, 10, 45);
      final doc = _firestoreDoc(
        startedAt: start,
        finishedAt: finish,
        status: WorkoutStatus.finished.index,
      );

      final session =
          WorkoutSession.fromFirestoreMap('doc123', 'uid456', doc);

      expect(session.id, 'doc123');
      expect(session.uid, 'uid456');
      expect(session.workoutId, 'home_fullbody');
      expect(session.workoutTitle, 'Full body en casa');
      expect(session.startedAt, start);
      expect(session.finishedAt, finish);
      expect(session.status, WorkoutStatus.finished);
      expect(session.syncState, SessionSyncState.confirmed);
    });

    test('sin finishedAt devuelve null sin lanzar error', () {
      final doc = _firestoreDoc(finishedAt: null, status: 0);
      final session = WorkoutSession.fromFirestoreMap('id1', 'u1', doc);
      expect(session.finishedAt, isNull);
      expect(session.status, WorkoutStatus.active);
    });

    test('deserializa exercicios con series correctamente', () {
      final doc = _firestoreDoc(
        finishedAt: DateTime(2026, 10, 14, 10, 45),
        status: WorkoutStatus.finished.index,
        exercises: [
          _exercise(
            series: [
              _doneSeries(id: 's1', reps: 8, loadKg: 80.0),
              _doneSeries(id: 's2', setIndex: 1, reps: 8, loadKg: 82.5),
            ],
          ),
        ],
      );

      final session = WorkoutSession.fromFirestoreMap('id2', 'u2', doc);
      expect(session.exercises.length, 1);
      final ex = session.exercises.first;
      expect(ex.exerciseName, 'Press banca');
      expect(ex.series.length, 2);
      expect(ex.series.first.loadKg, 80.0);
      expect(ex.series.last.loadKg, 82.5);
    });

    test('preserva assignmentId y groupId opcionales', () {
      final doc = _firestoreDoc(
        assignmentId: 'assign_01',
        groupId: 'group_A',
      );
      final session = WorkoutSession.fromFirestoreMap('id3', 'u3', doc);
      expect(session.assignmentId, 'assign_01');
      expect(session.groupId, 'group_A');
    });

    test('status fuera de rango queda limitado a valores válidos', () {
      final doc = _firestoreDoc(status: 99);
      final session = WorkoutSession.fromFirestoreMap('id4', 'u4', doc);
      // clamp(0,2) → WorkoutStatus.cancelled
      expect(session.status.index, 2);
    });

    test('no confunde fromMap (claves abreviadas) con fromFirestoreMap', () {
      // Verificar que fromMap falla con claves Firestore (regresión de Fix 1).
      final doc = _firestoreDoc();
      // fromMap espera 'wid', 'wt', 'sa' como String: lanzará error de tipo
      // con las claves Firestore 'workoutId', 'workoutTitle', 'startedAt'.
      expect(() => WorkoutSession.fromMap(doc), throwsA(anything));
    });
  });

  // ── Fix 2: WorkoutSessionService.extractExerciseWeights ───────────────────

  group('WorkoutSessionService.extractExerciseWeights', () {
    WorkoutSession makeSession({
      required String id,
      required DateTime finish,
      required String exerciseName,
      required List<double> loads,
    }) {
      final series = loads
          .asMap()
          .entries
          .map(
            (e) => SeriesEntry(
              id: 's${e.key}',
              setIndex: e.key,
              type: TrackingType.repsAndLoad,
              reps: 8,
              loadKg: e.value,
              status: SeriesStatus.done,
            ),
          )
          .toList();
      final ex = SessionExercise(
        exerciseIndex: 0,
        exerciseName: exerciseName,
        setsTarget: '3 x 8',
        pose: 'bench_press',
        trackingType: TrackingType.repsAndLoad,
        restSeconds: 90,
        series: series,
      );
      final s = WorkoutSession(
        id: id,
        uid: 'u1',
        workoutId: 'w1',
        workoutTitle: 'Test',
        startedAt: finish.subtract(const Duration(minutes: 45)),
        status: WorkoutStatus.finished,
        finishedAt: finish,
        exercises: [ex],
      );
      return s;
    }

    test('extrae el máximo de carga por sesión y ejercicio', () {
      final sessions = [
        makeSession(
          id: 's1',
          finish: DateTime(2026, 10, 1),
          exerciseName: 'Press banca',
          loads: [60.0, 65.0, 62.5],
        ),
        makeSession(
          id: 's2',
          finish: DateTime(2026, 10, 8),
          exerciseName: 'Press banca',
          loads: [65.0, 70.0],
        ),
      ];

      final result =
          WorkoutSessionService.extractExerciseWeights(sessions);

      expect(result.containsKey('Press banca'), isTrue);
      final entries = result['Press banca']!;
      expect(entries.length, 2);
      expect(entries[0].kg, 65.0); // max de sesión 1
      expect(entries[1].kg, 70.0); // max de sesión 2
    });

    test('ignora sesiones no finalizadas', () {
      final active = WorkoutSession(
        id: 's_active',
        uid: 'u1',
        workoutId: 'w1',
        workoutTitle: 'Test',
        startedAt: DateTime(2026, 10, 1),
        status: WorkoutStatus.active,
        exercises: [
          SessionExercise(
            exerciseIndex: 0,
            exerciseName: 'Sentadillas',
            setsTarget: '3 x 10',
            pose: 'squat',
            trackingType: TrackingType.repsAndLoad,
            restSeconds: 60,
            series: [
              SeriesEntry(
                id: 's1',
                setIndex: 0,
                type: TrackingType.repsAndLoad,
                reps: 10,
                loadKg: 50.0,
                status: SeriesStatus.done,
              ),
            ],
          ),
        ],
      );

      final result =
          WorkoutSessionService.extractExerciseWeights([active]);
      expect(result, isEmpty);
    });

    test('ignora series sin carga o con carga cero', () {
      final ex = SessionExercise(
        exerciseIndex: 0,
        exerciseName: 'Crunch',
        setsTarget: '3 x 20',
        pose: 'crunch',
        trackingType: TrackingType.reps,
        restSeconds: 30,
        series: [
          SeriesEntry(
            id: 's1',
            setIndex: 0,
            type: TrackingType.reps,
            reps: 20,
            loadKg: 0,
            status: SeriesStatus.done,
          ),
          SeriesEntry(
            id: 's2',
            setIndex: 1,
            type: TrackingType.reps,
            reps: 20,
            status: SeriesStatus.done,
          ),
        ],
      );
      final session = WorkoutSession(
        id: 'sess',
        uid: 'u1',
        workoutId: 'w1',
        workoutTitle: 'T',
        startedAt: DateTime(2026, 10, 1),
        status: WorkoutStatus.finished,
        finishedAt: DateTime(2026, 10, 1, 1),
        exercises: [ex],
      );

      final result =
          WorkoutSessionService.extractExerciseWeights([session]);
      expect(result, isEmpty);
    });

    test('ordena entradas por fecha ascendente', () {
      final sessions = [
        makeSession(
            id: 's2',
            finish: DateTime(2026, 10, 8),
            exerciseName: 'Peso muerto',
            loads: [100.0]),
        makeSession(
            id: 's1',
            finish: DateTime(2026, 10, 1),
            exerciseName: 'Peso muerto',
            loads: [90.0]),
      ];

      final result =
          WorkoutSessionService.extractExerciseWeights(sessions);
      final entries = result['Peso muerto']!;
      expect(entries[0].date, DateTime(2026, 10, 1));
      expect(entries[1].date, DateTime(2026, 10, 8));
    });
  });
}

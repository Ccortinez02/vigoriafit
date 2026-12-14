// Carpeta fuera de test/: el analizador no la reconoce como pruebas.
// ignore_for_file: invalid_use_of_visible_for_testing_member
/// Cambio de ejercicio durante la sesión (máquina ocupada) e historial con
/// calendario.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/data/workouts.dart';
import 'package:vigoriafit/models/workout_session.dart';
import 'package:vigoriafit/pages/workout_history_page.dart';
import 'package:vigoriafit/services/account_preferences.dart';
import 'package:vigoriafit/services/workout_session_service.dart';

void main() {
  setUpAll(() => initializeDateFormatting('es', null));

  group('Cambiar ejercicio en la sesión', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('reemplaza el ejercicio, descarta sus series y lo persiste', () async {
      final storage = await SharedPreferences.getInstance();
      final prefs = AccountPreferences(storage, 'uid_swap');
      final svc = WorkoutSessionService();
      await svc.loadForUser(prefs);
      await svc.startSession(Workouts.byId('gym_upper'), 'uid_swap', prefs);

      final session = svc.activeSession!;
      expect(session.exercises.first.exerciseName, 'Press banca');
      await svc.addSeries(
        0,
        SeriesEntry(
          id: 's0',
          setIndex: 0,
          type: TrackingType.repsAndLoad,
          reps: 10,
          loadKg: 40,
          status: SeriesStatus.done,
        ),
        prefs,
      );
      expect(svc.activeSession!.exercises.first.series, hasLength(1));

      await svc.replaceExercise(
        0,
        SessionExercise(
          exerciseIndex: 0,
          exerciseName: 'Press banca con mancuernas',
          setsTarget: '3 x 10',
          pose: 'db_bench_press',
          trackingType: TrackingType.repsAndLoad,
          restSeconds: 90,
        ),
        prefs,
      );
      final ex = svc.activeSession!.exercises.first;
      expect(ex.exerciseName, 'Press banca con mancuernas');
      expect(ex.pose, 'db_bench_press');
      expect(ex.series, isEmpty);
      // El resto de la rutina no cambia.
      expect(svc.activeSession!.exercises[1].exerciseName, 'Remo con barra');

      // Sobrevive a un reinicio de la app.
      final svc2 = WorkoutSessionService();
      await svc2.loadForUser(prefs);
      expect(svc2.activeSession!.exercises.first.exerciseName,
          'Press banca con mancuernas');
    });

    test('índice inválido no hace nada', () async {
      final storage = await SharedPreferences.getInstance();
      final prefs = AccountPreferences(storage, 'uid_swap2');
      final svc = WorkoutSessionService();
      await svc.loadForUser(prefs);
      await svc.startSession(Workouts.byId('home_core'), 'uid_swap2', prefs);
      final before = svc.activeSession!.exercises.map((e) => e.exerciseName).toList();
      await svc.replaceExercise(
        99,
        SessionExercise(
          exerciseIndex: 99,
          exerciseName: 'X',
          setsTarget: '1',
          pose: 'plank',
          trackingType: TrackingType.duration,
          restSeconds: 0,
        ),
        prefs,
      );
      expect(svc.activeSession!.exercises.map((e) => e.exerciseName), before);
    });
  });

  testWidgets('Historial: muestra el calendario del mes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: WorkoutHistoryPage()));
    await tester.pump();
    expect(find.text('Historial'), findsOneWidget);
    expect(find.textContaining('días entrenados'), findsOneWidget);
    expect(find.text('X'), findsOneWidget); // encabezado miércoles
    expect(find.byTooltip('Mes anterior'), findsOneWidget);
    await tester.tap(find.byTooltip('Mes anterior'));
    await tester.pump();
    expect(find.textContaining('días entrenados'), findsOneWidget);
  });
}

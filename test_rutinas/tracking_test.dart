// Carpeta fuera de test/: el analizador no la reconoce como pruebas.
// ignore_for_file: invalid_use_of_visible_for_testing_member
/// Pruebas del registro según tipo de ejercicio: cronómetro para ejercicios
/// por tiempo, "Tu progreso" sin peso para cardio/peso corporal y traspaso de
/// lo registrado en la sesión al historial de progreso.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/data/workouts.dart';
import 'package:vigoriafit/models/exercise_log.dart';
import 'package:vigoriafit/models/profile.dart';
import 'package:vigoriafit/models/workout_session.dart';
import 'package:vigoriafit/pages/workout_detail_page.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/profile_repository.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/widgets/exercise_timer.dart';

void main() {
  group('parseTargetSeconds', () {
    test('formatos del catálogo', () {
      expect(parseTargetSeconds('40 seg'), 40);
      expect(parseTargetSeconds('3 x 30 seg'), 30);
      expect(parseTargetSeconds('3 x 30-45 seg'), 30);
      expect(parseTargetSeconds('3 x 25 seg c/lado'), 25);
      expect(parseTargetSeconds('15 min'), 900);
      expect(parseTargetSeconds('5 x 1 min'), 60);
      expect(parseTargetSeconds('2 min'), 120);
    });
    test('sin tiempo → null (cronómetro libre)', () {
      expect(parseTargetSeconds('3 x 12'), isNull);
      expect(parseTargetSeconds('4 vueltas'), isNull);
    });
  });

  group('ExerciseWeightEntry', () {
    test('etiquetas por tipo', () {
      final d = DateTime(2026, 12, 1);
      expect(ExerciseWeightEntry(d, 40, sets: 3, reps: 10).label, '40 kg · 3x10');
      expect(ExerciseWeightEntry(d, 0, sets: 3, reps: 15).label, '3x15 reps');
      expect(ExerciseWeightEntry(d, 0, sets: 3, seconds: 45).label, '3 x 45 s');
      expect(ExerciseWeightEntry(d, 0, sets: 1, seconds: 900).label, '15 min');
    });
    test('ida y vuelta conserva segundos', () {
      final e = ExerciseWeightEntry(DateTime(2026, 12, 1), 0, sets: 2, seconds: 90);
      final back = ExerciseWeightEntry.fromMap(e.toMap());
      expect(back.seconds, 90);
      expect(back.isTimed, isTrue);
      expect(back.hasLoad, isFalse);
    });
  });

  group('AppStore — progreso sin peso y desde sesiones', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('peso corporal: sugiere más repeticiones, sin peso', () async {
      final store = await _boot('uid_r');
      await store.logExerciseWeight('Sentadillas', 0, sets: 3, reps: 12);
      await store.logExerciseWeight('Sentadillas', 0, sets: 3, reps: 12);
      final s = store.suggestNextWeight('Sentadillas')!;
      expect(s.kg, isNull);
      expect(s.message, contains('14'));
      store.dispose();
    });

    test('por tiempo: sugiere más segundos', () async {
      final store = await _boot('uid_t');
      await store.logExerciseWeight('Plancha', 0, sets: 3, seconds: 30);
      await store.logExerciseWeight('Plancha', 0, sets: 3, seconds: 30);
      final s = store.suggestNextWeight('Plancha')!;
      expect(s.kg, isNull);
      expect(s.message, contains('35 s'));
      store.dispose();
    });

    test('con carga sigue sugiriendo kg', () async {
      final store = await _boot('uid_k');
      await store.logExerciseWeight('Press banca', 40, sets: 3, reps: 10);
      await store.logExerciseWeight('Press banca', 40, sets: 3, reps: 10);
      expect(store.suggestNextWeight('Press banca')!.kg, 42.5);
      store.dispose();
    });

    test('al terminar una sesión, lo registrado pasa a "Tu progreso"', () async {
      final store = await _boot('uid_s');
      final finished = DateTime(2026, 12, 4, 18, 30);
      final session = WorkoutSession(
        id: 's1',
        uid: 'uid_s',
        workoutId: 'gym_upper',
        workoutTitle: 'Tren superior',
        startedAt: finished.subtract(const Duration(minutes: 50)),
        status: WorkoutStatus.finished,
        finishedAt: finished,
        exercises: [
          _ex(0, 'Press banca', TrackingType.repsAndLoad, [
            _s(0, TrackingType.repsAndLoad, reps: 10, kg: 40),
            _s(1, TrackingType.repsAndLoad, reps: 8, kg: 45),
            _s(2, TrackingType.repsAndLoad, reps: 6, kg: 45, status: SeriesStatus.skipped),
          ]),
          _ex(1, 'Flexiones', TrackingType.reps, [
            _s(0, TrackingType.reps, reps: 12),
            _s(1, TrackingType.reps, reps: 15),
          ]),
          _ex(2, 'Plancha', TrackingType.duration, [
            _s(0, TrackingType.duration, dur: 40),
            _s(1, TrackingType.duration, dur: 45),
          ]),
          _ex(3, 'Sin registrar', TrackingType.reps, []),
        ],
      );
      await store.recordSessionProgress(session);

      final bench = store.exerciseWeightHistory('Press banca').single;
      expect(bench.kg, 45);
      expect(bench.reps, 8);
      expect(bench.sets, 2); // la serie omitida no cuenta

      final push = store.exerciseWeightHistory('Flexiones').single;
      expect(push.kg, 0);
      expect(push.reps, 15);

      final plank = store.exerciseWeightHistory('Plancha').single;
      expect(plank.seconds, 45);
      expect(plank.kg, 0);

      expect(store.exerciseWeightHistory('Sin registrar'), isEmpty);

      // Registrar la misma sesión dos veces no duplica.
      await store.recordSessionProgress(session);
      expect(store.exerciseWeightHistory('Press banca'), hasLength(1));
      store.dispose();
    });
  });

  group('Cronómetro (ExerciseTimer)', () {
    testWidgets('cuenta regresiva: al llegar a 0 guarda la serie con el objetivo',
        (tester) async {
      final saved = <int>[];
      var beeps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: ExerciseTimer(
              targetSeconds: 3,
              onSave: saved.add,
              onFinishedFeedback: () async => beeps++,
            ),
          ),
        ),
      ));
      expect(find.text('00:03'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      // El temporizador usa la hora real: avanza con runAsync.
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 3300)));
      await tester.pump(const Duration(milliseconds: 250));
      expect(saved, [3]);
      expect(beeps, 1);
      expect(find.text('¡Listo!'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2)); // se reinicia solo
      expect(find.text('00:03'), findsOneWidget);
    });

    testWidgets('modo libre: cuenta hacia arriba y guarda lo hecho', (tester) async {
      final saved = <int>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: ExerciseTimer(
              targetSeconds: null,
              onSave: saved.add,
              onFinishedFeedback: () async {},
            ),
          ),
        ),
      ));
      expect(find.text('cronómetro'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 2200)));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check_rounded));
      await tester.pump();
      expect(saved.single, greaterThanOrEqualTo(2));
    });
  });

  group('"Tu progreso" según tipo de ejercicio', () {
    Future<void> openSheet(WidgetTester tester, String workoutId, String exercise) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          MaterialApp(home: WorkoutDetailPage(workout: Workouts.byId(workoutId))));
      await tester.tap(find.text(exercise).first);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.ensureVisible(find.text('Guardar'));
      await tester.pump();
    }

    testWidgets('peso corporal: sin campo de peso y avisa si falta el dato',
        (tester) async {
      await openSheet(tester, 'home_fullbody', 'Sentadillas');
      expect(find.text('Peso (kg)'), findsNothing);
      expect(find.text('Repeticiones'), findsOneWidget);
      tester
          .widget<ElevatedButton>(find.ancestor(
              of: find.text('Guardar'), matching: find.byType(ElevatedButton)))
          .onPressed!();
      await tester.pump();
      expect(find.text('Escribe cuántas repeticiones hiciste.'), findsOneWidget);
    });

    testWidgets('cardio/por tiempo: cronómetro y tiempo, sin peso', (tester) async {
      await openSheet(tester, 'home_hiit', 'Jumping jacks');
      expect(find.text('Peso (kg)'), findsNothing);
      expect(find.text('Tiempo (seg)'), findsOneWidget);
      expect(find.byType(ExerciseTimer), findsOneWidget);
    });

    testWidgets('con carga: mantiene peso, series y reps', (tester) async {
      await openSheet(tester, 'gym_upper', 'Press banca');
      expect(find.text('Peso (kg)'), findsOneWidget);
      expect(find.text('Reps'), findsOneWidget);
      expect(find.byType(ExerciseTimer), findsNothing);
    });
  });
}

SessionExercise _ex(int i, String name, TrackingType t, List<SeriesEntry> series) =>
    SessionExercise(
      exerciseIndex: i,
      exerciseName: name,
      setsTarget: '3 x 10',
      pose: 'squat',
      trackingType: t,
      restSeconds: 60,
      series: series,
    );

SeriesEntry _s(int i, TrackingType t,
        {int? reps, double? kg, int? dur, SeriesStatus status = SeriesStatus.done}) =>
    SeriesEntry(
      id: 'x$i$t',
      setIndex: i,
      type: t,
      reps: reps,
      loadKg: kg,
      durationSec: dur,
      status: status,
    );

class _Auth implements AccountAuth {
  AccountIdentity? _user;
  final _ctrl = StreamController<AccountIdentity?>.broadcast();
  @override
  AccountIdentity? get current => _user;
  @override
  Stream<AccountIdentity?> get changes => _ctrl.stream;
  void signInAs(String uid) {
    _user = AccountIdentity(uid, '$uid@test.com', uid);
    _ctrl.add(_user);
  }

  @override
  Future<void> register(String n, String e, String p) async => signInAs(e);
  @override
  Future<void> signIn(String e, String p) async => signInAs(e);
  @override
  Future<void> signInWithGoogle() async => signInAs('g');
  @override
  Future<void> signOut() async {
    _user = null;
    _ctrl.add(null);
  }
}

class _Profiles implements ProfileRepository {
  @override
  Future<AccountProfile> loadOrCreate(AccountIdentity user) async =>
      AccountProfile(Profile(name: user.name), onboarded: true);
  @override
  Future<void> save(String uid, Profile profile, {required bool onboarded}) async {}
}

Future<AppStore> _boot(String uid) async {
  final auth = _Auth();
  final store = AppStore(auth: auth, profiles: _Profiles(), clearReminders: () async {});
  auth.signInAs(uid);
  await store.load();
  await Future.delayed(const Duration(milliseconds: 80));
  return store;
}

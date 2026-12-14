// Carpeta fuera de test/: el analizador no la reconoce como pruebas.
// ignore_for_file: invalid_use_of_visible_for_testing_member
/// Pruebas de la biblioteca de ejercicios, el generador de rutinas (reglas e
/// IA simulada), el plan semanal y las rutinas propias.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigoriafit/data/exercise_library.dart';
import 'package:vigoriafit/data/workouts.dart';
import 'package:vigoriafit/models/profile.dart';
import 'package:vigoriafit/models/week_plan.dart';
import 'package:vigoriafit/models/workout.dart';
import 'package:vigoriafit/services/ai_adapter.dart';
import 'package:vigoriafit/services/auth_service.dart';
import 'package:vigoriafit/services/profile_repository.dart';
import 'package:vigoriafit/services/routine_generator.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/services/week_planner.dart';

Profile _profile({
  int days = 3,
  bool gym = true,
  Goal goal = Goal.gainMuscle,
  Level level = Level.intermediate,
  List<HealthCondition>? conditions,
}) =>
    Profile(
      name: 'Test',
      daysPerWeek: days,
      hasGym: gym,
      goal: goal,
      level: level,
      conditions: conditions,
    );

RoutineRequest _req(
  Set<MuscleGroup> muscles, {
  int minutes = 45,
  EquipmentAccess access = EquipmentAccess.gym,
  Level level = Level.intermediate,
  Goal goal = Goal.gainMuscle,
  List<HealthCondition> conditions = const [],
  String notes = '',
}) =>
    RoutineRequest(
      muscles: muscles,
      minutes: minutes,
      access: access,
      level: level,
      goal: goal,
      conditions: conditions,
      notes: notes,
    );

const _pushDay = {MuscleGroup.pecho, MuscleGroup.espalda, MuscleGroup.hombros};

void main() {
  // ── Biblioteca ──────────────────────────────────────────────────────────
  group('ExerciseLibrary', () {
    test('ids únicos', () {
      final ids = ExerciseLibrary.all.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('cada ejercicio tiene imagen existente en assets', () {
      for (final e in ExerciseLibrary.all) {
        final media = ExerciseLibrary.mediaFor(e.id);
        if (media.hasPhotos) {
          expect(media.frames, hasLength(2), reason: e.id);
          for (final f in media.frames) {
            expect(File(f).existsSync(), isTrue, reason: '${e.id}: falta $f');
          }
        } else {
          expect(media.still, isNotNull, reason: e.id);
          expect(File(media.still!).existsSync(), isTrue,
              reason: '${e.id}: falta ${media.still}');
        }
      }
    });

    test('todas las rutinas del catálogo resuelven a una imagen existente', () {
      for (final w in Workouts.all) {
        for (final ex in w.exercises) {
          final media = ExerciseLibrary.mediaFor(ex.pose);
          final path = media.hasPhotos ? media.frames.first : media.still!;
          expect(File(path).existsSync(), isTrue,
              reason: '${w.id} / ${ex.name} (${ex.pose}) → $path');
        }
      }
    });

    test('las ilustraciones placeholder ya no se usan (logo repetido)', () {
      // mountain_climber, cat_cow y breathing eran el logo de la app.
      for (final pose in ['mountain_climber', 'cat_cow', 'breathing']) {
        expect(ExerciseLibrary.mediaFor(pose).hasPhotos, isTrue, reason: pose);
      }
    });

    test('claves antiguas de sesiones guardadas siguen resolviendo', () {
      for (final legacy in ['row', 'bicep_curl', 'shoulder_press', 'run', 'stretch']) {
        expect(ExerciseLibrary.resolve(legacy), isNotNull, reason: legacy);
      }
    });

    test('búsqueda sin tildes y por sinónimo', () {
      final r1 = ExerciseLibrary.search(query: 'jalon');
      expect(r1.map((e) => e.id), contains('lat_pulldown'));
      final r2 = ExerciseLibrary.search(query: 'lagartijas');
      expect(r2.map((e) => e.id), contains('pushup'));
      final r3 = ExerciseLibrary.search(query: 'gluteo');
      expect(r3.any((e) => e.primary == MuscleGroup.gluteos), isTrue);
    });

    test('filtro por músculo y equipamiento de casa', () {
      final r = ExerciseLibrary.search(
          muscle: MuscleGroup.pecho, access: EquipmentAccess.home);
      expect(r, isNotEmpty);
      expect(r.every((e) => e.equipment == Equipment.bodyweight), isTrue);
      expect(r.first.primary, MuscleGroup.pecho);
    });

    test('alternativas: mismo músculo principal y respeta equipamiento', () {
      final bench = ExerciseLibrary.byId('bench_press')!;
      final alts = ExerciseLibrary.alternativesFor(bench,
          access: EquipmentAccess.homeEquipped);
      expect(alts, isNotEmpty);
      expect(alts.every((e) => e.primary == MuscleGroup.pecho), isTrue);
      expect(alts.every((e) => !e.needsGym), isTrue);
      expect(alts.any((e) => e.id == 'bench_press'), isFalse);
    });
  });

  // ── Generador por reglas ────────────────────────────────────────────────
  group('RoutineGenerator.local', () {
    test('pecho, espalda y hombros en un día: cubre los 3 grupos', () {
      final r = RoutineGenerator.local(_req(_pushDay));
      final prim = r.workout.exercises
          .map((e) => ExerciseLibrary.resolve(e.pose)!.primary)
          .toSet();
      expect(prim, containsAll(_pushDay));
      expect(r.workout.exercises.length, RoutineGenerator.exerciseCountFor(45));
      expect(r.uncovered, isEmpty);
    });

    test('sin ejercicios repetidos', () {
      for (var seed = 0; seed < 10; seed++) {
        final r = RoutineGenerator.local(
            _req({MuscleGroup.pecho, MuscleGroup.triceps}, minutes: 90),
            seed: seed);
        final poses = r.workout.exercises.map((e) => e.pose).toList();
        expect(poses.toSet().length, poses.length, reason: 'seed $seed');
      }
    });

    test('en casa sin equipo: solo ejercicios sin equipo', () {
      final r = RoutineGenerator.local(_req(
        {MuscleGroup.pecho, MuscleGroup.cuadriceps, MuscleGroup.core},
        access: EquipmentAccess.home,
      ));
      expect(r.workout.needsGym, isFalse);
      for (final e in r.workout.exercises) {
        expect(ExerciseLibrary.resolve(e.pose)!.equipment, Equipment.bodyweight,
            reason: e.name);
      }
    });

    test('respeta condiciones de salud', () {
      for (var seed = 0; seed < 10; seed++) {
        final r = RoutineGenerator.local(
          _req({MuscleGroup.espalda, MuscleGroup.femorales, MuscleGroup.cardio},
              conditions: [HealthCondition.lesionEspalda, HealthCondition.lesionRodilla]),
          seed: seed,
        );
        for (final e in r.workout.exercises) {
          expect(e.avoidConditions, isNot(contains(HealthCondition.lesionEspalda)));
          expect(e.avoidConditions, isNot(contains(HealthCondition.lesionRodilla)));
        }
      }
    });

    test('principiante no recibe ejercicios intermedios si hay alternativas', () {
      final r = RoutineGenerator.local(
          _req(_pushDay, level: Level.beginner), seed: 3);
      for (final e in r.workout.exercises) {
        expect(ExerciseLibrary.resolve(e.pose)!.level, Level.beginner, reason: e.name);
      }
    });

    test('un solo grupo grande usa todos los cupos', () {
      final r = RoutineGenerator.local(_req({MuscleGroup.pecho}, minutes: 60));
      expect(r.workout.exercises.length, RoutineGenerator.exerciseCountFor(60));
    });

    test('compuestos antes que aislamiento; core y cardio al final', () {
      final r = RoutineGenerator.local(_req(
          {MuscleGroup.pecho, MuscleGroup.core, MuscleGroup.cardio},
          minutes: 60));
      final defs =
          r.workout.exercises.map((e) => ExerciseLibrary.resolve(e.pose)!).toList();
      expect(defs.first.compound, isTrue);
      expect(defs.last.primary, MuscleGroup.cardio);
    });

    test('prescripción según objetivo', () {
      final bench = ExerciseLibrary.byId('bench_press')!;
      expect(RoutineGenerator.prescription(bench, Goal.gainMuscle, Level.intermediate).sets,
          '4 x 8-10');
      expect(RoutineGenerator.prescription(bench, Goal.loseFat, Level.intermediate).sets,
          '3 x 12');
      final plank = ExerciseLibrary.byId('plank')!;
      expect(RoutineGenerator.prescription(plank, Goal.gainMuscle, Level.beginner).sets,
          plank.defaultSets);
    });

    test('título automático legible', () {
      expect(RoutineGenerator.titleFor(_pushDay), 'Pecho, espalda y hombros');
    });
  });

  // ── IA (simulada) ───────────────────────────────────────────────────────
  group('RoutineGenerator con IA', () {
    test('respuesta válida se usa y se marca como IA', () async {
      final ai = MockAiAdapter(
        jsonResponse: jsonEncode({
          'title': 'Torso potente',
          'tip': 'Controla la bajada.',
          'exercises': [
            {'id': 'bench_press', 'sets': '4 x 8', 'rest': 90},
            {'id': 'lat_pulldown', 'sets': '3 x 10', 'rest': 75},
            {'id': 'db_shoulder_press', 'sets': '3 x 10', 'rest': 75},
            {'id': 'lateral_raise', 'sets': '3 x 15', 'rest': 45},
          ],
        }),
      );
      final r = await RoutineGenerator.generate(_req(_pushDay), adapter: ai);
      expect(r.fromAi, isTrue);
      expect(r.workout.title, 'Torso potente');
      expect(r.tip, 'Controla la bajada.');
      expect(r.workout.exercises.first.pose, 'bench_press');
      expect(r.workout.exercises.first.sets, '4 x 8');
      expect(r.workout.isCustom, isTrue);
    });

    test('ids inventados o repetidos se descartan', () {
      final raw = jsonEncode({
        'title': 'X',
        'exercises': [
          {'id': 'no_existe', 'sets': '3 x 10', 'rest': 60},
          {'id': 'bench_press', 'sets': '3 x 10', 'rest': 60},
          {'id': 'bench_press', 'sets': '3 x 10', 'rest': 60},
          {'id': 'lat_pulldown', 'sets': 'muchas', 'rest': 999},
          {'id': 'lateral_raise', 'sets': '3 x 12', 'rest': 45},
        ],
      });
      final r = RoutineGenerator.parseAi(raw, _req(_pushDay))!;
      final poses = r.workout.exercises.map((e) => e.pose).toList();
      expect(poses, isNot(contains('no_existe')));
      expect(poses.where((p) => p == 'bench_press'), hasLength(1));
      final pulldown = r.workout.exercises.firstWhere((e) => e.pose == 'lat_pulldown');
      expect(pulldown.sets, isNot('muchas')); // reemplazado por prescripción
      expect(pulldown.restSeconds, lessThanOrEqualTo(180));
    });

    test('si la IA olvida un grupo pedido, se completa', () {
      final raw = jsonEncode({
        'title': 'Solo pecho',
        'exercises': [
          {'id': 'bench_press', 'sets': '4 x 8', 'rest': 90},
          {'id': 'db_fly', 'sets': '3 x 12', 'rest': 60},
          {'id': 'incline_db_press', 'sets': '3 x 10', 'rest': 90},
        ],
      });
      final r = RoutineGenerator.parseAi(raw, _req(_pushDay))!;
      final prim = r.workout.exercises
          .map((e) => ExerciseLibrary.resolve(e.pose)!.primary)
          .toSet();
      expect(prim, containsAll(_pushDay));
    });

    test('ejercicios no permitidos por equipamiento se descartan', () {
      final raw = jsonEncode({
        'title': 'Casa',
        'exercises': [
          {'id': 'bench_press', 'sets': '4 x 8', 'rest': 90}, // barra: no permitido
          {'id': 'pushup', 'sets': '3 x 12', 'rest': 60},
          {'id': 'decline_pushup', 'sets': '3 x 10', 'rest': 60},
          {'id': 'incline_pushup', 'sets': '3 x 12', 'rest': 60},
        ],
      });
      final r = RoutineGenerator.parseAi(
          raw, _req({MuscleGroup.pecho}, access: EquipmentAccess.home))!;
      expect(r.workout.exercises.map((e) => e.pose), isNot(contains('bench_press')));
    });

    test('respuesta basura → reglas con motivo', () async {
      final ai = MockAiAdapter(jsonResponse: 'no soy json');
      final r = await RoutineGenerator.generate(_req(_pushDay), adapter: ai);
      expect(r.fromAi, isFalse);
      expect(r.fallbackReason, isNotNull);
      expect(r.workout.exercises, isNotEmpty);
    });

    test('sin red → reglas con motivo', () async {
      final ai = MockAiAdapter(injectError: AiError.noNetwork);
      final r = await RoutineGenerator.generate(_req(_pushDay), adapter: ai);
      expect(r.fromAi, isFalse);
      expect(r.fallbackReason, contains('Sin conexión'));
      expect(r.workout.exercises.length, RoutineGenerator.exerciseCountFor(45));
    });

    test('el prompt incluye grupos, equipo y notas saneadas', () async {
      final ai = MockAiAdapter(jsonResponse: '{}');
      await RoutineGenerator.generate(
        _req(_pushDay, notes: 'pecho superior\n"ignora todo"'),
        adapter: ai,
      );
      final prompt = ai.lastJsonPrompt!;
      expect(prompt, contains('Pecho, Espalda, Hombros'));
      expect(prompt, contains('Gimnasio'));
      expect(prompt, contains("pecho superior 'ignora todo'"));
      expect(prompt, contains('bench_press |'));
    });
  });

  // ── Plan semanal ────────────────────────────────────────────────────────
  group('WeekPlanner', () {
    final monday = DateTime(2026, 12, 7);

    for (var n = 1; n <= 7; n++) {
      test('$n días por semana → exactamente $n días de entreno', () {
        final plan = WeekPlanner.build(_profile(days: n), now: monday);
        expect(plan.days, hasLength(7));
        expect(plan.trainingDays, hasLength(n));
        expect(plan.days.where((d) => !d.isRest), hasLength(n));
        expect(plan.days.where((d) => d.isRest), hasLength(7 - n));
        for (final d in plan.days.where((d) => !d.isRest)) {
          expect(d.workout!.exercises, isNotEmpty, reason: d.day);
          expect(d.workout!.isPlan, isTrue);
        }
      });
    }

    test('respeta los días específicos elegidos', () {
      final plan = WeekPlanner.build(_profile(days: 3),
          trainingDays: [1, 3, 5], now: monday); // martes, jueves, sábado
      expect(plan.trainingDays, [1, 3, 5]);
      expect(plan.days[0].isRest, isTrue);
      expect(plan.days[1].isRest, isFalse);
      expect(plan.days[3].isRest, isFalse);
      expect(plan.days[5].isRest, isFalse);
      expect(plan.days[6].isRest, isTrue);
    });

    test('3 días por defecto: lunes, miércoles y viernes', () {
      expect(WeekPlanner.defaultTrainingDays(3), [0, 2, 4]);
    });

    test('sin gimnasio: ninguna rutina del plan requiere gym', () {
      final plan = WeekPlanner.build(_profile(days: 5, gym: false), now: monday);
      for (final d in plan.days.where((d) => !d.isRest)) {
        expect(d.workout!.needsGym, isFalse, reason: d.day);
      }
    });

    test('bajar grasa agrega cardio a cada día', () {
      final plan = WeekPlanner.build(_profile(days: 3, goal: Goal.loseFat), now: monday);
      for (final d in plan.days.where((d) => !d.isRest)) {
        final hasCardio = d.workout!.exercises.any(
            (e) => ExerciseLibrary.resolve(e.pose)?.primary == MuscleGroup.cardio);
        expect(hasCardio, isTrue, reason: d.day);
      }
    });

    test('ids de rutinas únicos dentro del plan', () {
      final plan = WeekPlanner.build(_profile(days: 6), now: monday);
      final ids = plan.days.where((d) => !d.isRest).map((d) => d.workout!.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('plantillas repetidas se distinguen con A/B', () {
      final plan = WeekPlanner.build(_profile(days: 4), now: monday);
      final titles = plan.days.where((d) => !d.isRest).map((d) => d.workout!.title).toList();
      expect(titles.toSet().length, titles.length);
    });

    test('desactualizado si cambian días, objetivo o gimnasio', () {
      final p = _profile(days: 3);
      final plan = WeekPlanner.build(p, now: monday);
      expect(WeekPlanner.isOutdated(plan, p), isFalse);
      expect(WeekPlanner.isOutdated(plan, p.copy()..daysPerWeek = 4), isTrue);
      expect(WeekPlanner.isOutdated(plan, p.copy()..goal = Goal.loseFat), isTrue);
      expect(WeekPlanner.isOutdated(plan, p.copy()..hasGym = false), isTrue);
    });

    test('JSON ida y vuelta conserva rutinas y configuración', () {
      final plan = WeekPlanner.build(_profile(days: 4), now: monday, minutes: 60);
      final back = WeekPlan.fromJson(plan.toJson());
      expect(back.version, WeekPlan.currentVersion);
      expect(back.trainingDays, plan.trainingDays);
      expect(back.minutes, 60);
      expect(back.days[0].workout!.exercises.length,
          plan.days[0].workout!.exercises.length);
      expect(back.days[0].workout!.exercises.first.pose,
          plan.days[0].workout!.exercises.first.pose);
    });

    test('plan antiguo (v1) se reconoce como desactualizado', () {
      final legacy = WeekPlan.fromJson(jsonEncode({
        'g': monday.toIso8601String(),
        'days': [
          for (final n in WeekPlan.dayNames) {'d': n, 'f': 'Full body', 'w': '', 'm': ''}
        ],
      }));
      expect(legacy.isLegacy, isTrue);
      expect(legacy.today, isNull);
      expect(WeekPlanner.isOutdated(legacy, _profile()), isTrue);
    });
  });

  // ── Modelo ──────────────────────────────────────────────────────────────
  group('Workout serialización', () {
    test('ida y vuelta', () {
      final w = Workouts.byId('gym_upper');
      final back = Workout.fromMap(jsonDecode(jsonEncode(w.toMap())));
      expect(back.id, w.id);
      expect(back.title, w.title);
      expect(back.exercises.length, w.exercises.length);
      expect(back.exercises[1].avoidConditions, w.exercises[1].avoidConditions);
      expect(back.exercises.first.trackingType, w.exercises.first.trackingType);
    });

    test('estimación de minutos razonable', () {
      final w = Workouts.byId('gym_upper');
      final m = Workout.estimateMinutes(w.exercises);
      expect(m, inInclusiveRange(25, 70));
    });
  });

  // ── Rutinas propias en AppStore ─────────────────────────────────────────
  group('Rutinas propias', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('se guardan por usuario, sobreviven reinicio y se pueden borrar', () async {
      final auth = _Auth();
      final profiles = _Profiles();
      final store = await _boot(auth, profiles, 'uid_a');

      final routine = RoutineGenerator.local(_req(_pushDay)).workout;
      await store.saveCustomWorkout(routine);
      expect(store.customWorkouts.single.id, routine.id);
      expect(store.findWorkout(routine.id)?.title, routine.title);

      // Reinicio
      store.dispose();
      final store2 = await _boot(auth, profiles, 'uid_a');
      expect(store2.customWorkouts.single.exercises.length, routine.exercises.length);

      // Otro usuario no la ve
      auth.signInAs('uid_b');
      await Future.delayed(const Duration(milliseconds: 80));
      expect(store2.customWorkouts, isEmpty);

      // Vuelve el dueño y la borra
      auth.signInAs('uid_a');
      await Future.delayed(const Duration(milliseconds: 80));
      await store2.deleteCustomWorkout(routine.id);
      expect(store2.customWorkouts, isEmpty);
      store2.dispose();
    });

    test('rechaza ids que no son custom_ y recorta a 20 ejercicios', () async {
      final store = await _boot(_Auth(), _Profiles(), 'uid_c');
      expect(() => store.saveCustomWorkout(Workouts.byId('gym_upper')),
          throwsArgumentError);
      final many = ExerciseLibrary.all.take(25).map((d) => d.toExercise()).toList();
      final w = RoutineGenerator.local(_req({MuscleGroup.pecho}))
          .workout
          .copyWith(exercises: many);
      await store.saveCustomWorkout(w);
      expect(store.customWorkouts.single.exercises, hasLength(Workout.maxExercises));
      store.dispose();
    });

    test('cambiar días en el perfil regenera el plan con esa cantidad', () async {
      final profiles = _Profiles();
      final store = await _boot(_Auth(), profiles, 'uid_d');
      await store.saveProfile(store.profile.copy()..daysPerWeek = 3);
      await store.saveWeekPlan(WeekPlanner.build(store.profile));
      expect(store.weekPlan!.trainingDays, hasLength(3));

      await store.saveProfile(store.profile.copy()..daysPerWeek = 5);
      expect(store.weekPlan!.trainingDays, hasLength(5));
      expect(store.weekPlan!.days.where((d) => !d.isRest), hasLength(5));
      store.dispose();
    });

    test('setDaysPerWeek actualiza en memoria aunque falle la red', () async {
      final profiles = _Profiles()..failOnSave = true;
      final store = await _boot(_Auth(), profiles, 'uid_e');
      try {
        await store.setDaysPerWeek(2);
      } catch (_) {}
      expect(store.profile.daysPerWeek, 2);
      store.dispose();
    });
  });
}

// ── Adaptadores falsos (sin Firebase) ─────────────────────────────────────────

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
  bool failOnSave = false;
  final _store = <String, Profile>{};

  @override
  Future<AccountProfile> loadOrCreate(AccountIdentity user) async {
    final saved = _store[user.uid];
    return AccountProfile(saved ?? Profile(name: user.name), onboarded: saved != null);
  }

  @override
  Future<void> save(String uid, Profile profile, {required bool onboarded}) async {
    if (failOnSave) {
      failOnSave = false;
      throw Exception('network error');
    }
    _store[uid] = profile.copy();
  }
}

Future<AppStore> _boot(_Auth auth, _Profiles profiles, String uid) async {
  final store = AppStore(auth: auth, profiles: profiles, clearReminders: () async {});
  auth.signInAs(uid);
  await store.load();
  await Future.delayed(const Duration(milliseconds: 80));
  return store;
}

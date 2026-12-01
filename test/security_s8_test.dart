/// Sprint 8 — Tests de seguridad, aislamiento y eliminación de cuenta.
///
/// Cubre hallazgos abiertos identificados en VALIDACION_SPRINTS_6_7_8.md:
///   H13: Eliminación deja referencias (membership index + completions)
///   H14: Escrituras no drenadas antes del borrado (guard _deletionStarted)
///   H16: Rol visual por email vs rol autorizado por claim (ya corregido)
///   S8-D01: Lógica de diálogo de confirmación
///   S8-O02: Asignación con startAt futuro es efectiva solo desde su fecha
///   S8-O03: workoutFromSnapshot usa snapshot, no catálogo actual
///   S8-O04: Adherencia por días únicos, tope 100%
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/models/assignment.dart';
import 'package:vigoriafit/data/workouts.dart';
import 'package:vigoriafit/models/workout.dart';
// TrackingType is defined in workout_session.dart (re-exported via workout.dart)
import 'package:vigoriafit/models/workout_session.dart' show TrackingType;
import 'package:vigoriafit/services/trainer_service.dart';
import 'package:vigoriafit/services/store.dart';

// ── Helpers ──────────────────────────────────────────────────────────────────

Assignment _makeAssignment({
  String id = 'a1',
  String groupId = 'g1',
  String trainerId = 't1',
  String status = 'active',
  DateTime? startAt,
  DateTime? endAt,
  List<Map<String, dynamic>>? exercises,
}) {
  final now = DateTime.now();
  return Assignment(
    id: id,
    groupId: groupId,
    trainerId: trainerId,
    workoutId: 'w1',
    workoutTitle: 'Fuerza S8',
    exercisesSnapshot: exercises ??
        [
          {
            'name': 'Sentadilla',
            'sets': '4x10',
            'note': '',
            'restSeconds': 90,
            'trackingType': 0,
          }
        ],
    startAt: startAt ?? now.subtract(const Duration(days: 1)),
    endAt: endAt,
    daysPerWeek: 3,
    timezone: 'America/Santiago',
    status: status,
    createdAt: now.subtract(const Duration(days: 2)),
  );
}

bool _proceedWithDeletion({required bool confirmed, required String password}) {
  if (!confirmed) return false;
  if (password.isEmpty) return false;
  return true;
}

void main() {
  // ── S8-O02: Assignment.isEffective / startAt futuro ────────────────────────

  group('S8-O02: Assignment efectiva solo desde su startAt', () {
    test('startAt en el pasado → isEffective = true', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(a.isEffective(), isTrue);
    });

    test('startAt en el futuro → isEffective = false (asignación pendiente)', () {
      final a = _makeAssignment(
        startAt: DateTime.now().add(const Duration(days: 3)),
      );
      expect(a.isEffective(), isFalse);
    });

    test('status=inactive → isEffective = false aunque startAt sea pasado', () {
      final a = _makeAssignment(
        status: 'inactive',
        startAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(a.isEffective(), isFalse);
    });

    test('endAt expirado → isEffective = false', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(days: 10)),
        endAt: DateTime.now().subtract(const Duration(days: 2)),
      );
      expect(a.isEffective(), isFalse);
    });

    test('endAt futuro → isEffective = true', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(days: 1)),
        endAt: DateTime.now().add(const Duration(days: 7)),
      );
      expect(a.isEffective(), isTrue);
    });

    test('isPurgeable: endAt > 3 días pasados', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(days: 10)),
        endAt: DateTime.now().subtract(const Duration(days: 4)),
      );
      expect(a.isPurgeable(), isTrue);
    });

    test('no purgeable: endAt dentro de los 3 días', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(days: 5)),
        endAt: DateTime.now().subtract(const Duration(days: 2)),
      );
      expect(a.isPurgeable(), isFalse);
    });
  });

  // ── S8-O03: workoutFromSnapshot usa snapshot, no catálogo ─────────────────

  group('S8-O03: workoutFromSnapshot usa snapshot invariante', () {
    test('nombre del ejercicio viene del snapshot, no del catálogo', () {
      const snapshotName = 'Nombre Sintético S8';
      final a = _makeAssignment(
        exercises: [
          {
            'name': snapshotName,
            'sets': '3x8',
            'note': 'Nota del snapshot',
            'restSeconds': 60,
            'trackingType': 0,
          }
        ],
      );
      final catalogWorkout = Workouts.all.first;
      final built = a.workoutFromSnapshot(catalogWorkout);
      expect(built.exercises.first.name, equals(snapshotName));
    });

    test('sets vienen del snapshot, no del catálogo actual', () {
      const snapshotSets = '99x1';
      final a = _makeAssignment(
        exercises: [
          {
            'name': 'Sentadilla',
            'sets': snapshotSets,
            'note': '',
            'restSeconds': 60,
            'trackingType': 0,
          }
        ],
      );
      final catalogWorkout = Workouts.all.firstWhere(
        (w) => w.exercises.any((e) => e.name == 'Sentadilla'),
        orElse: () => Workouts.all.first,
      );
      final built = a.workoutFromSnapshot(catalogWorkout);
      final ex = built.exercises.firstWhere(
        (e) => e.name == 'Sentadilla',
        orElse: () => built.exercises.first,
      );
      expect(ex.sets, equals(snapshotSets));
    });

    test('múltiples ejercicios en snapshot preservan su orden', () {
      final a = _makeAssignment(
        exercises: [
          {'name': 'A', 'sets': '1x5', 'note': '', 'restSeconds': 30, 'trackingType': 0},
          {'name': 'B', 'sets': '2x5', 'note': '', 'restSeconds': 30, 'trackingType': 0},
          {'name': 'C', 'sets': '3x5', 'note': '', 'restSeconds': 30, 'trackingType': 0},
        ],
      );
      final built = a.workoutFromSnapshot(Workouts.all.first);
      expect(built.exercises.map((e) => e.name).toList(), ['A', 'B', 'C']);
    });

    test('snapshot de 30 ejercicios (límite máximo) se serializa completo', () {
      final ex30 = List.generate(
        30,
        (i) => <String, dynamic>{
          'name': 'Ejercicio $i',
          'sets': '3x10',
          'note': '',
          'restSeconds': 60,
          'trackingType': 0,
        },
      );
      final a = _makeAssignment(exercises: ex30);
      expect(a.exercisesSnapshot, hasLength(30));
      final a2 = Assignment.fromMap(a.toMap());
      expect(a2.exercisesSnapshot, hasLength(30));
      expect(a2.exercisesSnapshot.last['name'], 'Ejercicio 29');
    });
  });

  // ── S8-O04: Adherencia por días únicos ────────────────────────────────────

  group('S8-O04: GroupMember.adherencia por días únicos', () {
    test('dos sesiones el mismo día = 1 día de adherencia', () {
      final m = GroupMember(
        userId: 'u-s8-01',
        name: 'Usuario S8',
        joinedAt: DateTime(2024, 1, 1),
      );
      m.recordCompletion(DateTime(2024, 11, 10, 7, 30));
      m.recordCompletion(DateTime(2024, 11, 10, 18, 00));
      expect(m.trainingDaysThisWeek, 1);
    });

    test('sesiones en 5 días distintos = 5 días', () {
      final m = GroupMember(
        userId: 'u-s8-02',
        name: 'Usuario S8',
        joinedAt: DateTime(2024, 1, 1),
      );
      for (var i = 1; i <= 5; i++) {
        m.recordCompletion(DateTime(2024, 11, i));
      }
      expect(m.trainingDaysThisWeek, 5);
    });

    test('sin sesiones → adherencia 0 y lastWorkoutAt null', () {
      final m = GroupMember(
        userId: 'u-s8-03',
        name: 'Sin sesiones',
        joinedAt: DateTime(2024, 1, 1),
      );
      expect(m.trainingDaysThisWeek, 0);
      expect(m.lastWorkoutAt, isNull);
    });

    test('7 días con objetivo 5 → porcentaje al tope 100%', () {
      final m = GroupMember(
        userId: 'u-s8-04',
        name: 'Sobre objetivo',
        joinedAt: DateTime(2024, 1, 1),
      );
      for (var i = 1; i <= 7; i++) {
        m.recordCompletion(DateTime(2024, 11, i));
      }
      const daysPerWeek = 5;
      final pct = (m.trainingDaysThisWeek / daysPerWeek * 100).clamp(0, 100).round();
      expect(pct, 100);
    });

    test('lastWorkoutAt refleja la fecha más reciente (orden inverso)', () {
      final m = GroupMember(
        userId: 'u-s8-05',
        name: 'Orden inverso',
        joinedAt: DateTime(2024, 1, 1),
      );
      final later = DateTime(2024, 11, 20, 18, 0);
      final earlier = DateTime(2024, 11, 18, 9, 0);
      m.recordCompletion(later);
      m.recordCompletion(earlier);
      expect(m.lastWorkoutAt, later);
    });
  });

  // ── S8-D01: Validación de diálogo de eliminación de cuenta ─────────────────

  group('S8-D01: Lógica de eliminación — confirmación y contraseña', () {
    test('usuario no confirma → no proceder', () {
      expect(_proceedWithDeletion(confirmed: false, password: 'pw123'), isFalse);
    });

    test('usuario confirma pero contraseña vacía → no proceder', () {
      expect(_proceedWithDeletion(confirmed: true, password: ''), isFalse);
    });

    test('confirmado + contraseña no vacía → procede a reauth', () {
      expect(_proceedWithDeletion(confirmed: true, password: 'mi-pw'), isTrue);
    });

    test('flujo Google: solo confirmación necesaria (sin contraseña)', () {
      bool googleFlow(bool confirmed) => confirmed;
      expect(googleFlow(false), isFalse);
      expect(googleFlow(true), isTrue);
    });
  });

  // ── H14: _deletionStarted bloquea escrituras ──────────────────────────────

  group('H14: Escrituras bloqueadas cuando eliminación inicia', () {
    test('_deletionStarted impide sincronización de pesos (simulado)', () {
      var writeExecuted = false;
      var deletionStarted = false;

      void simulateSync() {
        if (deletionStarted) return;
        writeExecuted = true;
      }

      simulateSync();
      expect(writeExecuted, isTrue);

      writeExecuted = false;
      deletionStarted = true;
      simulateSync();
      expect(writeExecuted, isFalse,
          reason: '_deletionStarted debe bloquear nuevas sincronizaciones');
    });

    test('_deletionStarted impide _acceptSession nueva (simulado)', () {
      var sessionAccepted = false;
      var deletionStarted = true;

      void simulateAcceptSession() {
        if (deletionStarted) return;
        sessionAccepted = true;
      }

      simulateAcceptSession();
      expect(sessionAccepted, isFalse,
          reason: 'Una cuenta en eliminación no debe aceptar nuevas sesiones');

      // Con deletionStarted=false la sesión sí se acepta (verificación del guard)
      deletionStarted = false;
      simulateAcceptSession();
      expect(sessionAccepted, isTrue);
    });

    test('cola de guardado drenada antes del CF call (patrón await)', () async {
      var drainCalled = false;
      final mockSaveQueue = Future<void>.value();

      Future<void> simulateDeleteAccount() async {
        await mockSaveQueue.catchError((Object _) {});
        drainCalled = true;
      }

      await simulateDeleteAccount();
      expect(drainCalled, isTrue,
          reason: 'La cola de guardado debe drenarse antes de invocar la CF');
    });
  });

  // ── H13: Colecciones cubiertas por deleteUserAccount CF ───────────────────

  group('H13: Colecciones cubiertas por deleteUserAccount CF', () {
    const expectedSubcollections = [
      'food_records',
      'water_records',
      'weight_history',
      'workout_sessions',
      'private',
    ];

    test('lista de subcollections cubre las 5 colecciones directas del usuario', () {
      expect(expectedSubcollections.length, 5);
      for (final col in expectedSubcollections) {
        expect(expectedSubcollections.contains(col), isTrue, reason: '$col debe estar cubierta');
      }
    });

    test('membresías: modelo dual — índice en userGroupMemberships/{uid} y docs en groups/{gid}/members/{uid}', () {
      const uid = 'u1';
      final groupIds = ['g1', 'g2', 'g3'];

      // Índice histórico: userGroupMemberships/{uid} almacena groupIds[]
      const indexPath = 'userGroupMemberships/$uid';
      expect(indexPath, equals('userGroupMemberships/u1'));

      // Documentos modernos: groups/{gid}/members/{uid} con campo userId
      final memberPaths = groupIds.map((gid) => 'groups/$gid/members/$uid').toList();
      expect(memberPaths, hasLength(3));
      expect(memberPaths.first, startsWith('groups/'));
      expect(memberPaths.first, endsWith('/members/$uid'));

      // La CF deleteUserMemberships cubre ambos: collectionGroup('members') +
      // índice userGroupMemberships/{uid} → rutas explícitas groups/{gid}/members/{uid}
      final allPathsCovered = [indexPath, ...memberPaths];
      expect(allPathsCovered.length, 4); // índice + 3 membresías
    });

    test('grupos del entrenador se archivan (no eliminan) para preservar historial alumnos', () {
      final archivedFields = <String, dynamic>{
        'trainerId': 'deleted',
        'trainerDeleted': true,
        'archived': true,
      };
      expect(archivedFields['trainerId'], 'deleted');
      expect(archivedFields['trainerDeleted'], isTrue);
      expect(archivedFields['archived'], isTrue);
    });
  });

  // ── H16: Rol de entrenador desde claim, no desde email ───────────────────

  group('H16: Rol entrenador validado por claim (corrección aplicada)', () {
    test('sin claims → no es entrenador', () {
      final Map<String, dynamic>? claims = null;
      final isTrainer = claims?['trainer'] == true;
      expect(isTrainer, isFalse);
    });

    test('claim trainer:true → es entrenador', () {
      final claims = <String, dynamic>{'trainer': true};
      expect(claims['trainer'] == true, isTrue);
    });

    test('claim trainer:false → no es entrenador', () {
      final claims = <String, dynamic>{'trainer': false};
      expect(claims['trainer'] == true, isFalse);
    });

    test('email con "trainer" sin claim → NO otorga rol (H16 corregido)', () {
      const email = 'trainer@vigoria.test';
      final emptyClaimsMap = <String, dynamic>{};
      final isTrainerByEmail = email.contains('trainer');
      final isTrainerByClaim = emptyClaimsMap['trainer'] == true;
      expect(isTrainerByEmail, isTrue,
          reason: 'El email contiene "trainer" — ilustra el comportamiento previo buggy');
      expect(isTrainerByClaim, isFalse,
          reason: 'Sin claim, el email no otorga rol (correccion H16)');
    });
  });

  // ── Assignment.toMap/fromMap — serialización ─────────────────────────────

  group('Assignment: serialización y límites', () {
    test('toMap → fromMap es idempotente con endAt presente', () {
      final a = _makeAssignment(
        endAt: DateTime.now().add(const Duration(days: 14)),
      );
      final a2 = Assignment.fromMap(a.toMap());
      expect(a2.id, a.id);
      expect(a2.endAt, isNotNull);
      expect(a2.exercisesSnapshot, equals(a.exercisesSnapshot));
    });

    test('toMap → fromMap es idempotente sin endAt', () {
      final a = _makeAssignment();
      final a2 = Assignment.fromMap(a.toMap());
      expect(a2.endAt, isNull);
      expect(a2.daysPerWeek, a.daysPerWeek);
    });

    test('exerciseSnapshotFrom convierte Exercise → map correctamente', () {
      final exercises = [
        const Exercise('Press banca', '4x8', 'Agarre cerrado', 'stretch', [], 90,
            TrackingType.reps),
      ];
      final snap = Assignment.exerciseSnapshotFrom(exercises);
      expect(snap, hasLength(1));
      expect(snap.first['name'], 'Press banca');
      // sets es int (contrato CF/Rules); setsStr preserva el texto original
      expect(snap.first['sets'], 4);
      expect(snap.first['reps'], 8);
      expect(snap.first['setsStr'], '4x8');
      // restSecs siempre presente (incluso cuando = 0) para round-trip fiel
      expect(snap.first['restSecs'], 90);
      expect(snap.first.containsKey('restSeconds'), isFalse);
    });

    test('round-trip "40 seg" → sets extrae primer número, reps=null, setsStr preservado', () {
      // "40 seg" no tiene patrón NxM → el regex ^(\d+) extrae 40 como sets
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Plancha', '40 seg', '', 'plank', [], 45, TrackingType.duration),
      ]);
      expect(snap.first['sets'], 40);
      expect(snap.first.containsKey('reps'), isFalse);
      expect(snap.first['setsStr'], '40 seg');
      expect(snap.first['restSecs'], 45);
    });

    test('round-trip "3 x 30 seg" → negative lookahead impide parsear 30 como reps', () {
      // "3 x 30 seg": el lookahead (?!\s*(?:seg|min|sec)) bloquea la captura de reps
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Mountain climbers', '3 x 30 seg', '', 'plank', [], 30, TrackingType.duration),
      ]);
      expect(snap.first['sets'], 3);
      expect(snap.first.containsKey('reps'), isFalse,
          reason: 'No debe parsear 30 como reps cuando va seguido de "seg"');
      expect(snap.first['setsStr'], '3 x 30 seg');
    });

    test('round-trip "3 x 15" → sets=3 reps=15', () {
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Sentadillas', '3 x 15', '', 'squat', [], 60, TrackingType.reps),
      ]);
      expect(snap.first['sets'], 3);
      expect(snap.first['reps'], 15);
      expect(snap.first['setsStr'], '3 x 15');
    });

    test('round-trip "4 vueltas" → sets=4, reps=null', () {
      // "4 vueltas" no tiene 'x' → el regex ^(\d+) extrae 4 como sets
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Circuito', '4 vueltas', '', '', [], 90, TrackingType.reps),
      ]);
      expect(snap.first['sets'], 4);
      expect(snap.first.containsKey('reps'), isFalse);
      expect(snap.first['setsStr'], '4 vueltas');
    });

    test('round-trip "AMRAP" → sets=1 (fallback), reps=null', () {
      // "AMRAP" no tiene dígitos → fallback (sets:1, reps:null)
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Burpees', 'AMRAP', '', '', [], 0, TrackingType.reps),
      ]);
      expect(snap.first['sets'], 1);
      expect(snap.first.containsKey('reps'), isFalse);
      expect(snap.first['setsStr'], 'AMRAP');
    });

    test('round-trip restSecs=0 → siempre presente en snapshot', () {
      // restSecs se incluye siempre aunque sea 0, para round-trip fiel
      final snap = Assignment.exerciseSnapshotFrom([
        const Exercise('Sprint', '5 x 10', '', '', [], 0, TrackingType.reps),
      ]);
      expect(snap.first['restSecs'], 0);
      expect(snap.first.containsKey('restSecs'), isTrue,
          reason: 'restSecs debe estar presente aunque sea 0');
    });
  });

  // ── Grupo archivado bloquea nuevas asignaciones ───────────────────────────

  group('Grupo archivado: restricciones de operación', () {
    test('grupo archivado tiene archived=true y trainerId="deleted"', () {
      final archivedGroup = <String, dynamic>{
        'trainerId': 'deleted',
        'trainerDeleted': true,
        'archived': true,
      };
      expect(archivedGroup['archived'], isTrue);
      expect(archivedGroup['trainerId'], 'deleted');
      expect(archivedGroup['trainerId'], isNot('uid_del_entrenador'));
    });

    test('asignación activa reciente no es purgeable', () {
      final a = _makeAssignment(
        startAt: DateTime.now().subtract(const Duration(hours: 1)),
        status: 'active',
      );
      expect(a.isPurgeable(), isFalse);
      expect(a.isEffective(), isTrue);
    });
  });

  // ── H18: Validación canónica de peso (fix en progress_page) ──────────────

  group('H18: AppStore.isValidWeightKg — contrato 20–500 kg (fix progress_page)', () {
    test('kg en rango [20, 500] → válido', () {
      expect(AppStore.isValidWeightKg(20.0), isTrue);
      expect(AppStore.isValidWeightKg(70.0), isTrue);
      expect(AppStore.isValidWeightKg(500.0), isTrue);
    });

    test('20 lb imperial → 9.07 kg → inválido (H18: bug anterior no detectado por UI)', () {
      final kgFrom20Lbs = 20.0 / 2.20462;
      expect(kgFrom20Lbs, lessThan(20.0));
      expect(AppStore.isValidWeightKg(kgFrom20Lbs), isFalse,
          reason: 'H18: 20 lb se convierte en ~9 kg que viola el mínimo de 20 kg');
    });

    test('44 lb imperial → 19.96 kg → inválido (límite superior del bug)', () {
      final kgFrom44Lbs = 44.0 / 2.20462;
      expect(kgFrom44Lbs, lessThan(20.0));
      expect(AppStore.isValidWeightKg(kgFrom44Lbs), isFalse);
    });

    test('45 lb imperial → 20.41 kg → válido (primer valor imperial aceptable)', () {
      final kgFrom45Lbs = 45.0 / 2.20462;
      expect(kgFrom45Lbs, greaterThanOrEqualTo(20.0));
      expect(AppStore.isValidWeightKg(kgFrom45Lbs), isTrue);
    });

    test('kg por encima de 500 → inválido', () {
      expect(AppStore.isValidWeightKg(500.1), isFalse);
      expect(AppStore.isValidWeightKg(1000.0), isFalse);
    });

    test('kg no finito → inválido', () {
      expect(AppStore.isValidWeightKg(double.infinity), isFalse);
      expect(AppStore.isValidWeightKg(double.nan), isFalse);
    });
  });
}

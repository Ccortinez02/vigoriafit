import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/achievements.dart';
import '../data/nutrition.dart';
import '../models/exercise_log.dart';
import '../models/logs.dart';
import '../models/profile.dart';
import '../models/week_plan.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';
import '../data/workouts.dart';
import 'notifications.dart';
import 'week_planner.dart';
import 'auth_service.dart';
import 'account_preferences.dart';
import 'profile_repository.dart';
import 'firebase_profile_repository.dart';
import 'sync_state.dart';
import 'unit_system.dart';
import 'food_service.dart';
import 'water_service.dart';
import 'workout_session_service.dart';

/// Perfil remoto por UID y registros locales separados por cuenta.
class AppStore extends ChangeNotifier with WidgetsBindingObserver {
  AppStore({
    required AccountAuth auth,
    required ProfileRepository profiles,
    Future<void> Function()? clearReminders,
    WorkoutSessionService? sessionService,
    FoodService? foodService,
    WaterService? waterService,
    FirebaseFirestore? weightFirestore,
  }) : _weightFirestoreOverride = weightFirestore,
       _auth = auth,
       _profiles = profiles,
       _clearReminders =
           clearReminders ??
           (() async {
             await Notifications.cancelWorkout();
             await Notifications.cancelWater();
           }),
       sessions = sessionService ?? WorkoutSessionService(),
       foods    = foodService  ?? FoodService(),
       waters   = waterService ?? WaterService() {
    // Pure Dart store consumers may have no widget binding.
    try {
      _weightBinding = WidgetsBinding.instance;
      _weightBinding!.addObserver(this);
    } on FlutterError {
      // Foreground retry is only relevant when hosted by the Flutter UI.
    }
    foods.addListener(notifyListeners);
    waters.addListener(notifyListeners);
  }
  static final AppStore instance = AppStore(
    auth: FirebaseAccountAuth(),
    profiles: FirebaseProfileRepository(),
  );

  /// Servicio de sesiones de entrenamiento. Expuesto para que las páginas
  /// puedan suscribirse y llamar sus operaciones.
  final WorkoutSessionService sessions;

  /// Servicios de nutrición e hidratación (Sprint 5).
  final FoodService  foods;
  final WaterService waters;
  final FirebaseFirestore? _weightFirestoreOverride;
  FirebaseFirestore? get _weightFirestore => _weightFirestoreOverride ?? _firestore;
  final AccountAuth _auth;
  final ProfileRepository _profiles;
  final Future<void> Function() _clearReminders;
  StreamSubscription<AccountIdentity?>? _authSubscription;
  AccountIdentity? _account;
  AccountPreferences? _accountPrefs;
  Future<void> _transition = Future.value();
  Future<void> _reminderTransition = Future.value();
  int _epoch = 0;
  // Contador por sesión que distingue entre guardados concurrentes dentro de
  // la misma sesión (mismo epoch). Cada llamada a _saveRemoteProfile incrementa
  // este contador; los guardados tardíos verifican que siguen siendo el más nuevo
  // antes de actualizar el estado en memoria y borrar _kPendingWrite.
  int _saveGeneration = 0;
  // Cola de escrituras remotas: garantiza que las transacciones Firestore se
  // envían en el mismo orden en que se originaron y que solo hay una en vuelo
  // a la vez. Cuando una edición posterior llega a la cola, la anterior —si aún
  // no terminó— no puede ya ser la "más reciente"; al obtener su turno la compara
  // con _saveGeneration y cede sin escribir al servidor.
  Future<void> _saveQueue = Future<void>.value();
  bool _sessionInitialized = false;
  String? _sessionError;
  Future<void>? _mergeWeightsFuture;
  bool _deletionStarted = false;
  String? get sessionError => _sessionError;
  String? get currentUid => _account?.uid;

  static const _kProfile = 'brio_profile_v1';
  static const _kCustomGoals = 'brio_custom_goals_v1';
  static const _kMealBudgets = 'brio_meal_budgets_v1';
  static const _kOnboarded = 'brio_onboarded_v1';
  static const _kTheme = 'brio_theme_v1';
  static const _kUnits = 'brio_units_v1';
  static const _kMigrationVersion = 'brio_migration_v1';
  // Indica que hay una escritura remota pendiente para este UID.
  // Se establece antes del intento remoto y se borra al confirmar.
  // Permite recuperar el borrador local tras un reinicio sin sobreescribirlo.
  static const _kPendingWrite = 'brio_pending_write_v1';
  static const _kLogs = 'brio_daylogs_v1';
  static const _kWeights = 'brio_weights_v1';
  // Claves de dayKey eliminadas localmente cuya eliminación remota está pendiente.
  // Evita que un merge posterior recree entradas que el usuario borró offline.
  static const _kDeletedWeightKeys = 'brio_deleted_weight_keys_v1';
  static const _kWorkoutReminder = 'brio_reminder_workout_v1';
  static const _kRestDuration = 'brio_default_rest_seconds_v1';
  static const _kWorkoutHour = 'brio_reminder_workout_hour_v1';
  static const _kWorkoutMinute = 'brio_reminder_workout_min_v1';
  static const _kWaterReminder = 'brio_reminder_water_v1';
  static const _kWaterTimes = 'brio_water_times_v1';
  static const _kWeekPlan = 'brio_weekplan_v1';
  static const _kCustomWorkouts = 'custom_workouts_v1';
  static const _kExerciseWeights = 'brio_exercise_weights_v1';
  static const _kGroupId = 'brio_group_id_v1';
  static const _kGroupCode = 'brio_group_code_v1';
  static const _kAchievements = 'brio_achievements_v1';
  // Claves de dayKey añadidas/editadas explícitamente en este dispositivo y no
  // confirmadas aún por Firestore. Permite distinguir escrituras pendientes de
  // caché descargada, para no interpretar una caché antigua como escritura nueva.
  static const _kPendingWeightKeys = 'brio_pending_weight_keys_v1';
  // Flag que indica que al menos una sincronización con Firestore se completó.
  // Cuando remote está vacío y este flag está activo, el usuario borró todo
  // remotamente: no se re-sube la caché local.
  static const _kWeightsSyncedOnce = 'brio_weights_synced_once_v1';

  Profile _profile = Profile();
  Map<MealType, int>? _customMealBudgets;
  bool _onboarded = false;
  ThemeMode _themeMode = ThemeMode.system;
  UnitSystem _units = UnitSystem.metric;
  SyncState _profileSyncState = SyncState.idle;
  final Map<String, DayLog> _logs = {};
  final List<WeightEntry> _weights = [];
  // Claves eliminadas localmente (dayKey) cuya eliminación remota puede estar pendiente.
  final Set<String> _deletedWeightKeys = {};
  // Claves añadidas/editadas explícitamente en este dispositivo, aún no confirmadas por Firestore.
  final Set<String> _pendingWeightKeys = {};
  // Contador global de operaciones de escritura. NUNCA se resetea (ni en cambio de cuenta
  // ni en deleteWeight): garantiza que al pasar A→B→A o delete+re-add siempre se asigne
  // un número mayor que cualquier operación anterior en vuelo.
  int _writeSeq = 0;
  // Mapa dayKey → seq de la última operación enviada para esa clave.
  // Se limpia en cada cambio de cuenta (junto con _pendingWeightKeys).
  final Map<String, int> _lastWriteSeq = {};
  static const _kWeightOutbox = 'brio_weight_outbox_v1';
  final Set<String> _weightInFlight = {};
  Future<void> _weightCacheQueue = Future<void>.value();
  bool _weightsSyncedOnce = false;
  bool _weightDisposed = false;
  WidgetsBinding? _weightBinding;
  bool _workoutReminderOn = false;
  int _workoutHour = 18;
  int _workoutMinute = 0;
  bool _waterReminderOn = false;
  static const List<TimeOfDay> _defaultWaterTimes = [
    TimeOfDay(hour: 11, minute: 0),
    TimeOfDay(hour: 15, minute: 30),
    TimeOfDay(hour: 19, minute: 0),
  ];
  List<TimeOfDay> _waterTimes = List.of(_defaultWaterTimes);
  WeekPlan? _weekPlan;
  final List<Workout> _customWorkouts = [];
  final Map<String, List<ExerciseWeightEntry>> _exerciseWeights = {};
  String _localUserId = '';
  bool _isTrainer = false;
  String? _groupId;
  String? _groupCode;
  bool _loaded = false;
  Set<String> _notifiedAchievements = {};

  /// Preferencias del usuario actual. Null si no hay sesión activa.
  AccountPreferences? get currentPrefs => _accountPrefs;

  Profile get profile => _profile;
  bool get onboarded => _onboarded;
  ThemeMode get themeMode => _themeMode;
  UnitSystem get units => _units;
  SyncState get profileSyncState => _profileSyncState;
  bool get loaded => _loaded;
  List<WeightEntry> get weights => List.unmodifiable(_weights);
  // Para integration tests: permite esperar a que _mergeRemoteWeights concluya.
  Future<void>? get mergeWeightsFutureForTesting => _mergeWeightsFuture;
  bool get workoutReminderOn => _workoutReminderOn;
  int get workoutHour => _workoutHour;
  int get workoutMinute => _workoutMinute;
  bool get waterReminderOn => _waterReminderOn;
  List<TimeOfDay> get waterTimes => List.unmodifiable(_waterTimes);
  WeekPlan? get weekPlan => _weekPlan;

  /// Rutinas creadas o personalizadas por el usuario (más recientes primero).
  List<Workout> get customWorkouts => List.unmodifiable(_customWorkouts);

  /// Busca una rutina por id: propias, plan semanal y catálogo.
  Workout? findWorkout(String id) {
    for (final w in _customWorkouts) {
      if (w.id == id) return w;
    }
    for (final d in _weekPlan?.days ?? const <DayPlan>[]) {
      if (d.workout?.id == id) return d.workout;
    }
    for (final w in Workouts.all) {
      if (w.id == id) return w;
    }
    return null;
  }

  // ── Rol entrenador / grupos ──────────────────────────────────────────────
  String get localUserId => _localUserId;
  bool get isTrainer => _isTrainer;
  String? get groupId => _groupId;
  String? get groupCode => _groupCode;
  bool get inGroup => _groupId != null;

  // ── Sesión / autenticación ───────────────────────────────────────────────
  bool get authed => _account != null;
  String? get currentEmail => _account?.email;

  Future<void> load() async {
    _authSubscription ??= _auth.changes.listen((user) {
      unawaited(_acceptSession(user));
    });
    await _acceptSession(_auth.current);
  }

  Future<void> _acceptSession(AccountIdentity? user, {bool force = false}) {
    if (!force && _sessionInitialized && user?.uid == _account?.uid) {
      return _transition;
    }
    _sessionInitialized = true;
    final epoch = ++_epoch;
    _saveGeneration = 0;
    _saveQueue = Future<void>.value();
    _account = user;
    _accountPrefs = null;
    _profile = Profile();
    _customMealBudgets = null;
    _onboarded = false;
    _themeMode = ThemeMode.system;
    _units = UnitSystem.metric;
    _profileSyncState = SyncState.idle;
    _logs.clear();
    _weights.clear();
    _deletedWeightKeys.clear();
    _pendingWeightKeys.clear();
    _lastWriteSeq.clear();   // _writeSeq global no se resetea: garantía A→B→A
    _exerciseWeights.clear();
    _weekPlan = null;
    _customWorkouts.clear();
    _groupId = null;
    _groupCode = null;
    _isTrainer = false;
    _localUserId = user?.uid ?? '';
    _workoutReminderOn = false;
    _waterReminderOn = false;
    _waterTimes = List.of(_defaultWaterTimes);
    _workoutHour = 18;
    _workoutMinute = 0;
    _loaded = false;
    _notifiedAchievements = {};
    _sessionError = null;
    _deletionStarted = false;
    sessions.clearForUser();
    foods.clearForUser();
    waters.clearForUser();
    notifyListeners();
    return _transition = _restoreAccount(user, epoch);
  }

  Future<void> _restoreAccount(AccountIdentity? user, int epoch) async {
    try {
      // Notifications are a secondary service; failures must never block profile
      // recovery. R8 stripping TypeToken signatures causes crashes here on release.
      try {
        await _updateReminders(cancelOnly: true);
      } catch (notifErr) {
        debugPrint('[_restoreAccount] _updateReminders no-fatal: $notifErr');
      }
      if (epoch != _epoch) return;
      if (user != null) {
        final storage = await SharedPreferences.getInstance();
        if (epoch != _epoch) return;
        final p = AccountPreferences(storage, user.uid);
        await _weightCacheQueue.catchError((Object _) {});
        if (epoch != _epoch) return;
        _accountPrefs = p;
        _readAccountCache(p);
        await sessions.loadForUser(p);
        await foods.loadForUser(p, user.uid);
        await waters.loadForUser(p, user.uid);
        if (epoch != _epoch) return;
        await _runMigrationIfNeeded(p, user.uid);
        // Merge remote weight history (H17): won't block startup if offline.
        // No iniciar si la eliminación de cuenta ya fue solicitada.
        if (!_deletionStarted) {
          _mergeWeightsFuture = _mergeRemoteWeights(user.uid, _epoch);
          // Reconstruir historial de cargas desde sesiones remotas (instalación limpia).
          unawaited(_mergeRemoteSessionsForWeights(user.uid, _epoch));
        }
        final hasPending = p.getBool(_kPendingWrite) ?? false;
        if (!hasPending) {
          // Sin escritura pendiente: el remoto es la fuente de verdad.
          final remote = await _profiles.loadOrCreate(user);
          if (epoch != _epoch) return;
          _profile = remote.profile;
          _onboarded = remote.onboarded;
          _isTrainer = remote.trainer;
          _applyCustomGoals(p);
          await p.setString(_kProfile, _profile.toJson());
          await p.setBool(_kOnboarded, remote.onboarded);
        } else {
          // Hay un borrador pendiente de confirmar: no sobreescribir con remoto.
          // El perfil ya se cargó desde caché en _readAccountCache.
          // Intentar sincronizar el pendiente.
          _profileSyncState = SyncState.pending;
          final uid2 = user.uid;
          final snap = _profile.copy();
          final ob = _onboarded;
          // Captura generación y slot de cola antes del primer await.
          // Si el usuario edita mientras el reintento está en vuelo,
          // _saveRemoteProfile incrementará _saveGeneration; este reintento
          // detectará que ya no es el más reciente y cederá sin escribir.
          final myRetryGen = _saveGeneration;
          final priorRetry = _saveQueue;
          final retrySlot = Completer<void>();
          // Error suprimido en la cola para no contaminar el Zone si no hay
          // guardado posterior que lo observe.
          _saveQueue = retrySlot.future.catchError((_) {});
          try {
            final remote = await _profiles.loadOrCreate(user);
            if (epoch != _epoch) {
              retrySlot.complete();
              return;
            }
            _isTrainer = remote.trainer;
            // Espera a cualquier guardado anterior antes de escribir.
            await priorRetry;
            if (epoch != _epoch || myRetryGen != _saveGeneration) {
              retrySlot.complete();
              return;
            }
            // Reintenta enviar el borrador al servidor.
            await _profiles.save(uid2, snap, onboarded: ob);
            retrySlot.complete();
            if (epoch != _epoch || myRetryGen != _saveGeneration) return;
            await p.remove(_kPendingWrite);
            _profileSyncState = SyncState.confirmed;
          } catch (e) {
            if (!retrySlot.isCompleted) retrySlot.completeError(e);
            if (epoch == _epoch) _profileSyncState = SyncState.failed;
          }
        }
        if (epoch == _epoch) {
          try {
            await _updateReminders();
          } catch (e) {
            debugPrint('No se pudieron programar recordatorios: $e');
          }
        }
      }
    } catch (e, st) {
      debugPrint('[_restoreAccount] error: $e\n$st');
      if (epoch != _epoch) return;
      _sessionError =
          'No pudimos recuperar tu perfil. Revisa la conexión y vuelve a intentar.'
          '\n\n${describeProfileError(e)}';
    } finally {
      if (epoch == _epoch) {
        _loaded = true;
        notifyListeners();
      }
    }
  }

  Future<void> retryProfile() => _acceptSession(_auth.current, force: true);

  /// Detalle legible del error al leer el perfil, para poder diagnosticarlo
  /// con una captura de pantalla.
  static String describeProfileError(Object e) {
    final raw = e.toString();
    final low = raw.toLowerCase();
    final String hint;
    if (low.contains('app check') || low.contains('appcheck') || low.contains('app-check')) {
      hint = 'Firebase rechazó la app por App Check.';
    } else if (low.contains('permission-denied') || low.contains('permission_denied')) {
      hint = 'Firebase denegó el acceso (permission-denied): revisa App Check '
          '"Enforce" o las reglas de Firestore.';
    } else if (e is TimeoutException || low.contains('deadline') || low.contains('timeout')) {
      hint = 'Firebase no respondió a tiempo.';
    } else if (low.contains('unavailable') || low.contains('network')) {
      hint = 'Sin conexión con Firebase.';
    } else {
      hint = 'Error inesperado.';
    }
    final detail = raw.length > 220 ? '${raw.substring(0, 220)}…' : raw;
    return 'Detalle: $hint\n$detail';
  }

  void _readAccountCache(AccountPreferences p) {
    final pj = p.getString(_kProfile);
    if (pj != null) _profile = Profile.fromJson(pj);
    _applyCustomGoals(p);
    _applyMealBudgets(p);
    _onboarded = p.getBool(_kOnboarded) ?? false;
    _themeMode = ThemeMode.values[(p.getInt(_kTheme) ?? 0).clamp(0, 2)];
    _units = UnitSystem.values[(p.getInt(_kUnits) ?? 0).clamp(0, UnitSystem.values.length - 1)];
    _logs
      ..clear()
      ..addEntries(
        (p.getStringList(_kLogs) ?? [])
            .map(DayLog.fromJson)
            .map((l) => MapEntry(l.dateKey, l)),
      );
    _weights
      ..clear()
      ..addAll((p.getStringList(_kWeights) ?? []).map(WeightEntry.fromJson));
    _weights.sort((a, b) => a.date.compareTo(b.date));
    _deletedWeightKeys
      ..clear()
      ..addAll(p.getStringList(_kDeletedWeightKeys) ?? []);
    _pendingWeightKeys
      ..clear()
      ..addAll(p.getStringList(_kPendingWeightKeys) ?? []);
    _weightsSyncedOnce = p.getBool(_kWeightsSyncedOnce) ?? false;
    final weightState = p.getString(_kWeightOutbox);
    if (weightState != null) {
      final state = jsonDecode(weightState) as Map<String, dynamic>;
      _weights..clear()..addAll((state['weights'] as List).cast<String>().map(WeightEntry.fromJson));
      _pendingWeightKeys..clear()..addAll((state['pending'] as List).cast<String>());
      _deletedWeightKeys..clear()..addAll((state['deleted'] as List).cast<String>());
      _weightsSyncedOnce = state['syncedOnce'] == true;
    }
    for (final k in {..._pendingWeightKeys, ..._deletedWeightKeys}) {
      _lastWriteSeq[k] = ++_writeSeq;
    }
    _workoutReminderOn = p.getBool(_kWorkoutReminder) ?? false;
    _workoutHour = p.getInt(_kWorkoutHour) ?? 18;
    _workoutMinute = p.getInt(_kWorkoutMinute) ?? 0;
    _waterReminderOn = p.getBool(_kWaterReminder) ?? false;
    final rawWaterTimes = p.getStringList(_kWaterTimes);
    if (rawWaterTimes != null && rawWaterTimes.isNotEmpty) {
      final parsed = <TimeOfDay>[];
      for (final s in rawWaterTimes) {
        final parts = s.split(':');
        if (parts.length == 2) {
          final h = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          if (h != null && m != null && h >= 0 && h <= 23 && m >= 0 && m <= 59) {
            parsed.add(TimeOfDay(hour: h, minute: m));
          }
        }
      }
      _waterTimes = parsed.isNotEmpty ? parsed : List.of(_defaultWaterTimes);
    } else {
      _waterTimes = List.of(_defaultWaterTimes);
    }
    final wpj = p.getString(_kWeekPlan);
    try {
      _weekPlan = wpj != null ? WeekPlan.fromJson(wpj) : null;
    } catch (_) {
      _weekPlan = null; // formato dañado: se regenera al abrir el plan
    }
    _customWorkouts.clear();
    for (final raw in p.getStringList(_kCustomWorkouts) ?? const <String>[]) {
      try {
        final w = Workout.fromMap(jsonDecode(raw) as Map<String, dynamic>);
        if (w.isCustom && w.exercises.isNotEmpty) _customWorkouts.add(w);
      } catch (_) {
        // Ignora entradas dañadas sin perder las demás.
      }
    }
    final ewj = p.getString(_kExerciseWeights);
    _exerciseWeights.clear();
    if (ewj != null) {
      final decoded = jsonDecode(ewj) as Map<String, dynamic>;
      decoded.forEach((name, list) {
        _exerciseWeights[name] = (list as List)
            .map((e) => ExerciseWeightEntry.fromMap(e as Map<String, dynamic>))
            .toList();
      });
    }
    _groupId = p.getString(_kGroupId);
    _groupCode = p.getString(_kGroupCode);
    _notifiedAchievements =
        Set<String>.from(p.getStringList(_kAchievements) ?? []);
  }

  @override
  void dispose() {
    _weightDisposed = true;
    _weightBinding?.removeObserver(this);
    _authSubscription?.cancel();
    super.dispose();
  }

  // ── Hidratación: meta ────────────────────────────────────────────────────
  int get waterGoalMl => waters.goalMl;
  Future<void> setWaterGoalMl(int ml) => waters.setGoalMl(ml);

  // ── Rol entrenador / grupos ──────────────────────────────────────────────
  Future<void> setIsTrainer(bool value) async {
    if (value != _isTrainer) {
      throw StateError(
        'El rol de entrenador debe ser habilitado por un administrador.',
      );
    }
  }

  Future<void> setMyGroup(String groupId, String code) async {
    _groupId = groupId;
    _groupCode = code;
    notifyListeners();
    await _prefs((p) async {
      await p.setString(_kGroupId, groupId);
      await p.setString(_kGroupCode, code);
    });
    // Mantener índice de membresías para limpiar membresías históricas en deleteAccount.
    final uid = _account?.uid;
    final db = _firestore;
    if (uid != null && db != null) {
      db.collection('userGroupMemberships').doc(uid).set(
        {
          'groupIds': FieldValue.arrayUnion([groupId]),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      ).catchError((_) {});
    }
  }

  Future<void> leaveGroup() async {
    final gid = _groupId;
    _groupId = null;
    _groupCode = null;
    notifyListeners();
    await _prefs((p) async {
      await p.remove(_kGroupId);
      await p.remove(_kGroupCode);
    });
    // Actualizar índice de membresías.
    final uid = _account?.uid;
    final db = _firestore;
    if (uid != null && db != null && gid != null) {
      // Eliminar member doc antes del índice: la regla member(gid) usa
      // exists(groups/{gid}/members/{uid}). Awaitar aquí garantiza que el
      // servidor confirma la revocación antes de retornar. join_group_page.dart
      // también elimina el doc vía TrainerService.leaveGroup antes de llamar
      // a este método, por lo que el delete es idempotente (doc ya inexistente
      // → no-op exitoso). Errores se propagan al caller.
      await db.doc('groups/$gid/members/$uid').delete();
      // Actualizar índice (best-effort, no afecta la revocación de acceso).
      db.collection('userGroupMemberships').doc(uid).update({
        'groupIds': FieldValue.arrayRemove([gid]),
        'updatedAt': FieldValue.serverTimestamp(),
      }).catchError((_) {});
    }
  }

  // ── Progreso por ejercicio (sobrecarga progresiva) ─────────────────────────
  /// Historial de pesos registrados para un ejercicio, más reciente primero.
  List<ExerciseWeightEntry> exerciseWeightHistory(String exerciseName) {
    final list = _exerciseWeights[exerciseName] ?? const [];
    return list.reversed.toList();
  }

  double? lastExerciseWeight(String exerciseName) {
    final list = _exerciseWeights[exerciseName];
    if (list == null || list.isEmpty) return null;
    return list.last.kg;
  }

  Future<void> logExerciseWeight(
    String exerciseName,
    double kg, {
    int? sets,
    int? reps,
    int? seconds,
    DateTime? at,
  }) async {
    final list = _exerciseWeights.putIfAbsent(exerciseName, () => []);
    list.add(ExerciseWeightEntry(at ?? DateTime.now(), kg,
        sets: sets, reps: reps, seconds: seconds));
    if (list.length > 20) list.removeRange(0, list.length - 20);
    notifyListeners();
    await _persistExerciseWeights();
  }

  /// Corrige un registro ya guardado (por si el usuario se equivocó al
  /// tipear). Se identifica por su fecha/hora exacta, que es única por
  /// registro.
  Future<void> updateExerciseEntry(
    String exerciseName,
    DateTime date, {
    required double kg,
    int? sets,
    int? reps,
    int? seconds,
  }) async {
    final list = _exerciseWeights[exerciseName];
    if (list == null) return;
    final i = list.indexWhere((e) => e.date == date);
    if (i < 0) return;
    list[i] = ExerciseWeightEntry(date, kg, sets: sets, reps: reps, seconds: seconds);
    notifyListeners();
    await _persistExerciseWeights();
  }

  Future<void> deleteExerciseEntry(String exerciseName, DateTime date) async {
    final list = _exerciseWeights[exerciseName];
    if (list == null) return;
    list.removeWhere((e) => e.date == date);
    notifyListeners();
    await _persistExerciseWeights();
  }

  Future<void> _persistExerciseWeights() async {
    final encoded = jsonEncode(
      _exerciseWeights.map(
        (name, list) => MapEntry(name, list.map((e) => e.toMap()).toList()),
      ),
    );
    await _prefs((p) => p.setString(_kExerciseWeights, encoded));
  }

  /// Progresión automática: compara los últimos 2 registros de peso de un
  /// ejercicio y sugiere el próximo paso (sobrecarga progresiva). Devuelve
  /// null si todavía no hay suficiente historial.
  ExerciseSuggestion? suggestNextWeight(String exerciseName) {
    final all = _exerciseWeights[exerciseName]; // cronológico
    if (all == null || all.isEmpty) return null;
    // Sin carga: la progresión es por repeticiones o por tiempo.
    if (!all.last.hasLoad) return _suggestWithoutLoad(all);
    final history = all.where((e) => e.hasLoad).toList();
    if (history.length == 1) {
      return ExerciseSuggestion(
        'Registra una vez más para que te sugiera cuánto subir. 💪',
        null,
      );
    }
    final last = history.last.kg;
    final prev = history[history.length - 2].kg;
    final step = last >= 10 ? 2.5 : 1.0;
    if (last > prev) {
      return ExerciseSuggestion(
        'Subiste a ${_fmtKg(last)} kg. Mantén ese peso una vez más antes de volver a subir.',
        last,
      );
    }
    final next = last + step;
    return ExerciseSuggestion(
      'Llevas ${_fmtKg(last)} kg. Prueba con ${_fmtKg(next)} kg la próxima vez. 📈',
      next,
    );
  }

  String _fmtKg(double kg) =>
      kg == kg.roundToDouble() ? kg.toInt().toString() : kg.toStringAsFixed(1);

  ExerciseSuggestion? _suggestWithoutLoad(List<ExerciseWeightEntry> all) {
    final last = all.last;
    if (last.isTimed) {
      final timed = all.where((e) => e.isTimed).toList();
      final sec = last.seconds!;
      if (timed.length < 2) {
        return ExerciseSuggestion(
            'Registra una vez más para ver cómo progresas. ⏱️', null);
      }
      final prev = timed[timed.length - 2].seconds!;
      if (sec > prev) {
        return ExerciseSuggestion(
            'Subiste a ${formatSeconds(sec)}. Repite ese tiempo una vez más antes de subir.',
            null);
      }
      final step = sec >= 300 ? 60 : (sec >= 60 ? 10 : 5);
      return ExerciseSuggestion(
          'Llevas ${formatSeconds(sec)}. Prueba con ${formatSeconds(sec + step)} la próxima vez. 📈',
          null);
    }
    if (last.reps != null) {
      final repsOnly = all.where((e) => !e.hasLoad && e.reps != null).toList();
      if (repsOnly.length < 2) {
        return ExerciseSuggestion(
            'Registra una vez más para ver cómo progresas. 💪', null);
      }
      final r = last.reps!;
      final prev = repsOnly[repsOnly.length - 2].reps!;
      if (r > prev) {
        return ExerciseSuggestion(
            'Subiste a $r repeticiones. Consolida antes de agregar más.', null);
      }
      return ExerciseSuggestion(
          'Llevas $r repeticiones. Prueba con ${r + 2} la próxima vez. 📈', null);
    }
    return null;
  }

  /// Pasa lo registrado en una sesión terminada al historial de progreso de
  /// cada ejercicio ("Tu progreso"): con carga guarda la serie más pesada;
  /// sin carga, las repeticiones máximas; por tiempo, el tiempo máximo.
  Future<void> recordSessionProgress(WorkoutSession session) async {
    var changed = false;
    final at = session.finishedAt ?? DateTime.now();
    for (final ex in session.exercises) {
      final done = ex.series.where((s) => s.status == SeriesStatus.done).toList();
      if (done.isEmpty) continue;
      final list = _exerciseWeights.putIfAbsent(ex.exerciseName, () => []);
      // Evita duplicar si ya se registró esta sesión.
      if (list.any((e) => e.date == at)) continue;
      ExerciseWeightEntry entry;
      switch (ex.trackingType) {
        case TrackingType.duration:
          final secs = done.map((s) => s.durationSec ?? 0).fold<int>(0, (a, b) => max(a, b));
          if (secs <= 0) continue;
          entry = ExerciseWeightEntry(at, 0, sets: done.length, seconds: secs);
        case TrackingType.repsAndLoad:
          final loaded = done.where((s) => (s.loadKg ?? 0) > 0).toList();
          if (loaded.isNotEmpty) {
            loaded.sort((a, b) => b.loadKg!.compareTo(a.loadKg!));
            final top = loaded.first;
            entry = ExerciseWeightEntry(at, top.loadKg!,
                sets: done.length, reps: top.reps);
            break;
          }
          final reps = done.map((s) => s.reps ?? 0).fold<int>(0, (a, b) => max(a, b));
          if (reps <= 0) continue;
          entry = ExerciseWeightEntry(at, 0, sets: done.length, reps: reps);
        case TrackingType.reps:
          final reps = done.map((s) => s.reps ?? 0).fold<int>(0, (a, b) => max(a, b));
          if (reps <= 0) continue;
          entry = ExerciseWeightEntry(at, 0, sets: done.length, reps: reps);
      }
      list.add(entry);
      if (list.length > 20) list.removeRange(0, list.length - 20);
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await _persistExerciseWeights();
  }

  // ── Recordatorios ────────────────────────────────────────────────────────
  Future<void> _updateReminders({bool cancelOnly = false}) {
    final epoch = _epoch;
    final workout = !cancelOnly && _workoutReminderOn;
    final water = !cancelOnly && _waterReminderOn;
    final hour = _workoutHour;
    final minute = _workoutMinute;
    final wTimes = List<TimeOfDay>.of(_waterTimes);
    // Serialize platform calls: a previous account cannot schedule after logout.
    return _reminderTransition = _reminderTransition.catchError((_) {}).then((
      _,
    ) async {
      if (epoch != _epoch) return;
      await _clearReminders();
      if (epoch != _epoch) return;
      if (workout) await Notifications.scheduleWorkout(hour, minute);
      if (epoch != _epoch) return;
      if (water) await Notifications.scheduleWater(wTimes);
    });
  }

  Future<void> setWorkoutReminder(bool on, {int? hour, int? minute}) async {
    final epoch = _epoch;
    _workoutReminderOn = on;
    if (hour != null) _workoutHour = hour;
    if (minute != null) _workoutMinute = minute;
    final savedHour = _workoutHour;
    final savedMinute = _workoutMinute;
    notifyListeners();
    await _prefs((p) async {
      await p.setBool(_kWorkoutReminder, on);
      await p.setInt(_kWorkoutHour, savedHour);
      await p.setInt(_kWorkoutMinute, savedMinute);
    });
    if (epoch == _epoch) await _updateReminders();
  }

  Future<void> setWaterReminder(bool on, {List<TimeOfDay>? times}) async {
    final epoch = _epoch;
    _waterReminderOn = on;
    if (times != null && times.isNotEmpty) {
      _waterTimes = List.of(times.take(6));
    }
    final savedTimes = _waterTimes
        .map((t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}')
        .toList();
    notifyListeners();
    await _prefs((p) async {
      await p.setBool(_kWaterReminder, on);
      await p.setStringList(_kWaterTimes, savedTimes);
    });
    if (epoch == _epoch) await _updateReminders();
  }

  // ── Plan semanal ─────────────────────────────────────────────────────────
  Future<void> saveWeekPlan(WeekPlan plan) async {
    _weekPlan = plan;
    notifyListeners();
    await _prefs((p) => p.setString(_kWeekPlan, plan.toJson()));
  }

  /// Reemplaza la rutina de un día del plan (0 = lunes). null = descanso.
  Future<void> updatePlanDay(int dayIndex, Workout? workout) async {
    final plan = _weekPlan;
    if (plan == null || dayIndex < 0 || dayIndex >= plan.days.length) return;
    final day = plan.days[dayIndex];
    final updated = workout == null
        ? DayPlan(day.day, 'Descanso',
            'Camina 20-30 min o estira suave. Recuperarte también es entrenar.',
            day.mealTip)
        : day.withWorkout(workout);
    final next = plan.copyWithDay(dayIndex, updated);
    await saveWeekPlan(WeekPlan(
      next.generatedAt,
      next.days,
      version: next.version,
      trainingDays: [
        for (var i = 0; i < next.days.length; i++)
          if (!next.days[i].isRest) i,
      ],
      minutes: next.minutes,
      accessIndex: next.accessIndex,
      signature: next.signature,
    ));
  }

  // ── Rutinas propias ──────────────────────────────────────────────────────
  Future<void> _persistCustomWorkouts() => _prefs((p) => p.setStringList(
        _kCustomWorkouts,
        _customWorkouts.map((w) => jsonEncode(w.toMap())).toList(),
      ));

  /// Crea o actualiza una rutina propia (id con prefijo `custom_`).
  Future<void> saveCustomWorkout(Workout workout) async {
    if (!workout.isCustom) {
      throw ArgumentError('Las rutinas propias deben tener id custom_.');
    }
    if (workout.exercises.isEmpty) {
      throw ArgumentError('La rutina necesita al menos un ejercicio.');
    }
    final trimmed = workout.exercises.length > Workout.maxExercises
        ? workout.copyWith(
            exercises: workout.exercises.sublist(0, Workout.maxExercises))
        : workout;
    _customWorkouts.removeWhere((w) => w.id == trimmed.id);
    _customWorkouts.insert(0, trimmed);
    notifyListeners();
    await _persistCustomWorkouts();
  }

  Future<void> deleteCustomWorkout(String id) async {
    _customWorkouts.removeWhere((w) => w.id == id);
    notifyListeners();
    await _persistCustomWorkouts();
  }

  Future<String?> register(String name, String email, String password) async {
    if (name.trim().isEmpty) return 'Escribe tu nombre.';
    try {
      await _auth.register(name.trim(), email.trim(), password);
      await _acceptSession(_auth.current);
      return null;
    } catch (error) {
      return accountError(error);
    }
  }

  Future<String?> login(String email, String password) async {
    try {
      await _auth.signIn(email.trim(), password);
      await _acceptSession(_auth.current);
      return null;
    } catch (error) {
      return accountError(error);
    }
  }

  Future<String?> loginWithGoogle() async {
    try {
      await _auth.signInWithGoogle();
      await _acceptSession(_auth.current);
      return null;
    } catch (error) {
      return accountError(error);
    }
  }

  Future<void> logout() async {
    await _auth.signOut();
    await _acceptSession(null);
  }

  /// Paso 3 del Sprint 2: migración segura e idempotente.
  ///
  /// Versión actual: 1.
  /// Lógica: registra que ya se ejecutó la verificación para este UID.
  /// No migra datos de propietario incierto (claves antiguas `brio_*`):
  /// esas claves se conservan sin tocar hasta que el propietario sea
  /// verificado fuera de la app. Este mecanismo garantiza idempotencia:
  /// si se interrumpe y se reanuda, no duplica datos.
  static const int _migrationCurrentVersion = 1;

  Future<void> _runMigrationIfNeeded(AccountPreferences p, String uid) async {
    final done = p.getInt(_kMigrationVersion) ?? 0;
    if (done >= _migrationCurrentVersion) return;

    // Verificación: ¿hay claves antiguas `brio_*` sin UID asociado?
    // Por política del Sprint 2, no se asignan al usuario actual porque
    // no es posible verificar la propiedad con certeza.
    // Se marca la migración como completada sin mover datos ambiguos.
    await p.setInt(_kMigrationVersion, _migrationCurrentVersion);
  }

  Future<void> _prefs(Future<void> Function(AccountPreferences p) fn) async {
    final p = _accountPrefs;
    if (p == null || !authed) throw StateError('No hay una sesión lista.');
    await fn(p);
  }

  // ── Perfil / onboarding ──────────────────────────────────────────────────
  Future<void> completeOnboarding(Profile profile) async {
    await _saveRemoteProfile(profile, onboarded: true);
  }

  Future<void> saveProfile(Profile profile) async {
    await _saveRemoteProfile(profile, onboarded: _onboarded);
    await _refreshWeekPlanIfOutdated();
  }

  /// Si el perfil cambió (días por semana, objetivo, nivel, gimnasio o
  /// condiciones), regenera el plan para que coincida, conservando la
  /// duración y los días elegidos cuando la cantidad no cambió.
  Future<void> _refreshWeekPlanIfOutdated() async {
    final plan = _weekPlan;
    if (plan == null || !WeekPlanner.isOutdated(plan, _profile)) return;
    final keepDays = !plan.isLegacy &&
        plan.trainingDays.length == _profile.daysPerWeek;
    final next = WeekPlanner.build(
      _profile,
      trainingDays: keepDays ? plan.trainingDays : null,
      minutes: plan.isLegacy ? null : plan.minutes,
    );
    try {
      await saveWeekPlan(next);
    } catch (_) {}
  }

  /// Actualiza los días de entreno por semana. Se aplica en memoria de
  /// inmediato (para que el plan semanal y el perfil coincidan aunque no haya
  /// red) y luego se sincroniza; si la sincronización falla queda pendiente.
  Future<void> setDaysPerWeek(int days) async {
    final n = days.clamp(1, 7);
    if (_profile.daysPerWeek == n) return;
    final updated = _profile.copy()..daysPerWeek = n;
    _profile = updated;
    notifyListeners();
    await _saveRemoteProfile(updated.copy(), onboarded: _onboarded);
  }

  void _applyCustomGoals(AccountPreferences p) {
    final raw = p.getString(_kCustomGoals);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      _profile.customKcal = m['kcal'] as int?;
      _profile.customProtein = m['protein'] as int?;
      _profile.customCarbs = m['carbs'] as int?;
      _profile.customFat = m['fat'] as int?;
    } catch (_) {}
  }

  /// Guarda metas nutricionales personalizadas de forma instantánea en caché
  /// local por usuario, sin depender de reglas de health_profile en Firestore.
  Future<void> saveCustomNutritionGoals({
    int? kcal,
    int? protein,
    int? carbs,
    int? fat,
  }) async {
    final updated = _profile.copy()
      ..customKcal = kcal
      ..customProtein = protein
      ..customCarbs = carbs
      ..customFat = fat;
    _profile = updated;
    notifyListeners();

    final cache = _accountPrefs;
    if (cache != null) {
      if (kcal == null && protein == null && carbs == null && fat == null) {
        await cache.remove(_kCustomGoals);
      } else {
        await cache.setString(
          _kCustomGoals,
          jsonEncode({
            'kcal': ?kcal,
            'protein': ?protein,
            'carbs': ?carbs,
            'fat': ?fat,
          }),
        );
      }
      await cache.setString(_kProfile, updated.toJson());
    }
  }

  void _applyMealBudgets(AccountPreferences p) {
    final raw = p.getString(_kMealBudgets);
    if (raw == null) {
      _customMealBudgets = null;
      return;
    }
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final parsed = <MealType, int>{};
      for (final type in MealType.values) {
        final v = m[type.name];
        if (v is int && v >= 0) parsed[type] = v;
      }
      _customMealBudgets = parsed.isEmpty ? null : parsed;
    } catch (_) {
      _customMealBudgets = null;
    }
  }

  /// Meta calórica para cada horario de comida (personalizada o proporcional al objetivo diario).
  int mealKcalGoal(MealType type) {
    final custom = _customMealBudgets;
    if (custom != null && custom.containsKey(type)) {
      return custom[type]!;
    }
    final total = _profile.dailyKcal;
    final b = (total * 0.25).round();
    final l = (total * 0.35).round();
    final d = (total * 0.30).round();
    final s = (total - b - l - d).clamp(0, total);
    return switch (type) {
      MealType.desayuno => b,
      MealType.almuerzo => l,
      MealType.cena => d,
      MealType.snack => s,
    };
  }

  Future<void> saveMealKcalBudgets(Map<MealType, int>? budgets) async {
    if (budgets == null) {
      _customMealBudgets = null;
    } else {
      _customMealBudgets = Map<MealType, int>.from(budgets);
    }
    notifyListeners();

    final cache = _accountPrefs;
    if (cache != null) {
      if (budgets == null) {
        await cache.remove(_kMealBudgets);
      } else {
        await cache.setString(
          _kMealBudgets,
          jsonEncode({for (final e in budgets.entries) e.key.name: e.value}),
        );
      }
    }
  }

  Future<void> _saveRemoteProfile(
    Profile profile, {
    required bool onboarded,
  }) async {
    final uid = currentUid;
    final epoch = _epoch;
    // Captura la generación ANTES de cualquier await, de modo que si otro
    // guardado comienza mientras éste está en vuelo, myGeneration < _saveGeneration.
    final myGeneration = ++_saveGeneration;
    final cache = _accountPrefs;
    if (uid == null || cache == null || !_loaded || _sessionError != null) {
      throw StateError('No hay una sesión lista.');
    }
    final snapshot = profile.copy();

    // Guarda localmente primero para preservar el borrador ante errores.
    await cache.setString(_kProfile, snapshot.toJson());
    await cache.setBool(_kOnboarded, onboarded);
    // Marca la escritura como pendiente ANTES del intento remoto.
    // Si la app se reinicia antes de la confirmación, _restoreAccount
    // detectará el flag y no sobreescribirá el borrador con el remoto.
    await cache.setBool(_kPendingWrite, true);

    // Verifica epoch después de los awaits de escritura local: la cuenta puede
    // haber cambiado mientras SharedPreferences escribía.
    if (epoch != _epoch) throw StateError('La sesión cambió durante el guardado.');

    // Guard rápido: si una edición más nueva ya comenzó durante las escrituras
    // locales, no hace falta ni entrar en la cola.
    if (myGeneration != _saveGeneration) return;

    _profileSyncState = SyncState.saving;
    notifyListeners();

    // Cola de escrituras por sesión: serializa las transacciones Firestore.
    // Cada guardado encola su Future y espera al anterior antes de escribir.
    // Al obtener su turno, revalida la generación: si ya hay un guardado
    // posterior en espera, cede sin enviar datos viejos al servidor.
    final priorSave = _saveQueue;
    final mySlot = Completer<void>();
    // La cola almacena el future con el error ya suprimido: si ningún guardado
    // posterior llega a esperar, el error no se propaga al Zone. El slot interno
    // (mySlot) sigue teniendo el error para que el catch a continuación lo reenvíe.
    _saveQueue = mySlot.future.catchError((_) {});

    // Espera a que el guardado anterior complete (éxito o error suprimido).
    await priorSave;

    // Revalidar tras la espera: puede que llegara una edición más nueva.
    if (epoch != _epoch) {
      mySlot.complete();
      throw StateError('La sesión cambió durante el guardado.');
    }
    if (myGeneration != _saveGeneration) {
      // Un guardado más reciente ya ocupa la cola — ceder sin escribir al servidor.
      mySlot.complete();
      return;
    }

    try {
      await _profiles.save(uid, snapshot, onboarded: onboarded);
      mySlot.complete();
    } on StateError catch (e) {
      // La sesión cambió o el perfil aún no existe en el servidor.
      mySlot.completeError(e);
      if (epoch == _epoch) {
        _profileSyncState = SyncState.failed;
        notifyListeners();
      }
      rethrow;
    } catch (e) {
      mySlot.completeError(e);
      if (epoch == _epoch) {
        final isPermission = e.toString().contains('PERMISSION_DENIED') ||
            e.toString().contains('permission-denied');
        _profileSyncState =
            isPermission ? SyncState.rejected : SyncState.failed;
        notifyListeners();
      }
      rethrow;
    }

    if (epoch != _epoch) {
      throw StateError('La sesión cambió durante el guardado.');
    }

    if (myGeneration != _saveGeneration) return;

    _profile = snapshot;
    _onboarded = onboarded;
    _profileSyncState = SyncState.confirmed;
    if (_weights.isEmpty && onboarded) {
      _weights.add(WeightEntry(DateTime.now(), snapshot.weightKg));
    }
    final weights = _weights.map((e) => e.toJson()).toList();
    await cache.setStringList(_kWeights, weights);
    // Borra el flag de escritura pendiente: el servidor confirmó.
    await cache.remove(_kPendingWrite);
    if (epoch == _epoch) notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    await _prefs((p) => p.setInt(_kTheme, mode.index));
  }

  Future<void> setUnits(UnitSystem system) async {
    _units = system;
    notifyListeners();
    await _prefs((p) => p.setInt(_kUnits, system.index));
  }

  /// Reinicia el estado sync del perfil a idle, por ejemplo tras un reintento.
  void clearProfileSyncState() {
    _profileSyncState = SyncState.idle;
    notifyListeners();
  }

  // ── Registros diarios ────────────────────────────────────────────────────
  DayLog logFor(DateTime d) {
    final k = dayKey(d);
    return _logs[k] ?? DayLog(k);
  }

  DayLog get today => logFor(DateTime.now());

  Future<void> _saveLog(DayLog log) async {
    _logs[log.dateKey] = log;
    notifyListeners();
    await _prefs(
      (p) =>
          p.setStringList(_kLogs, _logs.values.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> addWater([int delta = 1]) async {
    final log = today;
    log.water = (log.water + delta).clamp(0, 30);
    await _saveLog(log);
  }

  Future<void> toggleWorkoutDone(String workoutId) async {
    final log = today;
    if (log.workouts.contains(workoutId)) {
      log.workouts.remove(workoutId);
    } else {
      log.workouts.add(workoutId);
    }
    await _saveLog(log);
  }

  bool isWorkoutDoneToday(String id) => today.workouts.contains(id);

  int get defaultRestSeconds => _accountPrefs?.getInt(_kRestDuration) ?? 60;
  Future<void> setDefaultRestSeconds(int seconds) async {
    await _prefs((p) => p.setInt(_kRestDuration, seconds));
    notifyListeners();
  }

  Future<void> addFood(FoodEntry entry) async {
    final log = today;
    log.foods.add(entry);
    await _saveLog(log);
  }

  Future<void> removeFood(int index) async {
    final log = today;
    if (index >= 0 && index < log.foods.length) {
      log.foods.removeAt(index);
      await _saveLog(log);
    }
  }

  int get kcalToday => today.kcal;
  int get proteinToday => today.protein;

  // ── Peso ─────────────────────────────────────────────────────────────────
  static bool isValidWeightKg(double kg) =>
      kg.isFinite && kg >= 20 && kg <= 500;

  Future<void> addWeight(double kg) async {
    if (!isValidWeightKg(kg)) {
      throw ArgumentError('Peso inválido: $kg (debe estar entre 20 y 500 kg)');
    }
    final k = dayKey(DateTime.now());
    _weights.removeWhere((w) => dayKey(w.date) == k);
    _weights.add(WeightEntry(DateTime.now(), kg));
    _weights.sort((a, b) => a.date.compareTo(b.date));
    _deletedWeightKeys.remove(k);
    _pendingWeightKeys.add(k);
    _lastWriteSeq[k] = ++_writeSeq;
    await _persistWeightChange(kg);
  }

  Future<void> _persistWeightChange(double? profileKg) async {
    final epoch = _epoch;
    final cache = _accountPrefs;
    if (cache == null) throw StateError('No hay una sesión lista.');
    await _persistWeightOutbox();
    if (epoch != _epoch || _weightDisposed) throw StateError('La sesión cambió.');
    _flushWeightOutbox();
    if (profileKg != null) {
      final updated = _profile.copy()..weightKg = profileKg;
      _profile = updated;
      notifyListeners();
      // saveProfile conserva el borrador y pendingWrite si falla la red.
      await saveProfile(updated);
    } else {
      notifyListeners();
    }
  }

  /// Returns the Firestore instance if Firebase is initialized, null otherwise.
  /// Prevents crashes in tests or when Firebase is not yet set up.
  FirebaseFirestore? get _firestore {
    try {
      return FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  /// One durable snapshot avoids restoring a pending key with an older value.
  /// Legacy keys remain mirrored for compatibility with existing installations.
  Future<void> _persistWeightOutbox() {
    final cache = _accountPrefs;
    if (cache == null) return Future<void>.value();
    final weights = _weights.map((w) => w.toJson()).toList();
    final pending = _pendingWeightKeys.toList();
    final deleted = _deletedWeightKeys.toList();
    final synced = _weightsSyncedOnce;
    final snapshot = jsonEncode({'weights': weights, 'pending': pending,
      'deleted': deleted, 'syncedOnce': synced});
    final next = _weightCacheQueue.catchError((Object _) {}).then((_) async {
      if (!await cache.setString(_kWeightOutbox, snapshot)) {
        throw StateError('No se pudo guardar el historial pendiente.');
      }
      await cache.setStringList(_kWeights, weights);
      await cache.setStringList(_kPendingWeightKeys, pending);
      await cache.setStringList(_kDeletedWeightKeys, deleted);
      await cache.setBool(_kWeightsSyncedOnce, synced);
    });
    _weightCacheQueue = next;
    return next;
  }

  bool _weightSessionIsCurrent(String uid, int epoch) =>
      !_weightDisposed && !_deletionStarted && _epoch == epoch && _account?.uid == uid;

  /// Retry retained operations on foreground/login, including failed deletes.
  /// The SDK itself retains writes while its network is temporarily unavailable.
  Future<void> syncWeightHistory() async {
    final uid = _account?.uid;
    if (uid == null || _weightDisposed || _deletionStarted) return;
    await _mergeRemoteWeights(uid, _epoch);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(syncWeightHistory());
  }

  /// At most one remote operation per UID/day. Intermediate edits are coalesced
  /// to the latest durable intent; an old completion cannot acknowledge it.
  void _flushWeightOutbox() {
    final uid = _account?.uid;
    final db = _weightFirestore;
    if (uid == null || db == null || !_weightSessionIsCurrent(uid, _epoch)) return;
    for (final k in {..._pendingWeightKeys, ..._deletedWeightKeys}) {
      final path = 'users/$uid/weight_history/$k';
      if (!_weightInFlight.add(path)) continue;
      final epoch = _epoch;
      final seq = _lastWriteSeq.putIfAbsent(k, () => ++_writeSeq);
      final deleting = _deletedWeightKeys.contains(k);
      final entries = _weights.where((w) => dayKey(w.date) == k);
      if (!deleting && entries.isEmpty) { _weightInFlight.remove(path); continue; }
      final entry = deleting ? null : entries.first;
      unawaited(_sendWeightOperation(db, uid, epoch, k, path, seq, entry));
    }
  }

  Future<void> _sendWeightOperation(FirebaseFirestore db, String uid, int epoch,
      String k, String path, int seq, WeightEntry? entry) async {
    try {
      // Never send an intent whose durable snapshot is still being written.
      await _weightCacheQueue;
      if (!_weightSessionIsCurrent(uid, epoch) || _lastWriteSeq[k] != seq) return;
      final ref = db.collection('users').doc(uid).collection('weight_history').doc(k);
      if (entry == null) {
        await ref.delete();
      } else {
        await ref.set({'kg': entry.kg, 'date': Timestamp.fromDate(entry.date), 'uid': uid});
      }
      if (!_weightSessionIsCurrent(uid, epoch) || _lastWriteSeq[k] != seq) return;
      _pendingWeightKeys.remove(k);
      _deletedWeightKeys.remove(k);
      // Retain the sequence so an older read cannot overwrite this confirmed edit.
      await _persistWeightOutbox();
    } catch (_) {
      // Retain the durable intent for the next explicit/foreground/login retry.
    } finally {
      _weightInFlight.remove(path);
      if (!_weightDisposed && _account?.uid == uid &&
          (_epoch != epoch || _lastWriteSeq[k] != seq)) {
        _flushWeightOutbox();
      }
    }
  }

  Future<void> _mergeRemoteWeights(String uid, int sessionEpoch) async {
    final db = _weightFirestore;
    if (db == null || !_weightSessionIsCurrent(uid, sessionEpoch)) return;
    final readSeq = _writeSeq;
    final pendingAtRead = {..._pendingWeightKeys, ..._deletedWeightKeys};
    try {
      final cutoff = DateTime.now().subtract(const Duration(days: 365));
      final snap = await db.collection('users').doc(uid).collection('weight_history')
          .where('date', isGreaterThan: Timestamp.fromDate(cutoff))
          .get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 15));
      if (!_weightSessionIsCurrent(uid, sessionEpoch)) return;
      final local = {for (final w in _weights) dayKey(w.date): w};
      final merged = <String, WeightEntry>{};
      for (final doc in snap.docs) {
        final data = doc.data();
        final kg = (data['kg'] as num?)?.toDouble();
        final date = data['date'];
        if (kg != null && isValidWeightKg(kg) && date is Timestamp) {
          merged[doc.id] = WeightEntry(date.toDate(), kg);
        }
      }
      // Migrate legacy cache even if a previous partial upload populated remote.
      // Existing remote values win unless the local entry is explicitly pending.
      if (!_weightsSyncedOnce) {
        for (final e in local.entries) {
          if (!e.value.date.isBefore(cutoff) && !merged.containsKey(e.key) &&
              !_deletedWeightKeys.contains(e.key)) {
            _pendingWeightKeys.add(e.key);
            _lastWriteSeq.putIfAbsent(e.key, () => ++_writeSeq);
          }
        }
      }
      for (final e in local.entries) {
        if (e.value.date.isBefore(cutoff) || _pendingWeightKeys.contains(e.key) ||
            pendingAtRead.contains(e.key) || (_lastWriteSeq[e.key] ?? 0) > readSeq) {
          merged[e.key] = e.value;
        }
      }
      for (final k in {..._deletedWeightKeys, ...pendingAtRead, ..._lastWriteSeq.keys}) {
        if (_deletedWeightKeys.contains(k) ||
            (!local.containsKey(k) && (pendingAtRead.contains(k) || (_lastWriteSeq[k] ?? 0) > readSeq))) {
          merged.remove(k);
        }
      }
      // No await between taking the latest local state and applying the merge.
      _weights..clear()..addAll(merged.values);
      _weights.sort((a, b) => a.date.compareTo(b.date));
      _weightsSyncedOnce = true;
      await _persistWeightOutbox();
      if (!_weightSessionIsCurrent(uid, sessionEpoch)) return;
      notifyListeners();
    } catch (_) {
      // A failed read must not prevent replaying durable writes/deletes.
    } finally {
      if (_weightSessionIsCurrent(uid, sessionEpoch)) _flushWeightOutbox();
    }
  }

  /// Carga sesiones remotas y reconstruye el historial de cargas por ejercicio.
  ///
  /// Permite recuperar el historial completo de progresión desde una instalación
  /// limpia o un dispositivo nuevo sin SharedPreferences preexistentes.
  /// Se llama en background al iniciar sesión; errores de red no bloquean el arranque.
  Future<void> _mergeRemoteSessionsForWeights(
      String uid, int sessionEpoch) async {
    final db = _firestore;
    if (db == null) return;
    if (_deletionStarted || _epoch != sessionEpoch) return;
    try {
      await sessions.fetchRemoteHistory(uid, db);
      if (_deletionStarted || _epoch != sessionEpoch) return;

      final remoteWeights =
          WorkoutSessionService.extractExerciseWeights(sessions.history);
      if (remoteWeights.isEmpty) return;
      if (_deletionStarted || _epoch != sessionEpoch) return;

      // Merge: añadir entradas remotas no presentes localmente (por fecha exacta).
      bool changed = false;
      for (final entry in remoteWeights.entries) {
        final existing = _exerciseWeights[entry.key];
        if (existing == null || existing.isEmpty) {
          _exerciseWeights[entry.key] = entry.value;
          changed = true;
        } else {
          final existingDates =
              existing.map((e) => e.date.toIso8601String()).toSet();
          final toAdd = entry.value
              .where((e) => !existingDates.contains(e.date.toIso8601String()))
              .toList();
          if (toAdd.isNotEmpty) {
            existing.addAll(toAdd);
            existing.sort((a, b) => a.date.compareTo(b.date));
            if (existing.length > 20) {
              existing.removeRange(0, existing.length - 20);
            }
            changed = true;
          }
        }
      }

      if (!changed) return;
      if (_deletionStarted || _epoch != sessionEpoch) return;
      await _persistExerciseWeights();
      notifyListeners();
    } catch (_) {
      // Error de red: continuar con datos locales.
    }
  }

  // ── Métricas / rachas ────────────────────────────────────────────────────
  int get waterToday => today.water;

  /// Días seguidos (terminando hoy o ayer) con al menos un entrenamiento.
  int get streak {
    int n = 0;
    var d = DateTime.now();
    // Si hoy aún no entrena, la racha puede venir desde ayer.
    if (logFor(d).workouts.isEmpty) d = d.subtract(const Duration(days: 1));
    while (logFor(d).workouts.isNotEmpty) {
      n++;
      d = d.subtract(const Duration(days: 1));
    }
    return n;
  }

  /// Entrenamientos completados en los últimos 7 días.
  int get workoutsThisWeek {
    int n = 0;
    for (int i = 0; i < 7; i++) {
      final d = DateTime.now().subtract(Duration(days: i));
      n += logFor(d).workouts.length;
    }
    return n;
  }

  double? get startWeight => _weights.isEmpty ? null : _weights.first.kg;
  double? get lastWeight => _weights.isEmpty ? null : _weights.last.kg;

  // ── Gamificación: XP, nivel y totales acumulados ─────────────────────────
  /// Entrenamientos completados en toda la historia (no solo esta semana).
  int get totalWorkoutsDone =>
      _logs.values.fold(0, (s, l) => s + l.workouts.length);

  /// Comidas registradas (FoodRecord del Sprint 5).
  int get totalFoodsLogged => foods.records.length;

  /// Días distintos con al menos un WaterRecord (Sprint 5).
  int get totalWaterDays {
    final days =
        waters.records.map((r) => dayKey(r.recordedAt.toLocal())).toSet();
    return days.length;
  }

  /// Puntos de experiencia: entrenar vale más que registrar comida o agua.
  int get totalXp =>
      totalWorkoutsDone * 20 +
      totalFoodsLogged * 8 +
      totalWaterDays * 5 +
      _weights.length * 5;

  /// Nivel del usuario según su XP acumulada (curva suave, sube más de a poco).
  int get level => 1 + (sqrt(totalXp / 60)).floor();

  /// XP que faltan para el siguiente nivel (para la barra de progreso).
  int get xpForNextLevel => (60 * pow(level, 2)).round();
  int get xpForThisLevel => (60 * pow(level - 1, 2)).round();
  double get levelProgress {
    final span = xpForNextLevel - xpForThisLevel;
    if (span <= 0) return 1;
    return ((totalXp - xpForThisLevel) / span).clamp(0, 1).toDouble();
  }

  // ── Peso: edición y eliminación (#198) ───────────────────────────────────

  Future<void> updateWeight(String dayKeyStr, double newKg) async {
    if (!isValidWeightKg(newKg)) {
      throw ArgumentError('Peso inválido: $newKg (debe estar entre 20 y 500 kg)');
    }
    final i = _weights.indexWhere((w) => dayKey(w.date) == dayKeyStr);
    if (i < 0) return;
    _weights[i] = WeightEntry(_weights[i].date, newKg);
    // Marcar como escritura pendiente.
    _pendingWeightKeys.add(dayKeyStr);
    _lastWriteSeq[dayKeyStr] = ++_writeSeq;
    await _persistWeightChange(i == _weights.length - 1 ? newKg : null);
  }

  Future<void> deleteWeight(String dayKeyStr) async {
    final index = _weights.indexWhere((w) => dayKey(w.date) == dayKeyStr);
    if (index < 0) return;
    _weights.removeAt(index);
    // Ya no es una escritura pendiente: persistir inmediatamente.
    _pendingWeightKeys.remove(dayKeyStr);
    _lastWriteSeq[dayKeyStr] = ++_writeSeq;
    _deletedWeightKeys.add(dayKeyStr);
    await _persistWeightChange(_weights.isEmpty ? null : _weights.last.kg);
  }

  // ── Logros: notificación idempotente (#201–#203) ──────────────────────────

  /// Devuelve logros recién desbloqueados que aún no se notificaron.
  /// Los marca como notificados para evitar repetición en aperturas futuras.
  Future<List<Achievement>> checkNewAchievements() async {
    final newOnes = Achievements.all
        .where((a) => a.check(this) && !_notifiedAchievements.contains(a.id))
        .toList();
    if (newOnes.isEmpty) return [];
    for (final a in newOnes) {
      _notifiedAchievements.add(a.id);
    }
    await _prefs(
      (p) => p.setStringList(_kAchievements, _notifiedAchievements.toList()),
    );
    return newOnes;
  }

  // ── Eliminación de cuenta (#270) ──────────────────────────────────────────

  /// Elimina todos los datos del usuario delegando a la CF deleteUserAccount.
  /// El cliente DEBE haber completado la reautenticación antes de llamar aquí.
  ///
  /// Responsabilidades del cliente:
  ///   1. Bloquear nuevas escrituras (cola de guardado drenada).
  ///   2. Esperar sincronización de pesos en background antes de continuar.
  ///   3. Invocar la CF; ésta usa Admin SDK para borrar Firestore + Auth.
  ///   4. Limpiar caché local y finalizar sesión.
  ///
  /// La CF es idempotente: si falla a mitad puede volver a llamarse.
  Future<void> deleteAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('No hay sesión activa.');

    // 1. Drenar cola de guardado remoto: ninguna escritura pendiente debe
    //    llegar al servidor mientras la CF borra datos.
    await _saveQueue.catchError((_) {});

    // 2. Bloquear nuevas sincronizaciones y drenar la en curso.
    //    _deletionStarted=true impide que _restoreAccount inicie un nuevo
    //    _mergeRemoteWeights y que _syncWeightsToFirestore escriba pesos.
    //    Se establece antes de await para que cualquier llamada concurrente
    //    a _acceptSession no arranque sincronizaciones nuevas.
    _deletionStarted = true;
    await _mergeWeightsFuture?.catchError((_) {});
    _mergeWeightsFuture = null;

    // 3. Invocar Cloud Function deleteUserAccount.
    //    La CF usa Admin SDK: borra subcollections, docs de grupo, membresías,
    //    invitaciones, el doc raíz y finalmente la cuenta de Auth.
    //
    //    En modo emulador, el SDK iOS determina la URL como:
    //      emulatorOrigin/projectID/region/functionName
    //    donde projectID proviene del FirebaseApp [DEFAULT], que el plugin iOS
    //    inicializa automáticamente desde GoogleService-Info.plist (vigoria-fe224)
    //    antes de que main.dart corra. Para evitar la URL incorrecta, se usa
    //    httpsCallableFromUri con la URL completa del emulador en modo test.
    const useEmulator = bool.fromEnvironment('USE_EMULATOR');
    final fnInstance = FirebaseFunctions.instanceFor(region: 'us-central1');
    final callable = useEmulator
        ? fnInstance.httpsCallableFromUri(
            Uri.parse('http://127.0.0.1:5001/demo-vigoriafit/us-central1/deleteUserAccount'),
          )
        : fnInstance.httpsCallable('deleteUserAccount');
    await callable.call<Map<String, dynamic>>(<String, dynamic>{});

    // 4. Limpiar caché local DESPUÉS de confirmar la eliminación remota.
    final p = _accountPrefs;
    if (p != null) await p.clearAll();

    // 5. Cerrar sesión en el cliente y reiniciar estado en memoria.
    //    La CF ya eliminó la cuenta de Auth; signOut limpia el token local.
    await _auth.signOut().catchError((_) {});
    await _acceptSession(null);
  }
}

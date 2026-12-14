import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/workouts.dart';
import '../models/exercise_log.dart';
import '../models/profile.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';
import 'account_preferences.dart';
import 'alarm_service.dart';
import 'trainer_service.dart';

/// Gestiona sesiones de entrenamiento: inicio, registro de series, finalización,
/// cancelación y recuperación tras interrupción.
///
/// El progreso se persiste localmente en AccountPreferences después de cada
/// operación. La sincronización remota ocurre al finalizar (no por serie).
///
/// Una sesión activa sobrevive al cierre del proceso porque se escribe en disco
/// antes de confirmar la operación. Al retomar, se lee de disco.
class WorkoutSessionService extends ChangeNotifier {
  WorkoutSessionService();

  static const _uuid = Uuid();

  // ── Claves de AccountPreferences ────────────────────────────────────────
  static const _kActiveSession = 'v3_active_session';
  static const _kHistory = 'v3_session_history';
  static const _kRestStartedAt = 'v3_rest_started_at';
  static const _kRestDuration = 'v3_rest_duration';

  static const int _maxLocalHistory = 50;

  WorkoutSession? _active;
  List<WorkoutSession> _history = [];
  SessionSyncState _syncState = SessionSyncState.local;

  // Temporizador de descanso
  DateTime? _restStartedAt;
  int _restDurationSec = 60;
  Timer? _restTicker;
  bool _restRunning = false;

  // Guard contra doble operación simultánea
  bool _operationInProgress = false;

  // Generación de sesión: se incrementa en clearForUser() para invalidar
  // respuestas asíncronas de sesiones previas antes de que escriban en _history.
  int _sessionGeneration = 0;

  WorkoutSession? get activeSession => _active;
  List<WorkoutSession> get history => List.unmodifiable(_history);
  SessionSyncState get syncState => _syncState;
  bool get restRunning => _restRunning;
  int get restDurationSec => _restDurationSec;

  int get restRemainingSec {
    if (!_restRunning || _restStartedAt == null) return _restDurationSec;
    final elapsed = DateTime.now().difference(_restStartedAt!).inSeconds;
    return _restDurationSec - elapsed;
  }

  bool get restOverdue => _restRunning && restRemainingSec <= 0;

  bool get restFinished =>
      _restRunning == false && _restStartedAt != null;

  // ── Carga inicial ────────────────────────────────────────────────────────

  /// Carga la sesión activa y el historial para el usuario actual.
  /// Se llama desde AppStore al establecer sesión.
  ///
  /// Si la sesión activa en disco ya está finalizada (crash entre escritura del
  /// estado finished y limpieza de v3_active_session), la mueve al historial
  /// para completar la operación interrumpida.
  Future<void> loadForUser(AccountPreferences prefs) async {
    // Cargar historial primero para poder deduplicar la sesión huérfana.
    final list = prefs.getStringList(_kHistory) ?? [];
    _history = [];
    for (final s in list) {
      try {
        _history.add(WorkoutSession.fromJson(s));
      } catch (_) {}
    }
    _history.sort((a, b) => b.startedAt.compareTo(a.startedAt));

    final raw = prefs.getString(_kActiveSession);
    if (raw != null) {
      try {
        final session = WorkoutSession.fromJson(raw);
        if (session.isActive) {
          _active = session;
        } else {
          // Recuperación de crash: la sesión fue finalizada/cancelada pero el
          // proceso terminó antes de limpiar v3_active_session. Completar ahora.
          _active = null;
          _addToLocalHistory(session);
          await _persistHistory(prefs);
          await prefs.remove(_kActiveSession);
        }
      } catch (_) {
        _active = null;
      }
    }

    // Recuperar descanso si estaba activo
    final rsa = prefs.getInt(_kRestStartedAt);
    final rd = prefs.getInt(_kRestDuration);
    if (rsa != null && rd != null) {
      _restStartedAt = DateTime.fromMillisecondsSinceEpoch(rsa);
      _restDurationSec = rd;
      _startRestTicker(prefs);
    }

    notifyListeners();
  }

  /// Limpia estado al cerrar sesión o cambiar de cuenta.
  void clearForUser() {
    _sessionGeneration++;
    _active = null;
    _history = [];
    _syncState = SessionSyncState.local;
    _stopRest();
    _restStartedAt = null;
    notifyListeners();
  }

  // ── Inicio de sesión ─────────────────────────────────────────────────────

  /// Inicia una nueva sesión. Si ya hay una activa del mismo usuario, la
  /// devuelve en lugar de crear una duplicada.
  ///
  /// Lanza [StateError] si ya hay una sesión activa de una rutina distinta
  /// (el llamador debe ofrecer retomarla o cancelarla primero).
  Future<WorkoutSession> startSession(
    Workout workout,
    String uid,
    AccountPreferences prefs, {
    String? assignmentId,
    String? groupId,
  }) async {
    if (_active != null && _active!.status == WorkoutStatus.active) {
      if (_active!.workoutId == workout.id && _active!.uid == uid) {
        return _active!;
      }
      throw StateError(
        'Ya hay una sesión activa de "${_active!.workoutTitle}". '
        'Retómala o cancélala antes de iniciar otra.',
      );
    }
    final session = WorkoutSession(
      id: _uuid.v4(),
      uid: uid,
      workoutId: workout.id,
      workoutTitle: workout.title,
      startedAt: DateTime.now(),
      assignmentId: assignmentId,
      groupId: groupId,
      exercises: workout.exercises.asMap().entries.map((entry) {
        final e = entry.value;
        return SessionExercise(
          exerciseIndex: entry.key,
          exerciseName: e.name,
          setsTarget: e.sets,
          pose: e.pose,
          trackingType: e.trackingType,
          restSeconds: e.restSeconds,
        );
      }).toList(),
    );
    _active = session;
    _syncState = SessionSyncState.local;
    notifyListeners();
    await _persistActive(prefs);
    return session;
  }

  // ── Registro de series ───────────────────────────────────────────────────

  /// Añade una serie al ejercicio [exerciseIndex]. Idempotente: si la serie
  /// ya existe (mismo id), la ignora. Evita duplicación por doble toque.
  Future<void> addSeries(
    int exerciseIndex,
    SeriesEntry entry,
    AccountPreferences prefs,
  ) async {
    if (_operationInProgress) return;
    _operationInProgress = true;
    try {
      final session = _active;
      if (session == null || !session.isActive) return;
      session.addSeries(exerciseIndex, entry);
      notifyListeners();
      await _persistActive(prefs);
    } finally {
      _operationInProgress = false;
    }
  }

  /// Reemplaza un ejercicio de la sesión activa por otro (p. ej. porque la
  /// máquina o las mancuernas están ocupadas). Las series ya registradas del
  /// ejercicio reemplazado se descartan.
  Future<void> replaceExercise(
    int exerciseIndex,
    SessionExercise replacement,
    AccountPreferences prefs,
  ) async {
    if (_operationInProgress) return;
    _operationInProgress = true;
    try {
      final session = _active;
      if (session == null || !session.isActive) return;
      if (exerciseIndex < 0 || exerciseIndex >= session.exercises.length) return;
      session.exercises[exerciseIndex] = replacement;
      notifyListeners();
      await _persistActive(prefs);
    } finally {
      _operationInProgress = false;
    }
  }

  /// Corrige una serie ya registrada (por id estable). No-op si no existe.
  Future<void> updateSeries(
    int exerciseIndex,
    SeriesEntry updated,
    AccountPreferences prefs,
  ) async {
    final session = _active;
    if (session == null || !session.isActive) return;
    session.updateSeries(exerciseIndex, updated);
    notifyListeners();
    await _persistActive(prefs);
  }

  // ── Finalización idempotente ─────────────────────────────────────────────

  /// Finaliza la sesión activa. Idempotente: llamar dos veces no crea dos
  /// registros ni cambia la fecha de finalización. Si no hay conexión, la
  /// sesión queda en [SessionSyncState.pending] para reintento posterior.
  ///
  /// Si la sesión ya tiene status finished (e.g. recuperada de un crash
  /// anterior), completa las operaciones pendientes (historial + limpieza)
  /// y reintenta sync si el estado lo requiere.
  Future<void> finishSession(
    AccountPreferences prefs,
    FirebaseFirestore db,
  ) async {
    if (_operationInProgress) return;
    final session = _active;
    if (session == null) return;

    _operationInProgress = true;
    try {
      if (session.status == WorkoutStatus.finished) {
        // Crash recovery: la sesión ya estaba finalizada pero no fue migrada
        // correctamente al historial. Completar las operaciones pendientes.
        _addToLocalHistory(session);
        await _persistHistory(prefs);
        if (session.syncState == SessionSyncState.pending ||
            session.syncState == SessionSyncState.failed) {
          await _syncSession(session, prefs, db);
        }
        _active = null;
        await prefs.remove(_kActiveSession);
        notifyListeners();
        return;
      }

      session.status = WorkoutStatus.finished;
      session.finishedAt ??= DateTime.now();
      _syncState = SessionSyncState.pending;
      session.syncState = SessionSyncState.pending;
      notifyListeners();

      // Persiste localmente antes de intentar remoto.
      await _persistActive(prefs);

      // Mueve al historial local.
      _addToLocalHistory(session);
      await _persistHistory(prefs);

      // Sincronización remota.
      await _syncSession(session, prefs, db);

      // Limpia sesión activa solo tras confirmar (o anotar fallo).
      _active = null;
      await prefs.remove(_kActiveSession);
      stopRest(prefs);
      notifyListeners();
    } finally {
      _operationInProgress = false;
    }
  }

  // ── Cancelación ──────────────────────────────────────────────────────────

  /// Cancela la sesión activa. Guarda un registro cancelado (no cuenta como
  /// entrenamiento completado). La cancelación es local; no se sincroniza.
  Future<void> cancelSession(AccountPreferences prefs) async {
    if (_operationInProgress) return;
    final session = _active;
    if (session == null) return;
    if (!session.isActive) return;
    _operationInProgress = true;
    try {
      session.status = WorkoutStatus.cancelled;
      session.finishedAt = DateTime.now();
      session.syncState = SessionSyncState.local;
      _addToLocalHistory(session);
      await _persistHistory(prefs);
      _active = null;
      await prefs.remove(_kActiveSession);
      stopRest(prefs);
      notifyListeners();
    } finally {
      _operationInProgress = false;
    }
  }

  // ── Reintento de sincronización ──────────────────────────────────────────

  /// Reintenta sincronizar una sesión pendiente del historial.
  Future<void> retrySync(
    String sessionId,
    AccountPreferences prefs,
    FirebaseFirestore db,
  ) async {
    final session = _history.firstWhere(
      (s) => s.id == sessionId,
      orElse: () => throw StateError('Sesión no encontrada: $sessionId'),
    );
    if (session.status != WorkoutStatus.finished) return;
    await _syncSession(session, prefs, db);
  }

  // ── Historial remoto ─────────────────────────────────────────────────────

  /// Carga sesiones finalizadas desde Firestore (últimas 30), paginadas.
  /// Combina con historial local; deduplica por id.
  Future<void> fetchRemoteHistory(
    String uid,
    FirebaseFirestore db, {
    DocumentSnapshot? after,
  }) async {
    final gen = _sessionGeneration;
    try {
      var q = db
          .collection('users')
          .doc(uid)
          .collection('workout_sessions')
          .where('status', isEqualTo: WorkoutStatus.finished.index)
          .orderBy('finishedAt', descending: true)
          .limit(30);
      if (after != null) q = q.startAfterDocument(after);
      final snap = await q.get();
      // Guard: sesión cambió mientras esperábamos la respuesta de red.
      if (gen != _sessionGeneration) return;
      for (final doc in snap.docs) {
        final remote = WorkoutSession.fromFirestoreMap(doc.id, uid, doc.data());
        final i = _history.indexWhere((s) => s.id == remote.id);
        if (i >= 0) {
          _history[i] = remote;
        } else {
          _history.add(remote);
        }
      }
      _history.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      notifyListeners();
    } catch (_) {
      // Error de red: mantiene historial local
    }
  }

  // ── Temporizador de descanso ─────────────────────────────────────────────

  void startRest(int durationSec, AccountPreferences prefs) {
    _stopRest();
    _restDurationSec = durationSec;
    _restStartedAt = DateTime.now();
    _restRunning = true;
    _persistRestState(prefs);
    _startRestTicker(prefs);
    notifyListeners();
  }

  void stopRest(AccountPreferences prefs) {
    AlarmService.instance.stopAlarm();
    _stopRest();
    _restStartedAt = null;
    prefs.remove(_kRestStartedAt);
    prefs.remove(_kRestDuration);
    notifyListeners();
  }

  void resetRest(int durationSec, AccountPreferences prefs) {
    AlarmService.instance.stopAlarm();
    startRest(durationSec, prefs);
  }

  void _startRestTicker(AccountPreferences prefs) {
    _restTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (restRemainingSec <= 0 && !AlarmService.instance.isPlaying) {
        AlarmService.instance.startAlarm();
      }
      notifyListeners();
    });
    _restRunning = true;
  }

  void _stopRest() {
    _restTicker?.cancel();
    _restTicker = null;
    _restRunning = false;
  }

  Future<void> _persistRestState(AccountPreferences prefs) async {
    await prefs.setInt(
        _kRestStartedAt, _restStartedAt!.millisecondsSinceEpoch);
    await prefs.setInt(_kRestDuration, _restDurationSec);
  }

  // ── Persistencia local ───────────────────────────────────────────────────

  Future<void> _persistActive(AccountPreferences prefs) async {
    final s = _active;
    if (s != null) {
      await prefs.setString(_kActiveSession, s.toJson());
    }
  }

  Future<void> _persistHistory(AccountPreferences prefs) async {
    // Las sesiones con sync pendiente o fallido siempre se persisten íntegras,
    // independientemente del límite de caché. El límite aplica solo a sesiones
    // ya confirmadas o canceladas localmente.
    final needsSync = _history.where(_needsSync).toList();
    final rest = _history.where((s) => !_needsSync(s)).take(_maxLocalHistory).toList();
    final toSave = [...needsSync, ...rest]
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    await prefs.setStringList(_kHistory, toSave.map((s) => s.toJson()).toList());
  }

  void _addToLocalHistory(WorkoutSession session) {
    _history.removeWhere((s) => s.id == session.id);
    _history.insert(0, session);
    _trimHistory();
  }

  /// Aplica el límite al historial en memoria: nunca elimina sesiones pendientes
  /// o fallidas; solo recorta las ya confirmadas o canceladas.
  void _trimHistory() {
    final pending = _history.where(_needsSync).toList();
    final rest = _history.where((s) => !_needsSync(s)).toList();
    if (rest.length > _maxLocalHistory) {
      _history = [...pending, ...rest.sublist(0, _maxLocalHistory)];
      _history.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    }
  }

  static bool _needsSync(WorkoutSession s) =>
      s.status == WorkoutStatus.finished &&
      (s.syncState == SessionSyncState.pending ||
          s.syncState == SessionSyncState.failed);

  // ── Sincronización remota ────────────────────────────────────────────────

  Future<void> _syncSession(
    WorkoutSession session,
    AccountPreferences prefs,
    FirebaseFirestore db,
  ) async {
    try {
      final ref = db
          .collection('users')
          .doc(session.uid)
          .collection('workout_sessions')
          .doc(session.id);
      final data = _toFirestoreMap(session);
      bool conflict = false;
      await db.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) {
          tx.set(ref, data);
          return;
        }
        // Documento ya existe: verificar que corresponde a la misma sesión.
        // El workoutId y startedAt son campos estables — si difieren, el documento
        // remoto es de una sesión distinta con el mismo UUID (colisión o corrupción).
        final remote = snap.data()!;
        final remoteWid = remote['workoutId'] as String?;
        final remoteTs = remote['startedAt'] as Timestamp?;
        final localTs = Timestamp.fromDate(session.startedAt);
        if (remoteWid != session.workoutId || remoteTs?.seconds != localTs.seconds) {
          conflict = true;
          return; // no sobreescribir; el llamador manejará el conflicto
        }
        // Contenido coherente: intento anterior ya completó la escritura.
      }).timeout(const Duration(seconds: 20));

      if (conflict) {
        // Datos remotos no corresponden a esta sesión. Conservar datos locales
        // y marcar como failed para que el usuario pueda decidir.
        final i = _history.indexWhere((s) => s.id == session.id);
        if (i >= 0) _history[i].syncState = SessionSyncState.failed;
        _syncState = SessionSyncState.failed;
        await _persistHistory(prefs);
        notifyListeners();
        return;
      }

      final i = _history.indexWhere((s) => s.id == session.id);
      if (i >= 0) {
        _history[i].syncState = SessionSyncState.confirmed;
      }
      _syncState = SessionSyncState.confirmed;
      await _persistHistory(prefs);
      notifyListeners();

      // Si la sesión pertenece a un grupo, registrar el completion para
      // la adherencia del entrenador. El fallo no interrumpe la sesión.
      if (session.groupId != null) {
        try {
          final Workout? w = Workouts.all
              .where((wk) => wk.id == session.workoutId)
              .cast<Workout?>()
              .firstOrNull;
          if (w != null) {
            String userName = '';
            try {
              final raw = prefs.getString('brio_profile_v1') ?? '{}';
              userName = Profile.fromJson(raw).name;
            } catch (_) {}
            await TrainerService.logCompletion(
              session.groupId!,
              session.id,
              session.uid,
              userName,
              w,
              assignmentId: session.assignmentId,
              exercises: session.exercises.map((e) => e.toMap()).toList(),
            );
          }
        } catch (_) {
          // Silencioso: el fallo del completion no afecta el estado de la sesión.
        }
      }
    } catch (_) {
      final i = _history.indexWhere((s) => s.id == session.id);
      if (i >= 0) {
        _history[i].syncState = SessionSyncState.failed;
      }
      _syncState = SessionSyncState.failed;
      await _persistHistory(prefs);
      notifyListeners();
    }
  }

  Map<String, dynamic> _toFirestoreMap(WorkoutSession s) => {
        'workoutId': s.workoutId,
        'workoutTitle': s.workoutTitle,
        'startedAt': Timestamp.fromDate(s.startedAt),
        'status': s.status.index,
        'exercises': s.exercises.map((e) => e.toMap()).toList(),
        if (s.finishedAt != null)
          'finishedAt': Timestamp.fromDate(s.finishedAt!),
        'totalSeries': s.totalDoneSeries,
        // groupId y assignmentId permiten al entrenador leer la sesión via Rules.
        if (s.groupId != null) 'groupId': s.groupId,
        if (s.assignmentId != null) 'assignmentId': s.assignmentId,
      };

  /// Extrae el historial de cargas por ejercicio desde sesiones completadas.
  ///
  /// Devuelve un mapa nombre → lista cronológica de ExerciseWeightEntry.
  /// Solo considera sesiones finalizadas (no canceladas).
  /// Por sesión y ejercicio se toma la carga máxima completada como valor
  /// representativo; una sesión sin series completadas con carga se omite.
  static Map<String, List<ExerciseWeightEntry>> extractExerciseWeights(
    List<WorkoutSession> sessions,
  ) {
    final result = <String, List<ExerciseWeightEntry>>{};
    final sorted = sessions.where((s) => s.isFinished).toList()
      ..sort((a, b) =>
          (a.finishedAt ?? a.startedAt).compareTo(b.finishedAt ?? b.startedAt));
    for (final session in sorted) {
      final date = session.finishedAt ?? session.startedAt;
      for (final ex in session.exercises) {
        final done = ex.series
            .where((s) =>
                s.status == SeriesStatus.done &&
                s.loadKg != null &&
                s.loadKg! > 0)
            .toList();
        if (done.isEmpty) continue;
        final maxKg = done.map((s) => s.loadKg!).reduce((a, b) => a > b ? a : b);
        result.putIfAbsent(ex.exerciseName, () => []).add(
          ExerciseWeightEntry(date, maxKg,
              sets: done.length, reps: done.first.reps),
        );
      }
    }
    return result;
  }

  @override
  void dispose() {
    _restTicker?.cancel();
    super.dispose();
  }
}

/// Genera un id estable de serie: combina exerciseIndex, setIndex y un nonce
/// aleatorio para evitar colisiones incluso si se agrega la misma serie dos
/// veces en el mismo segundo.
String generateSeriesId(int exerciseIndex, int setIndex) {
  final nonce = Random.secure().nextInt(0xFFFFFF).toRadixString(16);
  return '${exerciseIndex}_${setIndex}_$nonce';
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../models/exercise_log.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';
import '../data/exercise_library.dart';
import 'exercise_picker_page.dart';
import '../services/alarm_service.dart';
import '../services/store.dart';
import '../widgets/exercise_image.dart';
import '../widgets/exercise_timer.dart';
import 'routine_builder_page.dart';
import 'workout_session_page.dart';

/// Detalle de una rutina: lista de ejercicios y botón para marcarla completada.
class WorkoutDetailPage extends StatelessWidget {
  final Workout workout;
  final String? assignmentId;
  final String? groupId;

  /// Si la rutina viene del plan semanal, índice del día (0 = lunes).
  final int? planDayIndex;

  const WorkoutDetailPage({
    super.key,
    required this.workout,
    this.assignmentId,
    this.groupId,
    this.planDayIndex,
  });

  /// Rutina vigente (puede haber sido editada mientras la página estaba abierta).
  Workout _current(AppStore s) {
    if (planDayIndex != null) {
      final days = s.weekPlan?.days;
      if (days != null && planDayIndex! < days.length) {
        final w = days[planDayIndex!].workout;
        if (w != null) return w;
      }
    }
    return s.findWorkout(workout.id) ?? workout;
  }

  Future<void> _edit(BuildContext context, Workout workout) async {
    final s = AppStore.instance;
    final edited = await Navigator.of(context).push<Workout>(
      MaterialPageRoute(builder: (_) => RoutineBuilderPage(initial: workout)),
    );
    if (edited == null || !context.mounted) return;
    if (planDayIndex != null) {
      await s.updatePlanDay(planDayIndex!, edited);
    } else {
      await s.saveCustomWorkout(edited);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Rutina actualizada.')));
    }
  }

  /// Copia una rutina del catálogo/plan a "Mis rutinas" para modificarla.
  Future<void> _personalize(BuildContext context, Workout workout) async {
    final copy = workout.copyWith(
      id: '${Workout.customPrefix}${const Uuid().v4()}',
      title: workout.title,
    );
    final edited = await Navigator.of(context).push<Workout>(
      MaterialPageRoute(
        builder: (_) => RoutineBuilderPage(
          initial: copy,
          heading: 'Personalizar rutina',
          saveLabel: 'Guardar en mis rutinas',
        ),
      ),
    );
    if (edited == null || !context.mounted) return;
    await AppStore.instance.saveCustomWorkout(edited);
    if (!context.mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => WorkoutDetailPage(workout: edited)),
    );
  }

  Future<void> _delete(BuildContext context, Workout workout) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar rutina?'),
        content: Text('"${workout.title}" se borrará de tus rutinas. '
            'Tu historial de sesiones se mantiene.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await AppStore.instance.deleteCustomWorkout(workout.id);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final s = AppStore.instance;
        final workout = _current(s);
        final done = s.isWorkoutDoneToday(workout.id);
        final editable = workout.isCustom || planDayIndex != null;
        return Scaffold(
          appBar: AppBar(
            actions: [
              if (editable)
                IconButton(
                  tooltip: 'Editar rutina',
                  icon: const Icon(Icons.edit_rounded),
                  onPressed: () => _edit(context, workout),
                ),
              if (!workout.isCustom && assignmentId == null)
                IconButton(
                  tooltip: 'Copiar a mis rutinas y personalizar',
                  icon: const Icon(Icons.copy_all_rounded),
                  onPressed: () => _personalize(context, workout),
                ),
              if (workout.isCustom)
                IconButton(
                  tooltip: 'Eliminar rutina',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => _delete(context, workout),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                Text(
                  workout.title,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _chip(Icons.schedule_rounded, '${workout.minutes} min'),
                    _chip(
                      workout.needsGym
                          ? Icons.fitness_center_rounded
                          : Icons.home_rounded,
                      workout.needsGym ? 'Gimnasio' : 'En casa',
                    ),
                    _chip(Icons.flag_rounded, workout.focus.split(' · ').first),
                  ],
                ),
                const SizedBox(height: 22),
                Text(
                  'Ejercicios',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 10),
                ...workout.exercises.asMap().entries.map(
                  (e) => _exercise(context, e.key + 1, e.value),
                ),
                const SizedBox(height: 24),
                // Botón principal: iniciar sesión
                SizedBox(
                  width: double.infinity,
                  child: _StartButton(
                    workout: workout,
                    assignmentId: assignmentId,
                    groupId: groupId,
                  ),
                ),
                const SizedBox(height: 10),
                // Marcado rápido (retrocompatible con el flujo anterior)
                SizedBox(
                  width: double.infinity,
                  child: done
                      ? OutlinedButton.icon(
                          onPressed: () => s.toggleWorkoutDone(workout.id),
                          icon: const Icon(
                            Icons.check_circle_rounded,
                            color: AppColors.success,
                          ),
                          label: const Text('Marcado hoy · deshacer'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.success,
                            side: const BorderSide(color: AppColors.success),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                        )
                      : OutlinedButton.icon(
                          onPressed: () {
                            s.toggleWorkoutDone(workout.id);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Rutina marcada como hecha.')),
                            );
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Marcar hecho (sin sesión)'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _chip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.muted),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _exercise(BuildContext context, int n, Exercise e) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: () => _showHowTo(context, e),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ExerciseImage(pose: e.pose, width: 64, height: 54, radius: 11),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.name,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    if (e.note.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        e.note,
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ],
                    if (e.avoidConditions.any(
                      AppStore.instance.profile.conditions.contains,
                    )) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            size: 12,
                            color: AppColors.warn,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              'Revisa por tu condición marcada',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: AppColors.warn,
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 90),
                child: Text(
                  e.sets,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.brand,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2,
                  textAlign: TextAlign.end,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.info_outline_rounded,
                size: 16,
                color: AppColors.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHowTo(BuildContext context, Exercise e) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 34),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        width: 44,
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: AppColors.faint,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      AspectRatio(
                        aspectRatio: 3 / 2,
                        child: ExerciseImage(
                          pose: e.pose,
                          animate: true,
                          radius: 20,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        e.name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        e.sets,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.brand,
                        ),
                      ),
                      if (e.description.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceAlt,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            e.description,
                            textAlign: TextAlign.left,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.ink,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                      if (e.note.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          e.note,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                            height: 1.4,
                          ),
                        ),
                      ],
                      _Alternatives(exercise: e),
                      const SizedBox(height: 16),
                      _RestTimer(seconds: e.restSeconds),
                      const SizedBox(height: 16),
                      _ProgressLogger(exercise: e),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

}

String _fmtDate(DateTime d) {
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day)
      .difference(DateTime(d.year, d.month, d.day))
      .inDays;
  if (diff == 0) return 'Hoy';
  if (diff == 1) return 'Ayer';
  return '${d.day}/${d.month}';
}

// ── "Tu progreso": registro rápido según el tipo de ejercicio ───────────────

/// Registro de progreso de un ejercicio, adaptado a su tipo:
/// - Con carga: peso + series + reps.
/// - Peso corporal: series + reps (sin peso).
/// - Por tiempo (cardio, plancha): cronómetro + series + tiempo (sin peso).
class _ProgressLogger extends StatefulWidget {
  final Exercise exercise;
  const _ProgressLogger({required this.exercise});

  @override
  State<_ProgressLogger> createState() => _ProgressLoggerState();
}

class _ProgressLoggerState extends State<_ProgressLogger> {
  final _kg = TextEditingController();
  final _sets = TextEditingController();
  final _reps = TextEditingController();
  final _secs = TextEditingController();
  ExerciseWeightEntry? _editing;
  String? _error;
  bool _saved = false;

  TrackingType get _type => widget.exercise.trackingType;
  String get _name => widget.exercise.name;

  @override
  void dispose() {
    _kg.dispose();
    _sets.dispose();
    _reps.dispose();
    _secs.dispose();
    super.dispose();
  }

  void _clear() {
    _kg.clear();
    _sets.clear();
    _reps.clear();
    _secs.clear();
    _editing = null;
  }

  void _startEdit(ExerciseWeightEntry h) {
    setState(() {
      _editing = h;
      _error = null;
      _kg.text = h.kg <= 0
          ? ''
          : h.kg == h.kg.roundToDouble()
              ? h.kg.toInt().toString()
              : h.kg.toStringAsFixed(1);
      _sets.text = h.sets?.toString() ?? '';
      _reps.text = h.reps?.toString() ?? '';
      _secs.text = h.seconds?.toString() ?? '';
    });
  }

  Future<void> _save() async {
    final s = AppStore.instance;
    final kgTxt = _kg.text.trim().replaceAll(',', '.');
    final kg = kgTxt.isEmpty ? 0.0 : double.tryParse(kgTxt);
    final sets = int.tryParse(_sets.text.trim());
    final reps = int.tryParse(_reps.text.trim());
    final secs = int.tryParse(_secs.text.trim());

    String? error;
    switch (_type) {
      case TrackingType.repsAndLoad:
        if (kg == null || kg < 0) {
          error = 'El peso debe ser un número.';
        } else if (kg == 0 && (reps == null || reps <= 0)) {
          error = 'Escribe el peso o al menos las repeticiones.';
        }
      case TrackingType.reps:
        if (reps == null || reps <= 0) error = 'Escribe cuántas repeticiones hiciste.';
      case TrackingType.duration:
        if (secs == null || secs <= 0) {
          error = 'Usa el cronómetro o escribe los segundos.';
        }
    }
    if (error != null) {
      setState(() {
        _error = error;
        _saved = false;
      });
      return;
    }

    final useKg = _type == TrackingType.repsAndLoad ? kg! : 0.0;
    final useReps = _type == TrackingType.duration ? null : reps;
    final useSecs = _type == TrackingType.duration ? secs : null;
    try {
      if (_editing != null) {
        await s.updateExerciseEntry(_name, _editing!.date,
            kg: useKg, sets: sets, reps: useReps, seconds: useSecs);
      } else {
        await s.logExerciseWeight(_name, useKg,
            sets: sets, reps: useReps, seconds: useSecs);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo guardar. Intenta de nuevo.');
      }
      return;
    }
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _clear();
      _error = null;
      _saved = true;
    });
  }

  String get _emptyText => switch (_type) {
        TrackingType.repsAndLoad =>
          'Aún no registras este ejercicio. Anota peso, series y repeticiones.',
        TrackingType.reps => 'Aún no registras este ejercicio. Anota series y repeticiones.',
        TrackingType.duration =>
          'Aún no registras este ejercicio. Usa el cronómetro o anota tu tiempo.',
      };

  Widget _field(TextEditingController c, String hint, {bool decimal = false}) =>
      TextField(
        controller: c,
        onChanged: (_) {
          if (_error != null || _saved) {
            setState(() {
              _error = null;
              _saved = false;
            });
          }
        },
        keyboardType: decimal
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.number,
        inputFormatters: decimal
            ? [FilteringTextInputFormatter.allow(RegExp(r'[\d,.]'))]
            : [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          hintStyle: TextStyle(fontSize: 14, color: AppColors.faint),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final s = AppStore.instance;
        final history = s.exerciseWeightHistory(_name);
        final suggestion = s.suggestNextWeight(_name);
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.show_chart_rounded, size: 16, color: AppColors.brand),
                  const SizedBox(width: 6),
                  Text('Tu progreso',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                ],
              ),
              const SizedBox(height: 10),
              if (history.isEmpty)
                Text(_emptyText,
                    style: TextStyle(fontSize: 12.5, color: AppColors.muted))
              else
                ...history.take(3).toList().asMap().entries.map((entry) {
                  final i = entry.key;
                  final h = entry.value;
                  final prev = i + 1 < history.length ? history[i + 1] : null;
                  double? diff;
                  String unit = 'kg';
                  if (prev != null && h.hasLoad && prev.hasLoad) {
                    diff = h.kg - prev.kg;
                  } else if (prev != null && h.isTimed && prev.isTimed) {
                    diff = (h.seconds! - prev.seconds!).toDouble();
                    unit = 's';
                  } else if (prev != null && !h.hasLoad && !prev.hasLoad &&
                      h.reps != null && prev.reps != null) {
                    diff = (h.reps! - prev.reps!).toDouble();
                    unit = 'reps';
                  }
                  final isEditing = _editing?.date == h.date;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(h.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink)),
                        ),
                        const SizedBox(width: 8),
                        Text(_fmtDate(h.date),
                            style: TextStyle(fontSize: 11.5, color: AppColors.faint)),
                        if (diff != null && diff != 0) ...[
                          const SizedBox(width: 6),
                          Icon(
                              diff > 0
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 13,
                              color: diff > 0 ? AppColors.success : AppColors.danger),
                          Text(
                              '${unit == 'kg' ? diff.abs().toStringAsFixed(1) : diff.abs().toInt()} $unit',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: diff > 0 ? AppColors.success : AppColors.danger)),
                        ],
                        const Spacer(),
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => _startEdit(h),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(Icons.edit_outlined,
                                size: 14,
                                color: isEditing ? AppColors.brand : AppColors.muted),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            s.deleteExerciseEntry(_name, h.date);
                            if (isEditing) setState(_clear);
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.delete_outline_rounded,
                                size: 14, color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              if (suggestion != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.brandSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Text('🤖', style: TextStyle(fontSize: 16)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(suggestion.message,
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.brandDark,
                                fontWeight: FontWeight.w600)),
                      ),
                      if (suggestion.kg != null && _type == TrackingType.repsAndLoad)
                        TextButton(
                          onPressed: () => _kg.text = suggestion.kg!.toStringAsFixed(
                              suggestion.kg! == suggestion.kg!.roundToDouble() ? 0 : 1),
                          style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: Size.zero),
                          child: const Text('Usar', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (_type == TrackingType.duration && _editing == null) ...[
                Center(
                  child: ExerciseTimer(
                    targetSeconds: parseTargetSeconds(widget.exercise.sets),
                    saveLabel: 'Usar tiempo',
                    onSave: (sec) => setState(() {
                      _secs.text = '$sec';
                      if (_sets.text.isEmpty) _sets.text = '1';
                      _error = null;
                      _saved = false;
                    }),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: switch (_type) {
                  TrackingType.repsAndLoad => [
                      Expanded(flex: 4, child: _field(_kg, 'Peso (kg)', decimal: true)),
                      const SizedBox(width: 8),
                      Expanded(flex: 3, child: _field(_sets, 'Series')),
                      const SizedBox(width: 8),
                      Expanded(flex: 3, child: _field(_reps, 'Reps')),
                    ],
                  TrackingType.reps => [
                      Expanded(child: _field(_sets, 'Series')),
                      const SizedBox(width: 8),
                      Expanded(child: _field(_reps, 'Repeticiones')),
                    ],
                  TrackingType.duration => [
                      Expanded(child: _field(_sets, 'Series')),
                      const SizedBox(width: 8),
                      Expanded(flex: 2, child: _field(_secs, 'Tiempo (seg)')),
                    ],
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 14, color: AppColors.danger),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(_error!,
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.danger,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
              if (_saved) ...[
                const SizedBox(height: 8),
                const Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 14, color: AppColors.success),
                    SizedBox(width: 4),
                    Text('¡Guardado!',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.success,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ],
              if (_editing != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 13, color: AppColors.brand),
                    const SizedBox(width: 4),
                    Text('Editando el registro de ${_fmtDate(_editing!.date)}',
                        style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.brand,
                            fontWeight: FontWeight.w600)),
                    const Spacer(),
                    InkWell(
                      onTap: () => setState(_clear),
                      child: Text('Cancelar',
                          style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _save,
                  child: Text(_editing != null ? 'Actualizar' : 'Guardar'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── Botón para iniciar una sesión real ──────────────────────────────────────

class _StartButton extends StatefulWidget {
  final Workout workout;
  final String? assignmentId;
  final String? groupId;

  const _StartButton({
    required this.workout,
    this.assignmentId,
    this.groupId,
  });

  @override
  State<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends State<_StartButton> {
  bool _starting = false;

  Future<void> _start() async {
    if (_starting) return;
    final s = AppStore.instance;
    final uid = s.currentUid;
    final prefs = s.currentPrefs;
    if (uid == null || prefs == null) return;

    final existing = s.sessions.activeSession;
    if (existing != null && existing.workoutId != widget.workout.id) {
      final resume = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Sesión en curso'),
          content: Text(
              'Tienes una sesión activa de "${existing.workoutTitle}". ¿Qué quieres hacer?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Retomarla')),
            TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: AppColors.danger),
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelarla e iniciar nueva')),
          ],
        ),
      );
      if (!mounted) return;
      if (resume == null) return;
      if (resume) {
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const WorkoutSessionPage()));
        return;
      }
      // Cancela la existente
      await s.sessions.cancelSession(prefs);
      if (!mounted) return;
    }

    _starting = true;
    setState(() {});
    try {
      await s.sessions.startSession(
        widget.workout,
        uid,
        prefs,
        assignmentId: widget.assignmentId,
        groupId: widget.groupId,
      );
      if (!mounted) return;
      // Iniciar sesión y esperar el resultado (true si finalizó con éxito, false si canceló)
      final completed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(builder: (_) => const WorkoutSessionPage()));
      if (!mounted) return;
      // Solo marcar como hecha si la sesión retornó true (completada con éxito)
      if (completed == true) {
        if (!s.isWorkoutDoneToday(widget.workout.id)) {
          await s.toggleWorkoutDone(widget.workout.id);
        }
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasActive = AppStore.instance.sessions.activeSession != null;
    final sameWorkout =
        AppStore.instance.sessions.activeSession?.workoutId == widget.workout.id;
    return ElevatedButton.icon(
      onPressed: _starting ? null : _start,
      icon: _starting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white))
          : Icon(hasActive && sameWorkout
              ? Icons.play_arrow_rounded
              : Icons.fitness_center_rounded),
      label: Text(hasActive && sameWorkout
          ? 'Retomar sesión'
          : 'Iniciar entrenamiento'),
    );
  }
}

/// Cronómetro de descanso entre series. Cuenta regresiva simple con
/// play/pausa y reinicio; no depende del resto de la hoja para no perder el
/// tick si se hace scroll.
class _RestTimer extends StatefulWidget {
  final int seconds;
  const _RestTimer({required this.seconds});

  @override
  State<_RestTimer> createState() => _RestTimerState();
}

class _RestTimerState extends State<_RestTimer> {
  Timer? _timer;
  late int _remaining = widget.seconds;
  bool _running = false;

  @override
  void dispose() {
    _timer?.cancel();
    if (AlarmService.instance.isPlaying) AlarmService.instance.stopAlarm();
    super.dispose();
  }

  void _toggle() {
    if (_running) {
      _timer?.cancel();
      AlarmService.instance.stopAlarm();
      setState(() => _running = false);
      return;
    }
    if (_remaining <= 0) _remaining = widget.seconds;
    setState(() => _running = true);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _remaining--);
      if (_remaining <= 0 && !AlarmService.instance.isPlaying) {
        AlarmService.instance.startAlarm();
      }
    });
  }

  void _reset() {
    _timer?.cancel();
    AlarmService.instance.stopAlarm();
    setState(() {
      _running = false;
      _remaining = widget.seconds;
    });
  }

  String get _fmt {
    final abs = _remaining.abs();
    final m = abs ~/ 60;
    final sec = abs % 60;
    final prefix = _remaining < 0 ? '-' : '';
    return '$prefix$m:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final overdue = _remaining <= 0;
    final label = overdue
        ? (_remaining == 0 ? '¡Descanso terminado! 0:00' : '¡Descanso pasado! $_fmt')
        : (_running ? 'Descansando… $_fmt' : 'Descanso sugerido: ${widget.seconds}s');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: overdue ? AppColors.danger.withValues(alpha: 0.15) : AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(overdue ? Icons.notifications_active_rounded : Icons.timer_outlined,
              size: 18, color: overdue ? AppColors.danger : AppColors.brand),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: overdue ? AppColors.danger : AppColors.ink,
              ),
            ),
          ),
          if (overdue && AlarmService.instance.isPlaying)
            TextButton(
              onPressed: () {
                AlarmService.instance.stopAlarm();
                _timer?.cancel();
                setState(() => _running = false);
              },
              child: const Text('Silenciar'),
            ),
          if (_running || _remaining != widget.seconds)
            IconButton(
              onPressed: _reset,
              icon: Icon(
                Icons.refresh_rounded,
                size: 18,
                color: AppColors.muted,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'Reiniciar',
            ),
          const SizedBox(width: 2),
          IconButton(
            onPressed: _toggle,
            icon: Icon(
              _running
                  ? Icons.pause_circle_filled_rounded
                  : Icons.play_circle_fill_rounded,
              size: 30,
              color: overdue ? AppColors.danger : AppColors.brand,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: _running ? 'Pausar' : 'Iniciar descanso',
          ),
        ],
      ),
    );
  }
}

// ── Alternativas (máquina o mancuernas ocupadas) ────────────────────────────

/// Muestra ejercicios para el mismo músculo, priorizando otro equipamiento.
class _Alternatives extends StatelessWidget {
  final Exercise exercise;
  const _Alternatives({required this.exercise});

  @override
  Widget build(BuildContext context) {
    final def = ExerciseLibrary.resolve(exercise.pose);
    if (def == null) return const SizedBox.shrink();
    final alts = ExerciseLibrary.alternativesFor(def)
      ..sort((a, b) => (a.equipment != def.equipment ? 0 : 1)
          .compareTo(b.equipment != def.equipment ? 0 : 1));
    if (alts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.swap_horiz_rounded, size: 16, color: AppColors.brand),
              const SizedBox(width: 6),
              Expanded(
                child: Text('¿Ocupado? Alternativas para ${def.primary.label.toLowerCase()}',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: alts.length.clamp(0, 6),
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final a = alts[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => showExerciseInfo(context, a),
                  child: SizedBox(
                    width: 112,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExerciseImage(pose: a.id, width: 112, height: 66, radius: 10),
                        const SizedBox(height: 4),
                        Text(a.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink)),
                        Text(a.equipment.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: AppColors.muted)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Text('Durante el entrenamiento usa "¿Ocupado? Cambiar ejercicio".',
              style: TextStyle(fontSize: 11, color: AppColors.faint)),
        ],
      ),
    );
  }
}

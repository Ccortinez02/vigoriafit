import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/theme.dart';
import '../data/workouts.dart';
import '../models/assignment.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';
import '../services/trainer_service.dart';

/// Página de perfil de un alumno para el entrenador.
/// Permite ver su información de grupo, adherencia y el detalle
/// de los ejercicios y series que realizó en las rutinas asignadas.
class MemberProfilePage extends StatefulWidget {
  final String groupId;
  final GroupMember member;
  final Assignment? activeAssignment;

  const MemberProfilePage({
    super.key,
    required this.groupId,
    required this.member,
    this.activeAssignment,
  });

  @override
  State<MemberProfilePage> createState() => _MemberProfilePageState();
}

class _MemberProfilePageState extends State<MemberProfilePage> {
  bool _loading = true;
  List<Map<String, dynamic>> _completions = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await TrainerService.getMemberCompletions(
        widget.groupId,
        widget.member.userId,
      );
      if (mounted) {
        setState(() {
          _completions = list;
          _loading = false;
        });
      }
    } on FirebaseException catch (e) {
      debugPrint('[MemberProfilePage] FirebaseException: ${e.code} — ${e.message}');
      if (mounted) {
        setState(() {
          _error = e.code == 'permission-denied'
              ? 'No tienes permiso para ver estos registros.'
              : 'No pudimos cargar los entrenamientos. Inténtalo nuevamente.';
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('[MemberProfilePage] Error inesperado: $e');
      if (mounted) {
        setState(() {
          _error = 'No pudimos cargar los entrenamientos. Inténtalo nuevamente.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final a = widget.activeAssignment;
    final daysPerWeek = a?.daysPerWeek ?? 0;
    final daysSince = m.lastWorkoutAt == null
        ? null
        : DateTime.now().difference(m.lastWorkoutAt!).inDays;
    final noActivity = m.lastWorkoutAt == null;
    final warn = daysSince != null && daysSince >= 5;
    final adherencePct = daysPerWeek > 0
        ? (m.trainingDaysThisWeek / daysPerWeek * 100).clamp(0, 100).round()
        : null;

    final joinDateFmt = DateFormat("d 'de' MMMM y", 'es').format(m.joinedAt);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          m.name.isNotEmpty ? m.name : 'Perfil de alumno',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
          children: [
            // Cabecera del alumno
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.brandSoft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      m.name.isNotEmpty ? m.name[0].toUpperCase() : '?',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.brandDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.name.isNotEmpty ? m.name : 'Sin nombre',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Miembro desde el $joinDateFmt',
                          style: TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Resumen de adherencia
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: (warn || noActivity) ? AppColors.surface : AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: (warn || noActivity) ? AppColors.warn : AppColors.line,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        (warn || noActivity)
                            ? Icons.warning_amber_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 20,
                        color: (warn || noActivity) ? AppColors.warn : AppColors.brand,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Cumplimiento de la semana',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    noActivity
                        ? 'El alumno aún no ha registrado entrenamientos en este grupo.'
                        : adherencePct != null
                            ? '$adherencePct% completado esta semana (${m.trainingDaysThisWeek} de $daysPerWeek días asignados). Último entreno hace $daysSince días.'
                            : '${m.trainingDaysThisWeek} entrenamientos esta semana. Último entreno hace $daysSince días.',
                    style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.4),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Título de la sección de historial
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Registro de ejercicios',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
                Text(
                  '${_completions.length} ${_completions.length == 1 ? 'sesión' : 'sesiones'}',
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Lista de entrenamientos
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, style: TextStyle(color: AppColors.danger)),
                ),
              )
            else if (_completions.isEmpty)
              Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.line),
                ),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.fitness_center_rounded, size: 40, color: AppColors.faint),
                      const SizedBox(height: 10),
                      Text(
                        'No hay registros de ejercicios aún.',
                        style: TextStyle(color: AppColors.muted, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
              )
            else
              ..._completions.map((c) => _buildCompletionCard(c)),
          ],
        ),
      ),
    );
  }

  Widget _buildCompletionCard(Map<String, dynamic> c) {
    final title = c['workoutTitle'] as String? ?? 'Entrenamiento';
    final completedAt = (c['completedAt'] as Timestamp?)?.toDate();
    final dateStr = completedAt != null
        ? DateFormat("EEEE d 'de' MMMM, HH:mm", 'es').format(completedAt)
        : 'Fecha no disponible';

    final exercisesRaw = c['exercises'] as List<dynamic>?;
    final exercises = <SessionExercise>[];
    if (exercisesRaw != null) {
      for (final item in exercisesRaw) {
        if (item is Map) {
          try {
            exercises.add(SessionExercise.fromMap(Map<String, dynamic>.from(item)));
          } catch (_) {}
        }
      }
    }

    final workoutId = c['workoutId'] as String? ?? '';
    final catalogWorkout = Workouts.byId(workoutId);
    final totalExCount = exercises.isNotEmpty ? exercises.length : catalogWorkout.exercises.length;

    int totalDoneSeries = 0;
    if (exercises.isNotEmpty) {
      for (final ex in exercises) {
        totalDoneSeries += ex.series.where((s) => s.status == SeriesStatus.done).length;
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _showSessionModalBottomSheet(
            title: title,
            dateStr: dateStr,
            totalExCount: totalExCount,
            totalDoneSeries: totalDoneSeries,
            exercises: exercises,
            catalogWorkout: catalogWorkout,
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.brandSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: AppColors.brand,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$dateStr · $totalExCount ejercicios',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Ver',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.brandDark,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: AppColors.brandDark,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showSessionModalBottomSheet({
    required String title,
    required String dateStr,
    required int totalExCount,
    required int totalDoneSeries,
    required List<SessionExercise> exercises,
    required Workout catalogWorkout,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            // Drag handle superior
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 44,
              height: 4.5,
              decoration: BoxDecoration(
                color: AppColors.faint,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            // Cabecera del BottomSheet
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          dateStr,
                          style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
            // Resumen de métricas
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.brandSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.fitness_center_rounded, size: 14, color: AppColors.brandDark),
                        const SizedBox(width: 5),
                        Text(
                          '$totalExCount ejercicios',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.brandDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (totalDoneSeries > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.repeat_rounded, size: 14, color: AppColors.muted),
                          const SizedBox(width: 5),
                          Text(
                            '$totalDoneSeries series completadas',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: AppColors.line),
            // Lista de ejercicios con scroll
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 28),
                children: [
                  Text(
                    'Detalle por ejercicio',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (exercises.isNotEmpty)
                    ...exercises.map((ex) => _buildExerciseDetail(ex))
                  else
                    ...catalogWorkout.exercises.map((ex) => _buildCatalogExerciseDetail(ex)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCatalogExerciseDetail(Exercise ex) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/exercises/${ex.pose}.png',
              width: 32,
              height: 32,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Icon(
                Icons.fitness_center_rounded,
                size: 20,
                color: AppColors.brand,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ex.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppColors.ink,
                  ),
                ),
                Text(
                  ex.sets,
                  style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.brandSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'Completado ✓',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.brandDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseDetail(SessionExercise ex) {
    final doneSeries =
        ex.series.where((s) => s.status == SeriesStatus.done).toList();
    final totalSeries = ex.series.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Fila: imagen | nombre del ejercicio | "X series" a la derecha
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/exercises/${ex.pose}.png',
                  width: 32,
                  height: 32,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.fitness_center_rounded,
                    size: 20,
                    color: AppColors.brand,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ex.exerciseName,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppColors.ink,
                  ),
                ),
              ),
              Text(
                '${doneSeries.length} ${doneSeries.length == 1 ? 'serie' : 'series'}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: doneSeries.length == totalSeries
                      ? AppColors.brand
                      : AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Chips de reps/kg/duración por serie (debajo del nombre)
          Padding(
            padding: const EdgeInsets.only(left: 42),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: ex.series.asMap().entries.map((entry) {
                final idx = entry.key + 1;
                final s = entry.value;
                final isDone = s.status == SeriesStatus.done;
                String desc = 'Serie $idx';
                if (s.reps != null && s.reps! > 0) {
                  desc += ': ${s.reps} reps';
                }
                if (s.loadKg != null && s.loadKg! > 0) {
                  desc += ' · ${s.loadKg!.toStringAsFixed(s.loadKg! % 1 == 0 ? 0 : 1)} kg';
                }
                if (s.durationSec != null && s.durationSec! > 0) {
                  desc += ': ${s.durationSec}s';
                }
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDone ? AppColors.brandSoft : AppColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDone ? AppColors.brand.withValues(alpha: 0.3) : AppColors.line,
                    ),
                  ),
                  child: Text(
                    desc,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isDone ? FontWeight.w700 : FontWeight.w500,
                      color: isDone ? AppColors.brandDark : AppColors.muted,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

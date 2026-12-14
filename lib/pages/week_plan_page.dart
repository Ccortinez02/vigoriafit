import 'dart:async';

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/exercise_library.dart';
import '../models/week_plan.dart';
import '../services/store.dart';
import '../services/week_planner.dart';
import 'workout_detail_page.dart';

/// Plan semanal: el usuario elige qué días entrena (y cuánto tiempo/equipo) y
/// cada día de entrenamiento trae una rutina real que se puede abrir, iniciar
/// y editar. Los días no elegidos son de descanso.
class WeekPlanPage extends StatefulWidget {
  const WeekPlanPage({super.key});

  @override
  State<WeekPlanPage> createState() => _WeekPlanPageState();
}

class _WeekPlanPageState extends State<WeekPlanPage> {
  static const _letters = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];

  late Set<int> _days;
  late int _minutes;
  late EquipmentAccess _access;
  int _seed = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final s = AppStore.instance;
    final p = s.profile;
    final plan = s.weekPlan;
    final validPlan = plan != null && !plan.isLegacy && plan.days.length == 7;
    _days = validPlan && plan.trainingDays.length == p.daysPerWeek
        ? plan.trainingDays.toSet()
        : WeekPlanner.defaultTrainingDays(p.daysPerWeek).toSet();
    _minutes = validPlan ? plan.minutes : WeekPlanner.defaultMinutes(p.level);
    _access = validPlan &&
            plan.accessIndex >= 0 &&
            plan.accessIndex < EquipmentAccess.values.length &&
            plan.signature == WeekPlanner.signatureFor(p)
        ? EquipmentAccess.values[plan.accessIndex]
        : EquipmentAccessX.forProfile(p);
    // Sin plan, plan antiguo o perfil cambiado (días, objetivo, nivel,
    // gimnasio o condiciones): se regenera para que siempre coincida.
    if (plan == null || WeekPlanner.isOutdated(plan, p)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _apply());
    }
  }

  bool _configDiffers(WeekPlan? plan) {
    if (plan == null || plan.isLegacy) return true;
    final current = plan.trainingDays.toSet();
    return current.length != _days.length ||
        !current.containsAll(_days) ||
        plan.minutes != _minutes ||
        plan.accessIndex != _access.index;
  }

  Future<void> _apply({bool variation = false}) async {
    if (_days.isEmpty) return;
    setState(() {
      _busy = true;
      if (variation) _seed++;
    });
    final s = AppStore.instance;
    // Mantiene el perfil sincronizado con los días elegidos. Se aplica en
    // memoria al instante; la sincronización remota no bloquea el plan.
    if (s.profile.daysPerWeek != _days.length) {
      unawaited(s.setDaysPerWeek(_days.length).catchError((_) {}));
    }
    final plan = WeekPlanner.build(
      s.profile,
      trainingDays: _days.toList(),
      minutes: _minutes,
      access: _access,
      seed: _seed,
    );
    try {
      await s.saveWeekPlan(plan);
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final plan = AppStore.instance.weekPlan;
        final showPlan = plan != null && !plan.isLegacy && plan.days.length == 7;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Plan semanal',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            actions: [
              IconButton(
                onPressed: _busy || !showPlan ? null : () => _apply(variation: true),
                icon: const Icon(Icons.shuffle_rounded),
                tooltip: 'Variar ejercicios',
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                _config(plan),
                const SizedBox(height: 18),
                if (_busy && !showPlan)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                        child: CircularProgressIndicator(color: AppColors.brand)),
                  )
                else if (showPlan) ...[
                  Text(
                    '${plan.trainingDays.length} días de entreno · '
                    '${7 - plan.trainingDays.length} de descanso',
                    style: TextStyle(
                        fontSize: 13,
                        color: AppColors.muted,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  ...List.generate(7, (i) => _dayCard(plan, i)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _config(WeekPlan? plan) {
    final differs = _configDiffers(plan);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('¿Qué días puedes entrenar?',
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(7, (i) {
              final on = _days.contains(i);
              return InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() {
                  if (on) {
                    if (_days.length > 1) _days.remove(i);
                  } else {
                    _days.add(i);
                  }
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? AppColors.brand : AppColors.surfaceAlt,
                  ),
                  child: Text(_letters[i],
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: on ? Colors.white : AppColors.muted)),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          Text(
            '${_days.length} ${_days.length == 1 ? 'día' : 'días'} por semana',
            style: TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          const SizedBox(height: 14),
          Text('Duración por sesión',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [30, 40, 50, 60, 75]
                .map((m) => ChoiceChip(
                      label: Text('$m min', style: const TextStyle(fontSize: 12)),
                      selected: _minutes == m,
                      selectedColor: AppColors.brandSoft,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _minutes = m),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          Text('Equipamiento',
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          SegmentedButton<EquipmentAccess>(
            segments: const [
              ButtonSegment(
                  value: EquipmentAccess.home,
                  label: Text('Casa', style: TextStyle(fontSize: 12))),
              ButtonSegment(
                  value: EquipmentAccess.homeEquipped,
                  label: Text('Mancuernas', style: TextStyle(fontSize: 12))),
              ButtonSegment(
                  value: EquipmentAccess.gym,
                  label: Text('Gym', style: TextStyle(fontSize: 12))),
            ],
            selected: {_access},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _access = s.first),
          ),
          if (differs && plan != null && !plan.isLegacy) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _busy ? null : () => _apply(),
                icon: const Icon(Icons.check_rounded),
                label: const Text('Actualizar mi plan'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _dayCard(WeekPlan plan, int index) {
    final d = plan.days[index];
    final today = DateTime.now().weekday - 1 == index;
    final w = d.workout;
    final done = today && w != null && AppStore.instance.isWorkoutDoneToday(w.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: today ? AppColors.brandSoft : AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: today ? AppColors.brand : AppColors.line,
            width: today ? 1.4 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: w == null ? AppColors.mintSoft : AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                    done
                        ? Icons.check_circle_rounded
                        : w == null
                            ? Icons.self_improvement_rounded
                            : Icons.bolt_rounded,
                    color: done
                        ? AppColors.success
                        : w == null
                            ? AppColors.mint
                            : AppColors.brand,
                    size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(d.day,
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.ink)),
                        if (today) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.brand,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text('HOY',
                                style: TextStyle(
                                    fontSize: 9.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      w == null
                          ? 'Descanso'
                          : '${w.title} · ${w.exercises.length} ejercicios · ~${w.minutes} min',
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (w != null) ...[
            const SizedBox(height: 10),
            Text(
              w.exercises.take(4).map((e) => e.name).join(' · ') +
                  (w.exercises.length > 4 ? ' · +${w.exercises.length - 4}' : ''),
              style: TextStyle(fontSize: 12.5, color: AppColors.ink, height: 1.35),
            ),
          ],
          const SizedBox(height: 10),
          _tipRow(Icons.fitness_center_rounded, d.workoutTip, AppColors.brand),
          const SizedBox(height: 6),
          _tipRow(Icons.restaurant_rounded, d.mealTip, AppColors.mint),
          if (w != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        WorkoutDetailPage(workout: w, planDayIndex: index))),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(today ? 'Ver y entrenar' : 'Ver rutina'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tipRow(IconData icon, String text, Color color) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: 12.5, color: AppColors.ink, height: 1.3)),
        ),
      ],
    );
  }
}

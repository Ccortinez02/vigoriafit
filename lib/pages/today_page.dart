import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/nutrition.dart';
import '../data/workouts.dart';
import '../models/profile.dart';
import '../models/week_plan.dart';
import '../services/store.dart';
import '../services/week_planner.dart';
import '../widgets/water_glasses.dart';
import 'achievements_page.dart';
import 'settings_page.dart';
import 'week_plan_page.dart';
import 'workout_detail_page.dart';

class TodayTab extends StatelessWidget {
  const TodayTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final s = AppStore.instance;
        final p = s.profile;
        // Si hay un plan semanal vigente, el entreno de hoy sale del plan.
        final plan = s.weekPlan;
        final todayPlan = plan != null && !WeekPlanner.isOutdated(plan, p)
            ? plan.today
            : null;
        final todayIdx = DateTime.now().weekday - 1;
        final restDay = todayPlan != null && todayPlan.isRest;
        final workout = todayPlan?.workout ?? Workouts.todayFor(p);
        final planDayIndex = todayPlan?.workout != null ? todayIdx : null;
        final done = s.isWorkoutDoneToday(workout.id);
        String? nextTraining;
        if (restDay) {
          for (var k = 1; k <= 7; k++) {
            final i = (todayIdx + k) % 7;
            if (plan!.trainingDays.contains(i)) {
              nextTraining = WeekPlan.dayNames[i].toLowerCase();
              break;
            }
          }
        }
        return Scaffold(
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                // Encabezado
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Hola, ${p.name} 👋',
                              style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.ink)),
                          Text(Fmt.date(DateTime.now()),
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.muted)),
                        ],
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AchievementsPage())),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: AppColors.brandSoft,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.military_tech_rounded,
                                size: 16, color: AppColors.brandDark),
                            const SizedBox(width: 4),
                            Text('Nv. ${s.level}',
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.brandDark)),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const SettingsPage())),
                      icon: Icon(Icons.settings_outlined, color: AppColors.muted),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Accesos rápidos: plan semanal IA + logros
                Row(
                  children: [
                    Expanded(
                      child: _quickAccess(
                        context,
                        emoji: '🗓️',
                        title: 'Plan semanal',
                        subtitle: '${p.daysPerWeek} días por semana',
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const WeekPlanPage())),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _quickAccess(
                        context,
                        emoji: '🏆',
                        title: 'Logros',
                        subtitle: '${s.level} · nivel actual',
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const AchievementsPage())),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Tarjeta hero: objetivo + racha
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: [AppColors.brand, AppColors.brandDark],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(p.goal.emoji,
                              style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 8),
                          Text('Tu objetivo',
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  fontSize: 13.5)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(p.goal.label,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w800)),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          _heroStat('🔥', '${s.streak}', 'días de racha'),
                          const SizedBox(width: 12),
                          _heroStat('💪', '${s.workoutsThisWeek}', 'entrenos/sem'),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Entreno de hoy
                _sectionTitle('Entreno de hoy'),
                const SizedBox(height: 8),
                if (restDay)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: AppColors.mintSoft,
                                  borderRadius: BorderRadius.circular(13),
                                ),
                                child: const Icon(Icons.self_improvement_rounded,
                                    color: AppColors.mint),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Hoy toca descanso',
                                        style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.ink)),
                                    Text(
                                        nextTraining != null
                                            ? 'Camina o estira. Próximo entreno: $nextTraining.'
                                            : 'Camina o estira suave.',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.muted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const WeekPlanPage())),
                              icon: const Icon(Icons.calendar_month_rounded),
                              label: const Text('Ver plan semanal'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: AppColors.brandSoft,
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: const Icon(Icons.fitness_center_rounded,
                                  color: AppColors.brand),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(workout.title,
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.ink)),
                                  Text('${workout.minutes} min · ${workout.focus}',
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: AppColors.muted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: done
                              ? OutlinedButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                          builder: (_) => WorkoutDetailPage(planDayIndex: planDayIndex,
                                              workout: workout))),
                                  icon: const Icon(Icons.check_circle_rounded,
                                      color: AppColors.success),
                                  label: const Text('¡Completado hoy!'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.success,
                                    side:
                                        const BorderSide(color: AppColors.success),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                  ),
                                )
                              : ElevatedButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                          builder: (_) => WorkoutDetailPage(planDayIndex: planDayIndex,
                                              workout: workout))),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: const Text('Empezar entreno'),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Agua
                _sectionTitle('Hidratación'),
                const SizedBox(height: 8),
                _waterCard(s),
                const SizedBox(height: 16),

                // Menú sugerido
                _sectionTitle('Comida sugerida hoy'),
                const SizedBox(height: 8),
                _menuPreview(p.goal),
                const SizedBox(height: 16),

                // Consejo
                _tipCard(),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _quickAccess(BuildContext context,
      {required String emoji,
      required String title,
      required String subtitle,
      required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 22)),
            const SizedBox(height: 8),
            Text(title,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            Text(subtitle,
                style: TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
        ),
      ),
    );
  }

  Widget _heroStat(String emoji, String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
                Text(label,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 10.5)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _waterCard(AppStore s) => const WaterGlassesCard(compact: true);

  Widget _menuPreview(Goal goal) {
    final menu = Nutrition.dayMenu(goal);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: menu.entries.map((e) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Text(e.key.emoji, style: const TextStyle(fontSize: 18)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.key.label,
                            style: TextStyle(
                                fontSize: 12, color: AppColors.muted)),
                        Text(e.value.name,
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.ink)),
                      ],
                    ),
                  ),
                  Text('${e.value.kcal} kcal',
                      style: TextStyle(fontSize: 12, color: AppColors.faint)),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _tipCard() {
    final tip = Nutrition.tips[DateTime.now().day % Nutrition.tips.length];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.mintSoft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Text('💡', style: TextStyle(fontSize: 22)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(tip,
                style: TextStyle(
                    fontSize: 13.5,
                    color: AppColors.ink,
                    height: 1.35,
                    fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t) => Text(t,
      style: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink));
}

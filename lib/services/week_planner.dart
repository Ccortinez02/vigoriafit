import '../data/exercise_library.dart';
import '../models/profile.dart';
import '../models/week_plan.dart';
import '../models/workout.dart';
import 'routine_generator.dart';

/// Plantilla de un día de entrenamiento dentro de una división semanal.
class DayTemplate {
  final String title;
  final Set<MuscleGroup> muscles;
  const DayTemplate(this.title, this.muscles);
}

/// Arma el plan semanal respetando EXACTAMENTE los días que el usuario puede
/// entrenar. Cada día de entrenamiento lleva una rutina real generada desde la
/// biblioteca de ejercicios (según equipamiento, nivel y condiciones).
class WeekPlanner {
  WeekPlanner._();

  static const fullA = DayTemplate('Full body A', {
    MuscleGroup.cuadriceps, MuscleGroup.pecho, MuscleGroup.espalda, MuscleGroup.core,
  });
  static const fullB = DayTemplate('Full body B', {
    MuscleGroup.gluteos, MuscleGroup.femorales, MuscleGroup.espalda,
    MuscleGroup.hombros, MuscleGroup.core,
  });
  static const fullC = DayTemplate('Full body C', {
    MuscleGroup.cuadriceps, MuscleGroup.pecho, MuscleGroup.hombros,
    MuscleGroup.biceps, MuscleGroup.triceps,
  });
  static const push = DayTemplate('Empuje: pecho, hombros y tríceps', {
    MuscleGroup.pecho, MuscleGroup.hombros, MuscleGroup.triceps,
  });
  static const pull = DayTemplate('Tirón: espalda y bíceps', {
    MuscleGroup.espalda, MuscleGroup.biceps, MuscleGroup.core,
  });
  static const legs = DayTemplate('Piernas y glúteos', {
    MuscleGroup.cuadriceps, MuscleGroup.femorales, MuscleGroup.gluteos,
    MuscleGroup.gemelos,
  });
  static const upper = DayTemplate('Torso', {
    MuscleGroup.pecho, MuscleGroup.espalda, MuscleGroup.hombros,
    MuscleGroup.biceps, MuscleGroup.triceps,
  });
  static const lower = DayTemplate('Pierna y core', {
    MuscleGroup.cuadriceps, MuscleGroup.femorales, MuscleGroup.gluteos,
    MuscleGroup.core,
  });
  static const recovery = DayTemplate('Movilidad y cardio suave', {
    MuscleGroup.cardio, MuscleGroup.movilidad,
  });

  /// Días por defecto, repartidos para dejar descanso entre sesiones.
  /// 0 = lunes … 6 = domingo.
  static List<int> defaultTrainingDays(int n) => switch (n.clamp(1, 7)) {
        1 => [0],
        2 => [0, 3],
        3 => [0, 2, 4],
        4 => [0, 1, 3, 4],
        5 => [0, 1, 2, 4, 5],
        6 => [0, 1, 2, 3, 4, 5],
        _ => [0, 1, 2, 3, 4, 5, 6],
      };

  /// Duración sugerida por sesión según nivel.
  static int defaultMinutes(Level l) => switch (l) {
        Level.beginner => 40,
        Level.intermediate => 50,
        Level.advanced => 60,
      };

  /// División semanal según la cantidad de días.
  static List<DayTemplate> splitFor(int n, Level level) => switch (n.clamp(1, 7)) {
        1 => [fullA],
        2 => [fullA, fullB],
        3 => level == Level.beginner ? [fullA, fullB, fullC] : [push, pull, legs],
        4 => [upper, lower, upper, lower],
        5 => [push, pull, legs, upper, lower],
        6 => [push, pull, legs, push, pull, legs],
        _ => [push, pull, legs, push, pull, legs, recovery],
      };

  /// Huella del perfil: si cambia, el plan queda desactualizado.
  static String signatureFor(Profile p) =>
      '${p.goal.index}|${p.level.index}|${p.hasGym}|'
      '${(p.conditions.map((c) => c.index).toList()..sort()).join(',')}';

  /// True si el plan ya no corresponde al perfil actual.
  static bool isOutdated(WeekPlan plan, Profile p) =>
      plan.isLegacy ||
      plan.days.length != 7 ||
      plan.signature != signatureFor(p) ||
      plan.trainingDays.length != p.daysPerWeek;

  static String _restMeal(Goal g) => switch (g) {
        Goal.loseFat =>
          'Día de descanso: baja un poco los carbohidratos y mantén la proteína alta.',
        Goal.gainMuscle =>
          'Aunque descanses, come tus calorías: el músculo se construye hoy.',
        _ => 'Come variado: verduras, una fuente de proteína en cada comida y agua.',
      };

  static String _trainingMeal(Goal g, int proteinGrams) => switch (g) {
        Goal.loseFat =>
          'Proteína en cada comida (~$proteinGrams g al día) y carbohidratos cerca del entreno.',
        Goal.gainMuscle =>
          'Come carbohidratos + proteína 1-2 h antes y después de entrenar (~$proteinGrams g/día).',
        _ => 'Prioriza proteína (~$proteinGrams g al día) y verduras en tus comidas.',
      };

  static const _trainingTips = [
    'Calienta 5-10 min. Cuando completes todas las repeticiones, sube un poco la carga.',
    'Controla la bajada de cada repetición (2-3 seg). La técnica va antes que el peso.',
    'Anota tus cargas en cada ejercicio para que la app te sugiera cuándo subir.',
    'Respeta los descansos entre series para rendir en todas.',
  ];

  /// Genera el plan semanal.
  ///
  /// [trainingDays]: índices 0-6 elegidos por el usuario. Si es null, se
  /// reparten [Profile.daysPerWeek] días automáticamente.
  static WeekPlan build(
    Profile p, {
    List<int>? trainingDays,
    int? minutes,
    EquipmentAccess? access,
    int seed = 0,
    DateTime? now,
  }) {
    final generatedAt = now ?? DateTime.now();
    final days = (trainingDays ?? defaultTrainingDays(p.daysPerWeek))
        .where((d) => d >= 0 && d < 7)
        .toSet()
        .toList()
      ..sort();
    if (days.isEmpty) days.add(0);
    final mins = minutes ?? defaultMinutes(p.level);
    final acc = access ?? EquipmentAccessX.forProfile(p);
    final split = splitFor(days.length, p.level);
    final stamp = generatedAt.millisecondsSinceEpoch;

    final plans = List.generate(7, (i) {
      final name = WeekPlan.dayNames[i];
      final slot = days.indexOf(i);
      if (slot < 0) {
        return DayPlan(
          name,
          'Descanso',
          'Camina 20-30 min o estira suave. Recuperarte también es entrenar.',
          _restMeal(p.goal),
        );
      }
      final template = split[slot % split.length];
      // Si la plantilla se repite en la semana, distingue con A/B.
      final repeats = days
          .asMap()
          .keys
          .where((k) => split[k % split.length] == template)
          .toList();
      final title = repeats.length > 1 && !template.title.startsWith('Full body')
          ? '${template.title} ${String.fromCharCode(65 + repeats.indexOf(slot))}'
          : template.title;
      final muscles = {...template.muscles};
      // Para bajar grasa se agrega un bloque corto de cardio al final.
      if (p.goal == Goal.loseFat && template != recovery) {
        muscles.add(MuscleGroup.cardio);
      }
      final request = RoutineRequest(
        muscles: muscles,
        minutes: template == recovery ? 30 : mins,
        access: acc,
        level: p.level,
        goal: p.goal,
        conditions: List.of(p.conditions),
        title: title,
      );
      final routine = RoutineGenerator.local(
        request,
        // Semilla distinta por día para que las plantillas repetidas varíen.
        seed: seed * 31 + slot * 7 + i,
        id: '${Workout.planPrefix}${i}_$stamp',
      ).workout;
      return DayPlan(
        name,
        title,
        _trainingTips[slot % _trainingTips.length],
        _trainingMeal(p.goal, p.proteinGrams),
        workout: routine,
      );
    });

    return WeekPlan(
      generatedAt,
      plans,
      trainingDays: days,
      minutes: mins,
      accessIndex: acc.index,
      signature: signatureFor(p),
    );
  }
}

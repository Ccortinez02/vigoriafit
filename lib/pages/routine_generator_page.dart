import 'package:flutter/material.dart';

import '../core/ai_config.dart';
import '../core/theme.dart';
import '../data/exercise_library.dart';
import '../models/workout.dart';
import '../services/ai_adapter.dart';
import '../services/routine_generator.dart';
import '../services/store.dart';
import '../widgets/exercise_image.dart';
import 'exercise_picker_page.dart';
import 'routine_builder_page.dart';
import 'workout_detail_page.dart';

/// "Crear con IA": el usuario elige qué quiere entrenar (p. ej. pecho, espalda
/// y hombros), cuánto tiempo tiene y con qué equipo; la IA arma la rutina con
/// ejercicios de la biblioteca. Sin conexión, se arma por reglas.
class RoutineGeneratorPage extends StatefulWidget {
  final Set<MuscleGroup>? initialMuscles;
  const RoutineGeneratorPage({super.key, this.initialMuscles});

  @override
  State<RoutineGeneratorPage> createState() => _RoutineGeneratorPageState();
}

class _RoutineGeneratorPageState extends State<RoutineGeneratorPage> {
  final _adapter = kUseGeminiAI ? GeminiAdapter() : null;
  final _notes = TextEditingController();
  late Set<MuscleGroup> _muscles;
  int _minutes = 45;
  late EquipmentAccess _access;
  bool _loading = false;
  int _seed = 0;
  GeneratedRoutine? _result;

  static const _presets = <String, Set<MuscleGroup>>{
    'Pecho, espalda y hombros': {
      MuscleGroup.pecho, MuscleGroup.espalda, MuscleGroup.hombros,
    },
    'Empuje': {MuscleGroup.pecho, MuscleGroup.hombros, MuscleGroup.triceps},
    'Tirón': {MuscleGroup.espalda, MuscleGroup.biceps},
    'Piernas': {
      MuscleGroup.cuadriceps, MuscleGroup.femorales, MuscleGroup.gluteos,
      MuscleGroup.gemelos,
    },
    'Brazos': {MuscleGroup.biceps, MuscleGroup.triceps},
    'Glúteos y core': {MuscleGroup.gluteos, MuscleGroup.core},
    'Full body': {
      MuscleGroup.cuadriceps, MuscleGroup.pecho, MuscleGroup.espalda,
      MuscleGroup.hombros, MuscleGroup.core,
    },
  };

  static const _selectable = [
    MuscleGroup.pecho,
    MuscleGroup.espalda,
    MuscleGroup.hombros,
    MuscleGroup.biceps,
    MuscleGroup.triceps,
    MuscleGroup.cuadriceps,
    MuscleGroup.femorales,
    MuscleGroup.gluteos,
    MuscleGroup.gemelos,
    MuscleGroup.core,
    MuscleGroup.cardio,
    MuscleGroup.movilidad,
  ];

  @override
  void initState() {
    super.initState();
    final p = AppStore.instance.profile;
    _muscles = {...?widget.initialMuscles};
    _access = EquipmentAccessX.forProfile(p);
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  RoutineRequest get _request => RoutineRequest.forProfile(
        AppStore.instance.profile,
        muscles: _muscles,
        minutes: _minutes,
        access: _access,
        notes: _notes.text,
      );

  Future<void> _generate({bool again = false}) async {
    if (_muscles.isEmpty) {
      _snack('Elige al menos un grupo muscular.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      if (again) _seed++;
    });
    final result = await RoutineGenerator.generate(
      _request,
      adapter: _adapter,
      seed: _seed,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _result = result;
    });
  }

  Future<void> _saveAndOpen(Workout w) async {
    try {
      await AppStore.instance.saveCustomWorkout(w);
    } catch (e) {
      _snack('No se pudo guardar la rutina.');
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => WorkoutDetailPage(workout: w)),
    );
  }

  Future<void> _edit(Workout w) async {
    final edited = await Navigator.of(context).push<Workout>(
      MaterialPageRoute(builder: (_) => RoutineBuilderPage(initial: w)),
    );
    if (edited == null) return;
    await _saveAndOpen(edited);
  }

  void _snack(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crear rutina con IA',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            _sectionTitle('¿Qué quieres entrenar hoy?'),
            const SizedBox(height: 8),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: _presets.entries.map((e) {
                  final active = _muscles.length == e.value.length &&
                      _muscles.containsAll(e.value);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      avatar: Icon(Icons.bolt_rounded,
                          size: 15, color: active ? AppColors.brand : AppColors.muted),
                      label: Text(e.key, style: const TextStyle(fontSize: 12.5)),
                      backgroundColor: active ? AppColors.brandSoft : null,
                      onPressed: () => setState(() => _muscles = {...e.value}),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _selectable.map((m) {
                final on = _muscles.contains(m);
                return FilterChip(
                  label: Text(m.label),
                  selected: on,
                  selectedColor: AppColors.brandSoft,
                  checkmarkColor: AppColors.brand,
                  onSelected: (_) => setState(() {
                    on ? _muscles.remove(m) : _muscles.add(m);
                  }),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),
            _sectionTitle('Tiempo disponible'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [20, 30, 45, 60, 75, 90]
                  .map((m) => ChoiceChip(
                        label: Text('$m min'),
                        selected: _minutes == m,
                        selectedColor: AppColors.brandSoft,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _minutes = m),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 20),
            _sectionTitle('¿Dónde entrenas?'),
            const SizedBox(height: 8),
            SegmentedButton<EquipmentAccess>(
              segments: const [
                ButtonSegment(
                    value: EquipmentAccess.home,
                    label: Text('Casa', style: TextStyle(fontSize: 12.5)),
                    icon: Icon(Icons.home_rounded, size: 16)),
                ButtonSegment(
                    value: EquipmentAccess.homeEquipped,
                    label: Text('Mancuernas', style: TextStyle(fontSize: 12.5)),
                    icon: Icon(Icons.fitness_center_rounded, size: 16)),
                ButtonSegment(
                    value: EquipmentAccess.gym,
                    label: Text('Gym', style: TextStyle(fontSize: 12.5)),
                    icon: Icon(Icons.store_rounded, size: 16)),
              ],
              selected: {_access},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _access = s.first),
            ),
            const SizedBox(height: 20),
            _sectionTitle('Algo más (opcional)'),
            const SizedBox(height: 8),
            TextField(
              controller: _notes,
              maxLength: 200,
              maxLines: 2,
              minLines: 1,
              decoration: const InputDecoration(
                hintText: 'Ej: enfocarme en pecho superior, sin saltos, '
                    'quiero terminar con abdominales…',
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _loading ? null : () => _generate(),
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(_loading ? 'Armando tu rutina…' : 'Generar rutina'),
            ),
            if (_result != null && !_loading) ...[
              const SizedBox(height: 24),
              _resultCard(_result!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Text(t,
      style: TextStyle(
          fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink));

  Widget _resultCard(GeneratedRoutine r) {
    final w = r.workout;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.brand.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(w.title,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: r.fromAi ? AppColors.brandSoft : AppColors.mintSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(r.fromAi ? '✨ IA' : 'Reglas',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: r.fromAi ? AppColors.brandDark : AppColors.mint)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('${w.exercises.length} ejercicios · ~${w.minutes} min · ${_access.label}',
              style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
          if (r.tip != null) ...[
            const SizedBox(height: 10),
            _note(Icons.lightbulb_outline_rounded, r.tip!, AppColors.brand),
          ],
          if (r.fallbackReason != null) ...[
            const SizedBox(height: 10),
            _note(Icons.cloud_off_rounded, r.fallbackReason!, AppColors.muted),
          ],
          if (r.uncovered.isNotEmpty) ...[
            const SizedBox(height: 10),
            _note(
                Icons.info_outline_rounded,
                'Sin ejercicios de ${r.uncovered.map((m) => m.label.toLowerCase()).join(', ')} '
                'para "${_access.label.toLowerCase()}". Prueba con otro equipamiento.',
                AppColors.warn),
          ],
          const SizedBox(height: 12),
          ...w.exercises.map((e) {
            final def = ExerciseLibrary.resolve(e.pose);
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: def == null ? null : () => showExerciseInfo(context, def),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    ExerciseImage(pose: e.pose, width: 52, height: 42, radius: 9),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.name,
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink)),
                          Text(def?.primary.label ?? '',
                              style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                        ],
                      ),
                    ),
                    Text(e.sets,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.brand)),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _generate(again: true),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Otra'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _edit(w),
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('Editar'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _saveAndOpen(w),
              icon: const Icon(Icons.bookmark_add_rounded),
              label: const Text('Guardar en mis rutinas'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(IconData icon, String text, Color color) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 12.5, color: AppColors.ink, height: 1.35)),
          ),
        ],
      );
}

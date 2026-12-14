import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/theme.dart';
import '../data/exercise_library.dart';
import '../models/workout.dart';
import '../services/routine_generator.dart';
import '../services/store.dart';
import '../widgets/exercise_image.dart';
import 'exercise_picker_page.dart';

/// Editor de rutinas: agrega, reordena, reemplaza y ajusta ejercicios.
///
/// No guarda por sí mismo: devuelve la rutina editada con `Navigator.pop`
/// y quien la abrió decide dónde persistirla (mis rutinas o plan semanal).
class RoutineBuilderPage extends StatefulWidget {
  final Workout? initial;
  final String saveLabel;
  final String? heading;

  const RoutineBuilderPage({
    super.key,
    this.initial,
    this.saveLabel = 'Guardar rutina',
    this.heading,
  });

  /// Rutina vacía nueva con id propio.
  static Workout blank() {
    final p = AppStore.instance.profile;
    return Workout(
      id: '${Workout.customPrefix}${const Uuid().v4()}',
      title: '',
      focus: '',
      minutes: 0,
      needsGym: false,
      goal: p.goal,
      exercises: const [],
    );
  }

  @override
  State<RoutineBuilderPage> createState() => _RoutineBuilderPageState();
}

class _RoutineBuilderPageState extends State<RoutineBuilderPage> {
  late final Workout _base;
  late final TextEditingController _title;
  late List<Exercise> _exercises;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _base = widget.initial ?? RoutineBuilderPage.blank();
    _title = TextEditingController(text: _base.title);
    _exercises = List.of(_base.exercises);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  EquipmentAccess get _access {
    final p = AppStore.instance.profile;
    return EquipmentAccessX.forProfile(p);
  }

  Exercise _fromDef(ExerciseDef d) {
    final p = AppStore.instance.profile;
    final rx = RoutineGenerator.prescription(d, p.goal, p.level);
    return d.toExercise(sets: rx.sets, rest: rx.rest);
  }

  Set<MuscleGroup> get _muscles => _exercises
      .map((e) => ExerciseLibrary.resolve(e.pose)?.primary)
      .whereType<MuscleGroup>()
      .toSet();

  String _autoTitle() =>
      _muscles.isEmpty ? 'Mi rutina' : RoutineGenerator.titleFor(_muscles);

  Future<void> _add() async {
    final room = Workout.maxExercises - _exercises.length;
    if (room <= 0) {
      _snack('Máximo ${Workout.maxExercises} ejercicios por rutina.');
      return;
    }
    final picked = await Navigator.of(context).push<List<ExerciseDef>>(
      MaterialPageRoute(
        builder: (_) => ExercisePickerPage(
          initialAccess: _access,
          excludeIds: _exercises.map((e) => e.pose).toSet(),
        ),
      ),
    );
    if (picked == null || picked.isEmpty) return;
    setState(() {
      _exercises.addAll(picked.take(room).map(_fromDef));
      _dirty = true;
    });
    if (picked.length > room) {
      _snack('Se agregaron $room: el máximo es ${Workout.maxExercises} ejercicios.');
    }
  }

  Future<void> _replace(int index) async {
    final current = _exercises[index];
    final def = ExerciseLibrary.resolve(current.pose);
    final picked = await Navigator.of(context).push<ExerciseDef>(
      MaterialPageRoute(
        builder: (_) => ExercisePickerPage(
          single: true,
          title: 'Reemplazar ${current.name}',
          initialMuscle: def?.primary,
          initialAccess: _access,
          excludeIds: _exercises.map((e) => e.pose).toSet(),
          suggestions: def == null
              ? null
              : ExerciseLibrary.alternativesFor(def, access: _access),
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _exercises[index] = _fromDef(picked);
      _dirty = true;
    });
  }

  Future<void> _editSets(int index) async {
    final updated = await showDialog<Exercise>(
      context: context,
      builder: (_) => _SetsDialog(exercise: _exercises[index]),
    );
    if (updated == null) return;
    setState(() {
      _exercises[index] = updated;
      _dirty = true;
    });
  }

  void _remove(int index) {
    final removed = _exercises[index];
    setState(() {
      _exercises.removeAt(index);
      _dirty = true;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Quitaste ${removed.name}'),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () => setState(() =>
              _exercises.insert(index.clamp(0, _exercises.length), removed)),
        ),
      ));
  }

  void _save() {
    if (_exercises.isEmpty) {
      _snack('Agrega al menos un ejercicio.');
      return;
    }
    final title = _title.text.trim().isEmpty ? _autoTitle() : _title.text.trim();
    final needsGym = _exercises.any((e) {
      final d = ExerciseLibrary.resolve(e.pose);
      return d?.needsGym ?? _base.needsGym;
    });
    final muscles = _muscles;
    final result = _base.copyWith(
      title: title.length > 50 ? title.substring(0, 50) : title,
      focus: muscles.isEmpty
          ? _base.focus
          : '${RoutineGenerator.titleFor(muscles)} · ${needsGym ? 'gym' : 'en casa'}',
      minutes: Workout.estimateMinutes(_exercises),
      needsGym: needsGym,
      exercises: List.unmodifiable(_exercises),
    );
    Navigator.pop(context, result);
  }

  void _snack(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Descartar cambios?'),
        content: const Text('Tienes cambios sin guardar en esta rutina.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Seguir editando')),
          TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Descartar')),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final minutes = Workout.estimateMinutes(_exercises);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          _dirty = false;
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.heading ?? (_base.exercises.isEmpty ? 'Nueva rutina' : 'Editar rutina'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: TextField(
                  controller: _title,
                  maxLength: 50,
                  onChanged: (_) => _dirty = true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: 'Nombre de la rutina',
                    hintText: _autoTitle(),
                    counterText: '',
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Icon(Icons.format_list_numbered_rounded,
                        size: 16, color: AppColors.muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _exercises.isEmpty
                            ? 'Sin ejercicios'
                            : '${_exercises.length} ejercicios · ~$minutes min',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: AppColors.muted),
                      ),
                    ),
                    if (_exercises.length > 1)
                      Flexible(
                        child: Text('Arrastra para ordenar',
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(fontSize: 11, color: AppColors.faint)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _exercises.isEmpty
                    ? _empty()
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: _exercises.length,
                        onReorder: (from, to) => setState(() {
                          if (to > from) to--;
                          final e = _exercises.removeAt(from);
                          _exercises.insert(to, e);
                          _dirty = true;
                        }),
                        itemBuilder: (_, i) => _tile(i),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _add,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Agregar'),
                        style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: _exercises.isEmpty ? null : _save,
                        icon: const Icon(Icons.check_rounded),
                        label: Text(widget.saveLabel),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.playlist_add_rounded, size: 52, color: AppColors.faint),
            const SizedBox(height: 10),
            Text('Agrega ejercicios desde la biblioteca.\n'
                'Puedes buscar por nombre o filtrar por músculo.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, height: 1.4)),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.search_rounded),
              label: const Text('Buscar ejercicios'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(int i) {
    final e = _exercises[i];
    final def = ExerciseLibrary.resolve(e.pose);
    return Padding(
      key: ValueKey('${e.pose}|${e.name}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () => _editSets(i),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(Icons.drag_indicator_rounded, color: AppColors.faint),
                  ),
                ),
                ExerciseImage(pose: e.pose, width: 56, height: 46, radius: 9),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(
                        '${e.sets} · descanso ${e.restSeconds}s'
                        '${def != null ? ' · ${def.primary.label}' : ''}',
                        style: TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: AppColors.muted),
                  onSelected: (v) {
                    switch (v) {
                      case 'sets':
                        _editSets(i);
                      case 'swap':
                        _replace(i);
                      case 'info':
                        if (def != null) showExerciseInfo(context, def);
                      case 'delete':
                        _remove(i);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                        value: 'sets',
                        child: ListTile(
                            leading: Icon(Icons.tune_rounded),
                            title: Text('Series y descanso'),
                            dense: true,
                            contentPadding: EdgeInsets.zero)),
                    const PopupMenuItem(
                        value: 'swap',
                        child: ListTile(
                            leading: Icon(Icons.swap_horiz_rounded),
                            title: Text('Reemplazar'),
                            dense: true,
                            contentPadding: EdgeInsets.zero)),
                    if (def != null)
                      const PopupMenuItem(
                          value: 'info',
                          child: ListTile(
                              leading: Icon(Icons.info_outline_rounded),
                              title: Text('Ver técnica'),
                              dense: true,
                              contentPadding: EdgeInsets.zero)),
                    const PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                            leading: Icon(Icons.delete_outline_rounded,
                                color: AppColors.danger),
                            title: Text('Quitar',
                                style: TextStyle(color: AppColors.danger)),
                            dense: true,
                            contentPadding: EdgeInsets.zero)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Diálogo para ajustar series, repeticiones/tiempo y descanso.
class _SetsDialog extends StatefulWidget {
  final Exercise exercise;
  const _SetsDialog({required this.exercise});

  @override
  State<_SetsDialog> createState() => _SetsDialogState();
}

class _SetsDialogState extends State<_SetsDialog> {
  late int _series;
  late final TextEditingController _reps;
  late int _rest;

  static const _restOptions = [0, 20, 30, 45, 60, 75, 90, 120, 150, 180];

  @override
  void initState() {
    super.initState();
    final m = RegExp(r'^\s*(\d+)\s*x\s*(.+)$').firstMatch(widget.exercise.sets);
    if (m != null) {
      _series = int.parse(m.group(1)!).clamp(1, 10);
      _reps = TextEditingController(text: m.group(2)!.trim());
    } else {
      _series = 1;
      _reps = TextEditingController(text: widget.exercise.sets.trim());
    }
    _rest = widget.exercise.restSeconds;
  }

  @override
  void dispose() {
    _reps.dispose();
    super.dispose();
  }

  String get _composed {
    final reps = _reps.text.trim().isEmpty ? '10' : _reps.text.trim();
    if (_series == 1 && RegExp(r'min|seg|reps').hasMatch(reps)) return reps;
    return '$_series x $reps';
  }

  @override
  Widget build(BuildContext context) {
    final restValues = {..._restOptions, _rest}.toList()..sort();
    return AlertDialog(
      title: Text(widget.exercise.name, style: const TextStyle(fontSize: 17)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Series', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
          Row(
            children: [
              IconButton(
                onPressed: _series > 1 ? () => setState(() => _series--) : null,
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Text('$_series',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              IconButton(
                onPressed: _series < 10 ? () => setState(() => _series++) : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _reps,
            maxLength: 16,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Repeticiones o tiempo',
              hintText: '8-10, 12 c/pierna, 30 seg',
              counterText: '',
            ),
          ),
          const SizedBox(height: 14),
          Text('Descanso entre series',
              style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: restValues
                .map((s) => ChoiceChip(
                      label: Text(s == 0 ? 'Sin' : '${s}s',
                          style: const TextStyle(fontSize: 12)),
                      selected: _rest == s,
                      selectedColor: AppColors.brandSoft,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _rest = s),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          Text('Quedará: $_composed · ${_rest}s',
              style: const TextStyle(
                  fontWeight: FontWeight.w700, color: AppColors.brand)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        ElevatedButton(
          onPressed: () => Navigator.pop(
              context, widget.exercise.copyWith(sets: _composed, restSeconds: _rest)),
          child: const Text('Listo'),
        ),
      ],
    );
  }
}

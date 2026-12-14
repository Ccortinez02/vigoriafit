import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/exercise_library.dart';
import '../services/store.dart';
import '../widgets/exercise_image.dart';

/// Buscador de ejercicios de la biblioteca.
///
/// - Modo múltiple: devuelve `List<ExerciseDef>` con los elegidos.
/// - Modo único ([single] = true): devuelve un solo `ExerciseDef` (para
///   reemplazar un ejercicio).
class ExercisePickerPage extends StatefulWidget {
  final bool single;
  final MuscleGroup? initialMuscle;
  final EquipmentAccess? initialAccess;
  final Set<String> excludeIds;
  final String? title;

  /// Si se indica, muestra primero estas alternativas (modo reemplazo).
  final List<ExerciseDef>? suggestions;

  const ExercisePickerPage({
    super.key,
    this.single = false,
    this.initialMuscle,
    this.initialAccess,
    this.excludeIds = const {},
    this.title,
    this.suggestions,
  });

  @override
  State<ExercisePickerPage> createState() => _ExercisePickerPageState();
}

class _ExercisePickerPageState extends State<ExercisePickerPage> {
  final _query = TextEditingController();
  MuscleGroup? _muscle;
  EquipmentAccess? _access;
  final List<ExerciseDef> _selected = [];

  @override
  void initState() {
    super.initState();
    _muscle = widget.initialMuscle;
    _access = widget.initialAccess;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<ExerciseDef> get _results {
    final found = ExerciseLibrary.search(
      query: _query.text,
      muscle: _muscle,
      access: _access,
    ).where((e) => !widget.excludeIds.contains(e.id)).toList();
    final sugg = widget.suggestions;
    if (sugg == null || _query.text.isNotEmpty) return found;
    // Sugerencias primero, sin duplicar.
    final ids = sugg.map((e) => e.id).toSet();
    return [
      ...sugg.where(found.contains),
      ...found.where((e) => !ids.contains(e.id)),
    ];
  }

  void _toggle(ExerciseDef e) {
    if (widget.single) {
      Navigator.pop(context, e);
      return;
    }
    setState(() {
      if (_selected.contains(e)) {
        _selected.remove(e);
      } else {
        _selected.add(e);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final conditions = AppStore.instance.profile.conditions;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title ?? (widget.single ? 'Reemplazar ejercicio' : 'Agregar ejercicios'),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Buscar: "press", "remo", "glúteo"…',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(_query.clear),
                        ),
                  isDense: true,
                ),
              ),
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _chip('Todos', _muscle == null, () => setState(() => _muscle = null)),
                  ...MuscleGroup.values.map((m) => _chip(
                        m.label,
                        _muscle == m,
                        () => setState(() => _muscle = _muscle == m ? null : m),
                      )),
                ],
              ),
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _chip('Todo el equipo', _access == null,
                      () => setState(() => _access = null),
                      icon: Icons.all_inclusive_rounded),
                  ...EquipmentAccess.values.map((a) => _chip(
                        a.label,
                        _access == a,
                        () => setState(() => _access = _access == a ? null : a),
                        icon: switch (a) {
                          EquipmentAccess.home => Icons.home_rounded,
                          EquipmentAccess.homeEquipped => Icons.fitness_center_rounded,
                          EquipmentAccess.gym => Icons.store_rounded,
                        },
                      )),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: results.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No encontramos ejercicios con esos filtros.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.muted),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                      itemCount: results.length,
                      itemBuilder: (_, i) {
                        final e = results[i];
                        final isSuggestion = widget.suggestions?.contains(e) ?? false;
                        return _tile(e, conditions, isSuggestion && _query.text.isEmpty);
                      },
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: widget.single || _selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context, List.of(_selected)),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_selected.length == 1
                      ? 'Agregar 1 ejercicio'
                      : 'Agregar ${_selected.length} ejercicios'),
                ),
              ),
            ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
      child: FilterChip(
        avatar: icon == null ? null : Icon(icon, size: 15),
        label: Text(label, style: const TextStyle(fontSize: 12.5)),
        selected: selected,
        showCheckmark: false,
        selectedColor: AppColors.brandSoft,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _tile(ExerciseDef e, List conditions, bool suggested) {
    final selected = _selected.contains(e);
    final warn = e.avoid.any(conditions.contains);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: () => _toggle(e),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandSoft : AppColors.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
                color: selected ? AppColors.brand : AppColors.line,
                width: selected ? 1.4 : 1),
          ),
          child: Row(
            children: [
              ExerciseImage(pose: e.id, width: 64, height: 52, radius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.name,
                        style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                      '${e.primary.label} · ${e.equipment.label}'
                      '${e.compound ? ' · compuesto' : ''}',
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    if (suggested || warn) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (suggested)
                            const Text('Alternativa sugerida',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: AppColors.brand,
                                    fontWeight: FontWeight.w700)),
                          if (suggested && warn) const SizedBox(width: 8),
                          if (warn)
                            const Text('Revisa por tu condición',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: AppColors.warn,
                                    fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Ver técnica',
                icon: Icon(Icons.info_outline_rounded, color: AppColors.faint, size: 20),
                onPressed: () => showExerciseInfo(context, e),
              ),
              if (!widget.single)
                Icon(
                  selected ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                  color: selected ? AppColors.brand : AppColors.faint,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hoja con la técnica de un ejercicio de la biblioteca (foto animada).
Future<void> showExerciseInfo(BuildContext context, ExerciseDef e) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(bottom: 14),
                width: 44,
                height: 4.5,
                decoration: BoxDecoration(
                    color: AppColors.faint, borderRadius: BorderRadius.circular(3)),
              ),
            ),
            AspectRatio(
              aspectRatio: 3 / 2,
              child: ExerciseImage(pose: e.id, animate: true, radius: 18),
            ),
            const SizedBox(height: 14),
            Text(e.name,
                style: TextStyle(
                    fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _pill(e.primary.label, AppColors.brand),
                ...e.secondary.map((m) => _pill(m.label, AppColors.muted)),
                _pill(e.equipment.label, AppColors.mint),
              ],
            ),
            const SizedBox(height: 12),
            Text(e.description,
                style: TextStyle(fontSize: 13.5, color: AppColors.ink, height: 1.5)),
            const SizedBox(height: 10),
            Text('Sugerido: ${e.defaultSets} · descanso ${e.restSeconds}s',
                style: TextStyle(
                    fontSize: 12.5, color: AppColors.muted, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    ),
  );
}

Widget _pill(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text,
          style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w700)),
    );

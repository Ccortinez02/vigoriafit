import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/theme.dart';
import '../data/workouts.dart';
import 'package:intl/intl.dart';

import '../models/assignment.dart';
import '../models/workout.dart';
import '../services/store.dart';
import '../services/trainer_service.dart';
import 'member_profile_page.dart';

/// Panel del entrenador: crea un grupo, comparte el código con sus alumnos,
/// les asigna una rutina del catálogo y ve quién de verdad está entrenando.
class TrainerPage extends StatefulWidget {
  const TrainerPage({super.key});

  @override
  State<TrainerPage> createState() => _TrainerPageState();
}

class _TrainerPageState extends State<TrainerPage> {
  bool _creating = false;
  bool _loadingMembers = false;
  List<GroupMember> _members = [];
  List<Assignment> _assignments = [];
  bool _assignmentsExpanded = true;
  bool _membersExpanded = true;

  @override
  void initState() {
    super.initState();
    if (AppStore.instance.groupId != null) _refresh();
  }

  Future<void> _createGroup() async {
    setState(() => _creating = true);
    try {
      final name = AppStore.instance.profile.name;
      final uid = AppStore.instance.currentUid;
      final (groupId, code) = await TrainerService.createGroup(
        name.isEmpty ? 'Entrenador' : name,
      );
      if (!mounted || AppStore.instance.currentUid != uid) return;
      await AppStore.instance.setMyGroup(groupId, code);
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No pude crear el grupo. Revisa tu internet.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _refresh() async {
    final groupId = AppStore.instance.groupId;
    if (groupId == null) return;
    setState(() => _loadingMembers = true);
    try {
      // Cargamos cada recurso de forma independiente para que un error en uno
      // no impida mostrar los demás (ej. si assignments falla, aún mostramos miembros).
      final membersFut = TrainerService.membersWithAdherence(groupId);
      final assignmentsFut = TrainerService.getGroupAssignments(groupId);

      final members = await membersFut.catchError((_) => <GroupMember>[]);
      final assignments = await assignmentsFut.catchError((_) => <Assignment>[]);

      if (mounted) {
        setState(() {
          _members = members;
          _assignments = assignments;
        });
      }
    } catch (e) {
      // error inesperado: se queda con lo último que tenía
    } finally {
      if (mounted) setState(() => _loadingMembers = false);
    }
  }

  Future<void> _createAssignment() async {
    final groupId = AppStore.instance.groupId;
    if (groupId == null) return;

    // Paso 1: elegir rutina
    final chosen = await showModalBottomSheet<Workout>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        expand: false,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 44,
              height: 4.5,
              decoration: BoxDecoration(
                color: AppColors.faint,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: EdgeInsets.fromLTRB(
                  20, 10, 20, MediaQuery.of(ctx).padding.bottom + 30,
                ),
                children: [
                  Text(
                    'Elige una rutina para asignar',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const SizedBox(height: 14),
                  ...Workouts.all.map(
                    (w) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.pop(ctx, w),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceAlt,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(w.title, style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                                    Text('${w.minutes} min · ${w.focus}', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: AppColors.faint),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    // Paso 2: configurar días por semana y fechas de vigencia
    int daysPerWeek = 3;
    DateTime startAt = DateTime.now();
    DateTime? endAt;
    final dateFmt = DateFormat('d/MM/yyyy', 'es');
    final today = DateTime.now();
    final todayOnly = DateTime(today.year, today.month, today.day);
    final maxAllowedFuture = todayOnly.add(const Duration(days: 7, hours: 23, minutes: 59, seconds: 59));

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isInvalidEnd = endAt != null && !endAt!.isAfter(startAt);
          final isTooFuture = startAt.isAfter(maxAllowedFuture);
          final hasError = isInvalidEnd || isTooFuture;

          return AlertDialog(
            title: const Text('Configurar asignación'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chosen.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.brand,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Días por semana: $daysPerWeek',
                    style: TextStyle(color: AppColors.ink),
                  ),
                  Slider(
                    value: daysPerWeek.toDouble(),
                    min: 1,
                    max: 7,
                    divisions: 6,
                    label: '$daysPerWeek',
                    activeColor: AppColors.brand,
                    onChanged: (v) => setDialogState(() => daysPerWeek = v.round()),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Fecha de inicio:',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.ink),
                        ),
                      ),
                      Text(
                        'Máx. +7 días',
                        style: TextStyle(fontSize: 11, color: AppColors.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: startAt.isAfter(maxAllowedFuture) ? todayOnly : startAt,
                        firstDate: todayOnly, // Solo hoy o futuro
                        lastDate: todayOnly.add(const Duration(days: 7)),
                      );
                      if (picked != null) {
                        setDialogState(() => startAt = picked);
                      }
                    },
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(dateFmt.format(startAt)),
                  ),
                  if (isTooFuture)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'Solo se pueden adelantar hasta 7 días desde hoy.',
                        style: TextStyle(color: AppColors.danger, fontSize: 11.5),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Fecha de término (opcional):',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      if (endAt != null)
                        TextButton(
                          onPressed: () => setDialogState(() => endAt = null),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Quitar', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: endAt ?? startAt.add(const Duration(days: 7)),
                        firstDate: todayOnly,
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) {
                        setDialogState(() => endAt = picked);
                      }
                    },
                    icon: const Icon(Icons.event_rounded, size: 16),
                    label: Text(endAt != null ? dateFmt.format(endAt!) : 'Sin término fijo'),
                  ),
                  if (isInvalidEnd)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'La fecha de término debe ser posterior a la fecha de inicio.',
                        style: TextStyle(color: AppColors.danger, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
              ElevatedButton(
                onPressed: hasError ? null : () => Navigator.pop(ctx, true),
                child: const Text('Asignar'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await TrainerService.createAssignment(
        groupId,
        chosen,
        daysPerWeek: daysPerWeek,
        startAt: startAt,
        endAt: endAt,
      );
      if (mounted) {
        final isFut = startAt.isAfter(DateTime.now());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isFut
                  ? '"${chosen.title}" programada para iniciar el ${dateFmt.format(startAt)}'
                  : '"${chosen.title}" agregada a la lista de asignaciones',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = _assignmentErrorMessage(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    }
    await _refresh();
  }

  Future<void> _deleteAssignment(Assignment a) async {
    final groupId = AppStore.instance.groupId;
    if (groupId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitar asignación'),
        content: Text('¿Deseas quitar la rutina "${a.workoutTitle}" de las asignaciones del grupo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await TrainerService.deleteAssignment(groupId, a.id);
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rutina "${a.workoutTitle}" retirada.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo quitar la asignación.')),
        );
      }
    }
  }

  bool _rotatingCode = false;

  Future<void> _rotateCode() async {
    final groupId = AppStore.instance.groupId;
    if (groupId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cambiar código del grupo'),
        content: const Text(
          'Se generará un nuevo código. Los alumnos actuales permanecen en el grupo, '
          'pero nadie podrá unirse con el código anterior.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cambiar')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _rotatingCode = true);
    try {
      final newCode = await TrainerService.rotateCode(groupId);
      await AppStore.instance.setMyGroup(groupId, newCode);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nuevo código: $newCode 🔑')),
        );
        setState(() {});
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo cambiar el código.')),
        );
      }
    } finally {
      if (mounted) setState(() => _rotatingCode = false);
    }
  }
  Future<void> _removeMember(GroupMember m) async {
    final groupId = AppStore.instance.groupId;
    if (groupId == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Retirar alumno'),
        content: Text('¿Retirar a ${m.name} del grupo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Retirar'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await TrainerService.removeMember(groupId, m.userId);
      await _refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo retirar al alumno.')),
        );
      }
    }
  }

  /// Convierte una excepción de asignación en un mensaje breve para el usuario.
  /// El detalle técnico se imprime en debug para diagnóstico sin exponerlo en UI.
  static String _assignmentErrorMessage(Object e) {
    if (e is FirebaseFunctionsException) {
      debugPrint('[TrainerPage] FirebaseFunctionsException: ${e.code} — ${e.message}');
      switch (e.code) {
        case 'invalid-argument':
          return 'No se pudo asignar la rutina. Revisa los ejercicios seleccionados.';
        case 'permission-denied':
        case 'unauthenticated':
          return 'No tienes permisos para realizar esta acción.';
        case 'failed-precondition':
          return 'El grupo no está disponible para recibir asignaciones.';
        case 'unavailable':
        case 'deadline-exceeded':
          return 'No pudimos conectarnos. Inténtalo nuevamente.';
        default:
          return 'No se pudo asignar la rutina. Inténtalo más tarde.';
      }
    }
    if (e is FirebaseException) {
      debugPrint('[TrainerPage] FirebaseException: ${e.code} — ${e.message}');
      if (e.code == 'permission-denied') {
        return 'No tienes permisos para realizar esta acción.';
      }
      return 'No pudimos conectarnos. Inténtalo nuevamente.';
    }
    if (e is ArgumentError) {
      return e.message?.toString() ?? 'Parámetros de asignación inválidos.';
    }
    debugPrint('[TrainerPage] Error inesperado: $e');
    return 'No se pudo asignar la rutina. Inténtalo más tarde.';
  }

  @override
  Widget build(BuildContext context) {
    final hasGroup = AppStore.instance.groupId != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Panel de entrenador',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
        ),
      ),
      body: SafeArea(
        top: false,
        child: hasGroup ? _groupView() : _createView(),
      ),
    );
  }

  Widget _createView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_rounded, size: 48, color: AppColors.brand),
            const SizedBox(height: 16),
            Text(
              'Crea tu grupo',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Vas a recibir un código para compartir con tus alumnos. '
              'Ellos lo ingresan y quedan en tu grupo.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _creating ? null : _createGroup,
                child: _creating
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Crear grupo'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupView() {
    final code = AppStore.instance.groupCode ?? '------';
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppColors.brand, AppColors.brandDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                const Text(
                  'Código de tu grupo',
                  style: TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
                const SizedBox(height: 6),
                Text(
                  code,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 36,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 6,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: code));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Código copiado 📋')),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copiar'),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _rotatingCode ? null : _rotateCode,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      icon: _rotatingCode
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Cambiar'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // Botón para asignar nueva rutina
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _createAssignment,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                side: const BorderSide(color: AppColors.brand),
                foregroundColor: AppColors.brand,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.add_task_rounded, size: 18),
              label: const Text('Asignar rutina al grupo'),
            ),
          ),
          const SizedBox(height: 16),
          // Lista de rutinas asignadas acumuladas (colapsable)
          if (_assignments.isNotEmpty) ...[
            InkWell(
              onTap: () => setState(() => _assignmentsExpanded = !_assignmentsExpanded),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text(
                      'Rutinas asignadas (${_assignments.length})',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      _assignmentsExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: AppColors.muted,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            if (_assignmentsExpanded) ...[
              const SizedBox(height: 8),
              ..._assignments.map((a) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _assignmentBanner(a),
                  )),
            ],
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 4),
          // Alumnos (colapsable)
          InkWell(
            onTap: () => setState(() => _membersExpanded = !_membersExpanded),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Text(
                    'Tus alumnos (${_members.length})',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink,
                    ),
                  ),
                  const Spacer(),
                  if (_loadingMembers)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.brand,
                      ),
                    )
                  else
                    Icon(
                      _membersExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: AppColors.muted,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
          if (_membersExpanded) ...[
            const SizedBox(height: 8),
            if (_members.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Todavía no se une nadie. Comparte el código de arriba.',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _legendItem(const Color(0xFF2E7D32), 'Activo (<4 d)'),
                    _legendItem(const Color(0xFF1565C0), 'Nuevo (<7 d)'),
                    _legendItem(const Color(0xFFD84315), 'Inactivo (≥4 d)'),
                  ],
                ),
              ),
              ..._members.map((m) {
                final effectiveAssignment = _assignments.where((a) => a.isEffective()).firstOrNull;
                final days = effectiveAssignment?.daysPerWeek ?? (_assignments.isNotEmpty ? _assignments.first.daysPerWeek : 0);
                return _memberTile(m, days);
              }),
            ],
          ],
        ],
      ),
    );
  }

  Widget _assignmentBanner(Assignment a) {
    final fmt = DateFormat('d MMM', 'es');
    final isFuture = a.isFuture();
    final isOverdue = a.isOverdue();
    final isEffective = a.isEffective();

    String title;
    String subtitle;
    Color iconColor;
    IconData icon;

    if (isFuture) {
      title = 'Programada: ${a.workoutTitle}';
      subtitle = 'Inicia el ${fmt.format(a.startAt)}${a.endAt != null ? ' · Fin: ${fmt.format(a.endAt!)}' : ''} · ${a.daysPerWeek} d/sem';
      iconColor = AppColors.warn;
      icon = Icons.schedule_rounded;
    } else if (isOverdue) {
      title = 'Retrasada: ${a.workoutTitle}';
      subtitle = 'Asignada para ${fmt.format(a.startAt)}${a.endAt != null ? ' - ${fmt.format(a.endAt!)}' : ''} · ${a.daysPerWeek} d/sem';
      iconColor = Colors.orange;
      icon = Icons.history_rounded;
    } else if (isEffective) {
      title = 'Activa hoy: ${a.workoutTitle}';
      subtitle = 'Desde ${fmt.format(a.startAt)}${a.endAt != null ? ' hasta ${fmt.format(a.endAt!)}' : ''} · ${a.daysPerWeek} d/sem';
      iconColor = AppColors.brand;
      icon = Icons.fitness_center_rounded;
    } else {
      title = 'Asignación: ${a.workoutTitle}';
      subtitle = '${fmt.format(a.startAt)} · ${a.daysPerWeek} d/sem';
      iconColor = AppColors.muted;
      icon = Icons.event_note_rounded;
    }

    return Container(
      decoration: BoxDecoration(
        color: isFuture
            ? AppColors.surfaceAlt
            : (isOverdue ? Colors.orange.withValues(alpha: 0.08) : AppColors.brandSoft),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: iconColor.withValues(alpha: 0.3)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _showAssignmentModalBottomSheet(a),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                Icon(icon, size: 18, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: isFuture ? AppColors.ink : (isOverdue ? Colors.deepOrange : AppColors.brandDark),
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isFuture
                              ? AppColors.muted
                              : (isOverdue ? Colors.black87 : AppColors.brandDark.withValues(alpha: 0.7)),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => _deleteAssignment(a),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  color: AppColors.muted,
                  tooltip: 'Quitar rutina asignada',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAssignmentModalBottomSheet(Assignment a) {
    final fmt = DateFormat('d MMMM yyyy', 'es');
    final isOverdue = a.isOverdue();
    final isEffective = a.isEffective();

    final statusText = isEffective ? 'Activa hoy' : (isOverdue ? 'Retrasada' : 'Programada');
    final statusColor = isEffective ? AppColors.brand : (isOverdue ? Colors.deepOrange : AppColors.warn);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 44,
              height: 4.5,
              decoration: BoxDecoration(
                color: AppColors.faint,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.workoutTitle,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                statusText,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${a.daysPerWeek} días por semana',
                              style: TextStyle(fontSize: 12, color: AppColors.muted),
                            ),
                          ],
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.date_range_rounded, size: 18, color: AppColors.brand),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Desde ${fmt.format(a.startAt)}${a.endAt != null ? ' hasta ${fmt.format(a.endAt!)}' : ' (sin fin programado)'}',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: AppColors.line),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  Text(
                    'Ejercicios incluidos (${a.exercisesSnapshot.length})',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const SizedBox(height: 10),
                  ...a.exercisesSnapshot.map((exMap) {
                    final name = exMap['name'] as String? ?? 'Ejercicio';
                    // setsStr guarda el texto original ("3 x 15"); compatibilidad
                    // con snapshots anteriores que almacenaban sets como String.
                    final setsDisplay = exMap['setsStr'] as String?
                        ?? (exMap['sets'] is String
                            ? exMap['sets'] as String
                            : (exMap['sets'] != null && exMap['reps'] != null
                                ? '${exMap['sets']} x ${exMap['reps']}'
                                : exMap['sets']?.toString() ?? ''));
                    final note = exMap['notes'] as String? ?? exMap['note'] as String? ?? '';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.fitness_center_rounded, size: 18, color: AppColors.brand),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.ink),
                                ),
                                if (setsDisplay.isNotEmpty || note.isNotEmpty)
                                  Text(
                                    setsDisplay.isNotEmpty ? setsDisplay : note,
                                    style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _deleteAssignment(a);
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Quitar esta asignación'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      side: const BorderSide(color: AppColors.danger),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: AppColors.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _memberTile(GroupMember m, int daysPerWeek) {
    final now = DateTime.now();
    final daysJoined = now.difference(m.joinedAt).inDays;
    final isNew = daysJoined < 7;
    final daysSince = m.lastWorkoutAt == null
        ? null
        : now.difference(m.lastWorkoutAt!).inDays;
    
    // Clasificación de estados solicitada:
    // 1. Activo: entrenó en los últimos 4 días (días 0, 1, 2, 3) -> Verde
    // 2. Inactivo: 4 o más días de inactividad, o más de 7 días registrado sin entrenar nunca -> Naranja
    // 3. Nuevo: menos de 7 días registrado y aún no entrena -> Azul
    final bool isActive = daysSince != null && daysSince < 4;
    final bool isInactive = (daysSince != null && daysSince >= 4) || (m.lastWorkoutAt == null && !isNew);
    final bool isNewOnly = m.lastWorkoutAt == null && isNew;

    final Color themeColor;
    final Color softBgColor;
    final Color borderColor;
    final String statusLabel;

    if (isActive) {
      themeColor = const Color(0xFF2E7D32);
      softBgColor = const Color(0xFFE8F5E9);
      borderColor = const Color(0xFFA5D6A7);
      statusLabel = 'Activo';
    } else if (isInactive) {
      themeColor = const Color(0xFFD84315);
      softBgColor = const Color(0xFFFBE9E7);
      borderColor = const Color(0xFFFFAB91);
      statusLabel = 'Inactivo';
    } else {
      // isNewOnly
      themeColor = const Color(0xFF1565C0);
      softBgColor = const Color(0xFFE3F2FD);
      borderColor = const Color(0xFF90CAF9);
      statusLabel = 'Nuevo';
    }

    final adherencePct = daysPerWeek > 0
        ? (m.trainingDaysThisWeek / daysPerWeek * 100).clamp(0, 100).round()
        : null;

    final String subtitleText;
    if (m.lastWorkoutAt == null) {
      subtitleText = isNew
          ? (daysJoined == 0 ? 'Se unió hoy · Sin entrenar aún' : 'Se unió hace $daysJoined d · Sin entrenar aún')
          : 'Sin entrenar hace $daysJoined días';
    } else if (daysSince == 0) {
      subtitleText = adherencePct != null
          ? '$adherencePct% esta semana (${m.trainingDaysThisWeek}/$daysPerWeek d) · entrenó hoy'
          : '${m.trainingDaysThisWeek} d esta semana · entrenó hoy';
    } else {
      subtitleText = adherencePct != null
          ? '$adherencePct% esta semana (${m.trainingDaysThisWeek}/$daysPerWeek d) · último hace $daysSince d'
          : '${m.trainingDaysThisWeek} d esta semana · último hace $daysSince d';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            final gid = AppStore.instance.groupId;
            if (gid == null) return;
            final effectiveAssignment = _assignments.where((a) => a.isEffective()).firstOrNull;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MemberProfilePage(
                  groupId: gid,
                  member: m,
                  activeAssignment: effectiveAssignment,
                ),
              ),
            ).then((_) => _refresh());
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                // Avatar con inicial y color temático
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: softBgColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Text(
                    m.name.isNotEmpty ? m.name[0].toUpperCase() : '?',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: themeColor,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              m.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                                color: AppColors.ink,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Badge de estado principal
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: softBgColor,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isInactive) ...[
                                  Icon(Icons.warning_amber_rounded, size: 12, color: themeColor),
                                  const SizedBox(width: 3),
                                ],
                                Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: themeColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Chip adicional "Nuevo" si está activo pero se unió hace menos de una semana
                          if (isNew && !isNewOnly) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE3F2FD),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFF90CAF9)),
                              ),
                              child: const Text(
                                'Nuevo',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1565C0),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitleText,
                        style: TextStyle(
                          fontSize: 12,
                          color: isInactive ? const Color(0xFFD84315) : AppColors.muted,
                          fontWeight: isInactive ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => _removeMember(m),
                  icon: const Icon(Icons.person_remove_rounded, size: 18),
                  color: AppColors.danger,
                  tooltip: 'Retirar alumno',
                  visualDensity: VisualDensity.compact,
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.muted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

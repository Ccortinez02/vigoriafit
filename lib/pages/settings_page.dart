import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../models/profile.dart';
import '../services/notifications.dart';
import '../services/store.dart';
import '../services/sync_state.dart';
import '../services/unit_system.dart';
import 'join_group_page.dart';
import 'trainer_page.dart';

const _themeLabels = {
  ThemeMode.system: 'Sistema',
  ThemeMode.light: 'Claro',
  ThemeMode.dark: 'Oscuro',
};

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Profile _p;
  late final TextEditingController _name;
  late final TextEditingController _restMinCtrl;
  late final TextEditingController _restSecCtrl;
  bool _saving = false;
  bool _deleting = false;
  SyncState _syncState = SyncState.idle;

  @override
  void initState() {
    super.initState();
    _p = AppStore.instance.profile.copy();
    _name = TextEditingController(text: _p.name);
    final totalSec = AppStore.instance.defaultRestSeconds;
    _restMinCtrl = TextEditingController(text: '${totalSec ~/ 60}');
    _restSecCtrl = TextEditingController(text: '${totalSec % 60}');
  }

  @override
  void dispose() {
    _name.dispose();
    _restMinCtrl.dispose();
    _restSecCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe tu nombre para guardar.')),
      );
      return;
    }
    _p.name = name;
    setState(() {
      _saving = true;
      _syncState = SyncState.saving;
    });
    try {
      await AppStore.instance.saveProfile(_p);
      if (!mounted) return;
      setState(() => _syncState = SyncState.confirmed);
      // Breve pausa para que el usuario vea "Cambios guardados." antes de salir.
      await Future.delayed(const Duration(milliseconds: 800));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final isPermission = e.toString().contains('PERMISSION_DENIED') ||
          e.toString().contains('permission-denied');
      setState(() {
        _syncState = isPermission ? SyncState.rejected : SyncState.failed;
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Todo el contenido escucha AppStore para que, si el usuario cambia de
    // tema aquí mismo, los colores (etiquetas, fondos) se actualicen al
    // instante en vez de quedarse con los del tema anterior.
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) => _body(context),
    );
  }

  Widget _body(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Ajustes',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          _label('Apariencia'),
          const SizedBox(height: 10),
          _themeSelector(),
          const SizedBox(height: 16),
          _unitsSelector(),
          const SizedBox(height: 26),

          _trainerSection(),
          const SizedBox(height: 26),

          _label('Recordatorios'),
          const SizedBox(height: 10),
          _reminders(),
          const SizedBox(height: 26),

          _label('Tu perfil'),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Nombre',
              prefixIcon: Icon(Icons.person_rounded),
            ),
          ),
          const SizedBox(height: 18),

          _sectionCard(
            title: 'Objetivo',
            subtitle: _p.goal.desc,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: Goal.values
                  .map(
                    (g) => _chip(
                      '${g.emoji} ${g.label}',
                      _p.goal == g,
                      () => setState(() => _p.goal = g),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 16),

          _sub('Nivel'),
          const SizedBox(height: 4),
          Text(
            'Ajusta la intensidad y dificultad de las rutinas recomendadas.',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: Level.values
                .map(
                  (l) => _chip(
                    l.label,
                    _p.level == l,
                    () => setState(() => _p.level = l),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),

          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _p.hasGym,
            activeThumbColor: AppColors.brand,
            title: Text(
              'Tengo acceso a gimnasio',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            onChanged: (v) => setState(() => _p.hasGym = v),
          ),
          _stepperTile(
            'Días por semana',
            '${_p.daysPerWeek}',
            _p.daysPerWeek > 1,
            _p.daysPerWeek < 7,
            () => setState(() => _p.daysPerWeek--),
            () => setState(() => _p.daysPerWeek++),
          ),
          Builder(builder: (context) {
            final restSec = AppStore.instance.defaultRestSeconds;
            final m = restSec ~/ 60;
            final s = restSec % 60;
            return Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined, size: 18, color: AppColors.brand),
                        const SizedBox(width: 8),
                        Text(
                          'Descanso entre series',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${m}m ${s.toString().padLeft(2, '0')}s',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.brand,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _restMinCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(2),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Minutos',
                              hintText: '0-60',
                              isDense: true,
                              suffixText: 'min',
                            ),
                            onChanged: (val) {
                              final parsed = int.tryParse(val) ?? 0;
                              final clampedM = parsed.clamp(0, 60);
                              if (parsed > 60) {
                                _restMinCtrl.text = '$clampedM';
                                _restMinCtrl.selection = TextSelection.fromPosition(
                                  TextPosition(offset: _restMinCtrl.text.length),
                                );
                              }
                              final curS = int.tryParse(_restSecCtrl.text) ?? 0;
                              AppStore.instance.setDefaultRestSeconds(clampedM * 60 + curS.clamp(0, 59));
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _restSecCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(2),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Segundos',
                              hintText: '0-59',
                              isDense: true,
                              suffixText: 'seg',
                            ),
                            onChanged: (val) {
                              final parsed = int.tryParse(val) ?? 0;
                              final clampedS = parsed.clamp(0, 59);
                              if (parsed > 59) {
                                _restSecCtrl.text = '$clampedS';
                                _restSecCtrl.selection = TextSelection.fromPosition(
                                  TextPosition(offset: _restSecCtrl.text.length),
                                );
                              }
                              final curM = int.tryParse(_restMinCtrl.text) ?? 0;
                              AppStore.instance.setDefaultRestSeconds(curM.clamp(0, 60) * 60 + clampedS);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),

          const SizedBox(height: 26),
          _sectionCard(
            title: 'Tu cuerpo',
            subtitle: 'Toca un valor para editarlo manualmente.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: Sex.values.map((s) {
                    final selected = _p.sex == s;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: s == Sex.male ? 8 : 0),
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(s.label, textAlign: TextAlign.center),
                          ),
                          selected: selected,
                          onSelected: (_) => setState(() => _p.sex = s),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Builder(builder: (context) {
                  final u = AppStore.instance.units;
                  return Column(
                    children: [
                      _sliderTile(
                        'Edad',
                        _p.age.toDouble(),
                        12,
                        90,
                        (v) => setState(() => _p.age = v.round()),
                        '${_p.age} años',
                      ),
                      _sliderTile(
                        'Estatura',
                        u.displayHeight(_p.heightCm),
                        u.heightMin,
                        u.heightMax,
                        (v) => setState(() => _p.heightCm = u.canonicalHeight(v)),
                        u.formatHeight(_p.heightCm),
                      ),
                      _sliderTile(
                        'Peso actual',
                        u.displayWeight(_p.weightKg),
                        u.weightMin,
                        u.weightMax,
                        (v) => setState(() => _p.weightKg = u.canonicalWeight(v)),
                        u.formatWeight(_p.weightKg),
                      ),
                      _sliderTile(
                        'Peso meta',
                        u.displayWeight(_p.targetWeightKg),
                        u.weightMin,
                        u.weightMax,
                        (v) => setState(
                            () => _p.targetWeightKg = u.canonicalWeight(v)),
                        u.formatWeight(_p.targetWeightKg),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ),

          const SizedBox(height: 16),
          _sectionCard(
            title: 'Condiciones de salud',
            subtitle: 'Ajusta comidas, suplementos y ejercicios para que sean seguros.',
            child: _pickerTile(
              _p.conditions.isEmpty
                  ? 'Ninguna seleccionada'
                  : _p.conditions.map((c) => c.label).join(', '),
              () => _openMultiSelectSheet<HealthCondition>(
                title: 'Condiciones de salud',
                options: HealthCondition.values,
                selected: _p.conditions,
                labelOf: (c) => c.label,
              ),
            ),
          ),
          const SizedBox(height: 16),
          _sectionCard(
            title: 'Alergias / intolerancias',
            child: _pickerTile(
              _p.allergies.isEmpty
                  ? 'Ninguna seleccionada'
                  : _p.allergies.map((a) => a.label).join(', '),
              () => _openMultiSelectSheet<Allergy>(
                title: 'Alergias / intolerancias',
                options: Allergy.values,
                selected: _p.allergies,
                labelOf: (a) => a.label,
              ),
            ),
          ),

          const SizedBox(height: 24),
          if (_syncState.needsAttention)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 18, color: AppColors.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _syncState.label,
                        style:
                            TextStyle(fontSize: 13, color: AppColors.danger),
                      ),
                    ),
                    if (_syncState == SyncState.failed)
                      TextButton(
                        onPressed: _save,
                        child: const Text('Reintentar'),
                      ),
                  ],
                ),
              ),
            ),
          if (_syncState == SyncState.confirmed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle_rounded,
                      size: 16, color: AppColors.success),
                  const SizedBox(width: 6),
                  Text(
                    _syncState.label,
                    style:
                        TextStyle(fontSize: 13, color: AppColors.success),
                  ),
                ],
              ),
            ),
          ElevatedButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.check_rounded),
            label: Text(_saving ? 'Guardando…' : 'Guardar cambios'),
          ),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.mintSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Text('🤖', style: TextStyle(fontSize: 20)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'El Coach usa IA real (Google Gemini). Sus consejos son '
                    'orientativos y no reemplazan a un profesional de la salud.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.ink,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(
              'Ilustraciones de ejercicios: wger.de / Everkinetic (CC BY-SA)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10.5, color: AppColors.faint),
            ),
          ),
          const SizedBox(height: 20),
          if (AppStore.instance.currentEmail != null)
            Center(
              child: Text(
                'Sesión: ${AppStore.instance.currentEmail}',
                style: TextStyle(fontSize: 12, color: AppColors.faint),
              ),
            ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              AppStore.instance.logout();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Cerrar sesión'),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => _deleteAccountFlow(context),
            icon: const Icon(Icons.delete_forever_rounded),
            label: const Text('Eliminar cuenta'),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteAccountFlow(BuildContext context) async {
    if (_deleting) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay sesión activa para eliminar.')),
      );
      return;
    }

    final providers = user.providerData.map((p) => p.providerId).toList();
    final isGoogle = providers.contains('google.com');
    final isEmail = providers.contains('password');

    // Paso 1: confirmación + recolección de datos según proveedor
    String? password;
    if (isEmail) {
      final passwordCtrl = TextEditingController();
      bool obscure = true;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: const Text('¿Eliminar cuenta?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Esta acción eliminará permanentemente tu cuenta y todos tus datos. '
                  'No se puede deshacer.',
                ),
                const SizedBox(height: 16),
                const Text(
                  'Ingresa tu contraseña para confirmar:',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    hintText: 'Contraseña',
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscure
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                      ),
                      onPressed: () => setState(() => obscure = !obscure),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                child: const Text('Eliminar cuenta'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !context.mounted) return;
      password = passwordCtrl.text.trim();
      if (password.isEmpty) return;
    } else if (isGoogle) {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Eliminar cuenta?'),
          content: const Text(
            'Esta acción eliminará permanentemente tu cuenta y todos tus datos. '
            'No se puede deshacer.\n\n'
            'Se te pedirá confirmar con tu cuenta de Google.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Continuar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    } else {
      return; // proveedor no soportado
    }

    setState(() => _deleting = true);

    // Paso 2: reautenticación
    try {
      if (isEmail) {
        final email = AppStore.instance.currentEmail;
        if (email == null) return;
        final credential =
            EmailAuthProvider.credential(email: email, password: password!);
        await user.reauthenticateWithCredential(credential);
      } else if (isGoogle) {
        await user.reauthenticateWithProvider(GoogleAuthProvider());
      }
    } catch (_) {
      setState(() => _deleting = false);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('La verificación falló. No se eliminó la cuenta.')),
      );
      return;
    }

    // Paso 3: borrado de datos
    try {
      await AppStore.instance.deleteAccount();
      if (!context.mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      setState(() => _deleting = false);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al eliminar la cuenta: $e')),
      );
    }
  }

  bool _use24HourFormat = true;

  String _formatTime(TimeOfDay t) {
    if (_use24HourFormat) {
      final hh = t.hour.toString().padLeft(2, '0');
      final mm = t.minute.toString().padLeft(2, '0');
      return '$hh:$mm';
    }
    final period = t.hour >= 12 ? 'PM' : 'AM';
    final h12 = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final mm = t.minute.toString().padLeft(2, '0');
    return '$h12:$mm $period';
  }

  Widget _reminders() {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final s = AppStore.instance;
        final time = TimeOfDay(hour: s.workoutHour, minute: s.workoutMinute);
        return Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.line),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: s.workoutReminderOn,
                activeThumbColor: AppColors.brand,
                title: Text(
                  'Recordar entrenar',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                subtitle: Text(
                  'Todos los días a las ${_formatTime(time)} · toca para cambiar la hora',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                onChanged: (v) async {
                  if (v) {
                    final ok = await Notifications.requestPermission();
                    if (!ok) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Activa las notificaciones en Ajustes del sistema.',
                            ),
                          ),
                        );
                      }
                      return;
                    }
                  }
                  await s.setWorkoutReminder(v);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(value: false, label: Text('12h')),
                      ButtonSegment<bool>(value: true, label: Text('24h')),
                    ],
                    selected: {_use24HourFormat},
                    onSelectionChanged: (sel) {
                      setState(() => _use24HourFormat = sel.first);
                    },
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () async {
                      final picked = await _pickTimeCustom(context, time);
                      if (picked != null) {
                        // Mantiene el estado activado/desactivado actual: solo
                        // cambia la hora, no fuerza a encender el recordatorio.
                        await s.setWorkoutReminder(
                          s.workoutReminderOn,
                          hour: picked.hour,
                          minute: picked.minute,
                        );
                      }
                    },
                    icon: const Icon(Icons.schedule_rounded, size: 16),
                    label: const Text('Cambiar hora'),
                    style: TextButton.styleFrom(foregroundColor: AppColors.brand),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.line),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: s.waterReminderOn,
                activeThumbColor: AppColors.brand,
                title: Text(
                  'Recordar tomar agua',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                subtitle: Text(
                  '${s.waterTimes.length} ${s.waterTimes.length == 1 ? 'aviso' : 'avisos'} al día (${s.waterTimes.map(_formatTime).join(', ')})',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                onChanged: (v) async {
                  if (v) {
                    final ok = await Notifications.requestPermission();
                    if (!ok) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Activa las notificaciones en Ajustes del sistema.',
                            ),
                          ),
                        );
                      }
                      return;
                    }
                  }
                  await s.setWaterReminder(v);
                },
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        'Alarmas de agua al día',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: s.waterTimes.length > 1
                            ? () async {
                                final next = List<TimeOfDay>.of(s.waterTimes)
                                  ..removeLast();
                                await s.setWaterReminder(
                                  s.waterReminderOn,
                                  times: next,
                                );
                              }
                            : null,
                        icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                      ),
                      Text(
                        '${s.waterTimes.length}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.brand,
                        ),
                      ),
                      IconButton(
                        onPressed: s.waterTimes.length < 6
                            ? () async {
                                final last = s.waterTimes.last;
                                final nextHour = (last.hour + 2) % 24;
                                final next = List<TimeOfDay>.of(s.waterTimes)
                                  ..add(TimeOfDay(hour: nextHour, minute: last.minute));
                                await s.setWaterReminder(
                                  s.waterReminderOn,
                                  times: next,
                                );
                              }
                            : null,
                        icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(s.waterTimes.length, (i) {
                      final wt = s.waterTimes[i];
                      return ActionChip(
                        avatar: const Icon(Icons.water_drop_rounded, size: 15, color: AppColors.water),
                        label: Text(
                          _formatTime(wt),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        backgroundColor: AppColors.surfaceAlt,
                        side: BorderSide(color: AppColors.line),
                        onPressed: () async {
                          final picked = await _pickTimeCustom(context, wt);
                          if (picked != null) {
                            final next = List<TimeOfDay>.of(s.waterTimes);
                            next[i] = picked;
                            await s.setWaterReminder(
                              s.waterReminderOn,
                              times: next,
                            );
                          }
                        },
                      );
                    }),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _trainerSection() {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final s = AppStore.instance;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label('Modo entrenador'),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.isTrainer,
              activeThumbColor: AppColors.brand,
              title: Text(
                'Soy entrenador',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              subtitle: Text(
                'El acceso de entrenador requiere habilitación del administrador.',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              onChanged: null,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => s.isTrainer
                        ? const TrainerPage()
                        : const JoinGroupPage(),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  side: const BorderSide(color: AppColors.brand),
                  foregroundColor: AppColors.brand,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: Icon(
                  s.isTrainer ? Icons.groups_rounded : Icons.group_add_rounded,
                  size: 18,
                ),
                label: Text(s.isTrainer ? 'Panel de entrenador' : 'Mi grupo'),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _unitsSelector() {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final current = AppStore.instance.units;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unidades',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: UnitSystem.values.map((u) {
                  final active = u == current;
                  return Expanded(
                    child: GestureDetector(
                      onTap: () => AppStore.instance.setUnits(u),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active
                              ? AppColors.brand
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Text(
                          u == UnitSystem.metric ? 'Métrico' : 'Imperial',
                          style: TextStyle(
                            color:
                                active ? Colors.white : AppColors.muted,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                current == UnitSystem.metric
                    ? 'Peso en kg · Estatura en cm'
                    : 'Peso en lb · Estatura en pulgadas',
                style: TextStyle(fontSize: 11.5, color: AppColors.faint),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _themeSelector() {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        final current = AppStore.instance.themeMode;
        return Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: ThemeMode.values.map((m) {
              final active = m == current;
              return Expanded(
                child: GestureDetector(
                  onTap: () => AppStore.instance.setThemeMode(m),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? AppColors.brand : Colors.transparent,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(
                      _themeLabels[m]!,
                      style: TextStyle(
                        color: active ? Colors.white : AppColors.muted,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandSoft : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? AppColors.brand : AppColors.line,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? AppColors.brandDark : AppColors.ink,
          ),
        ),
      ),
    );
  }

  Widget _stepperTile(
    String label,
    String display,
    bool canDecrement,
    bool canIncrement,
    VoidCallback onDecrement,
    VoidCallback onIncrement,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _editNumberDialog(label, value, min, max, onChanged),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    display,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.brand,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.edit, size: 13, color: AppColors.brand),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 150,
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: (max - min).round(),
              activeColor: AppColors.brand,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editNumberDialog(
    String label,
    double current,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) async {
    final ctrl = TextEditingController(
      text: current == current.roundToDouble()
          ? current.round().toString()
          : current.toStringAsFixed(1),
    );
    final res = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            hintText: '${min.round()} - ${max.round()}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(ctrl.text.trim().replaceAll(',', '.'));
              if (parsed == null || !parsed.isFinite) return;
              Navigator.pop(ctx, parsed.clamp(min, max));
            },
            child: const Text('Aceptar'),
          ),
        ],
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);
    if (res != null) onChanged(res);
  }

  Widget _sectionCard({
    required String title,
    String? subtitle,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.faint.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _pickerTile(String summary, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.faint.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: AppColors.ink),
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: AppColors.muted),
          ],
        ),
      ),
    );
  }

  Future<void> _openMultiSelectSheet<T>({
    required String title,
    required List<T> options,
    required List<T> selected,
    required String Function(T) labelOf,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Listo'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (_, i) {
                      final item = options[i];
                      final isSel = selected.contains(item);
                      return CheckboxListTile(
                        title: Text(labelOf(item)),
                        value: isSel,
                        activeColor: AppColors.brand,
                        onChanged: (_) {
                          setSheetState(() {
                            if (isSel) {
                              selected.remove(item);
                            } else {
                              selected.add(item);
                            }
                          });
                          setState(() {});
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<TimeOfDay?> _pickTimeCustom(BuildContext context, TimeOfDay initial) {
    return showModalBottomSheet<TimeOfDay>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => _TimePickerSheet(
        initialTime: initial,
        initial24h: _use24HourFormat,
        onFormatChanged: (v) {
          if (mounted) setState(() => _use24HourFormat = v);
        },
      ),
    );
  }

  Widget _label(String t) => Text(
    t,
    style: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w800,
      color: AppColors.ink,
    ),
  );

  Widget _sub(String t) => Text(
    t,
    style: TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      color: AppColors.muted,
    ),
  );
}

class _TimePickerSheet extends StatefulWidget {
  const _TimePickerSheet({
    required this.initialTime,
    required this.initial24h,
    required this.onFormatChanged,
  });

  final TimeOfDay initialTime;
  final bool initial24h;
  final ValueChanged<bool> onFormatChanged;

  @override
  State<_TimePickerSheet> createState() => _TimePickerSheetState();
}

class _TimePickerSheetState extends State<_TimePickerSheet> {
  late bool _is24h;
  late int _hour24;
  late int _minute;
  late final TextEditingController _hourCtrl;
  late final TextEditingController _minCtrl;

  @override
  void initState() {
    super.initState();
    _is24h = widget.initial24h;
    _hour24 = widget.initialTime.hour;
    _minute = widget.initialTime.minute;
    _hourCtrl = TextEditingController();
    _minCtrl = TextEditingController();
    _syncControllers();
  }

  void _syncControllers() {
    final displayHour = _is24h
        ? _hour24
        : (_hour24 % 12 == 0 ? 12 : _hour24 % 12);
    _hourCtrl.text = displayHour.toString().padLeft(2, '0');
    _minCtrl.text = _minute.toString().padLeft(2, '0');
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  bool get _isPm => _hour24 >= 12;

  void _setAmPm(bool pm) {
    setState(() {
      if (pm && _hour24 < 12) _hour24 += 12;
      if (!pm && _hour24 >= 12) _hour24 -= 12;
      _syncControllers();
    });
  }

  void _stepHour(int delta) {
    setState(() {
      _hour24 = (_hour24 + delta) % 24;
      if (_hour24 < 0) _hour24 += 24;
      _syncControllers();
    });
  }

  void _stepMinute(int delta) {
    setState(() {
      _minute = (_minute + delta) % 60;
      if (_minute < 0) _minute += 60;
      _syncControllers();
    });
  }

  void _applyTyped() {
    final hRaw = int.tryParse(_hourCtrl.text.trim());
    final mRaw = int.tryParse(_minCtrl.text.trim());
    if (hRaw != null) {
      if (_is24h) {
        _hour24 = hRaw.clamp(0, 23);
      } else {
        final h12 = hRaw.clamp(1, 12);
        if (_isPm) {
          _hour24 = h12 == 12 ? 12 : h12 + 12;
        } else {
          _hour24 = h12 == 12 ? 0 : h12;
        }
      }
    }
    if (mRaw != null) {
      _minute = mRaw.clamp(0, 59);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                'Seleccionar hora',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink,
                ),
              ),
              const Spacer(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(value: false, label: Text('12h')),
                  ButtonSegment<bool>(value: true, label: Text('24h')),
                ],
                selected: {_is24h},
                onSelectionChanged: (sel) {
                  _applyTyped();
                  setState(() {
                    _is24h = sel.first;
                    _syncControllers();
                  });
                  widget.onFormatChanged(_is24h);
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _numberColumn(
                label: _is24h ? 'Hora (00-23)' : 'Hora (01-12)',
                controller: _hourCtrl,
                onUp: () => _stepHour(1),
                onDown: () => _stepHour(-1),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink,
                  ),
                ),
              ),
              _numberColumn(
                label: 'Min (00-59)',
                controller: _minCtrl,
                onUp: () => _stepMinute(1),
                onDown: () => _stepMinute(-1),
              ),
              if (!_is24h) ...[
                const SizedBox(width: 14),
                Column(
                  children: [
                    _amPmBtn('AM', !_isPm, () => _setAmPm(false)),
                    const SizedBox(height: 6),
                    _amPmBtn('PM', _isPm, () => _setAmPm(true)),
                  ],
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () {
              _applyTyped();
              Navigator.pop(
                context,
                TimeOfDay(hour: _hour24, minute: _minute),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.brand,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Confirmar hora',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _numberColumn({
    required String label,
    required TextEditingController controller,
    required VoidCallback onUp,
    required VoidCallback onDown,
  }) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w600),
        ),
        IconButton(
          onPressed: onUp,
          icon: Icon(Icons.keyboard_arrow_up_rounded, color: AppColors.ink),
          visualDensity: VisualDensity.compact,
        ),
        SizedBox(
          width: 72,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: AppColors.surfaceAlt,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: AppColors.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: AppColors.line),
              ),
            ),
          ),
        ),
        IconButton(
          onPressed: onDown,
          icon: Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.ink),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _amPmBtn(String text, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        padding: const EdgeInsets.symmetric(vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppColors.brand : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? AppColors.brand : AppColors.line),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : AppColors.ink,
          ),
        ),
      ),
    );
  }
}

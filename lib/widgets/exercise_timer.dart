import 'dart:async';

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/exercise_log.dart';
import '../services/alarm_service.dart';

/// Extrae el tiempo objetivo de un texto de series: "40 seg" → 40,
/// "3 x 30-45 seg" → 30, "15 min" → 900, "5 x 1 min" → 60. null si no hay.
int? parseTargetSeconds(String sets) {
  final m = RegExp(r'(\d+)(?:\s*-\s*\d+)?\s*(seg|s\b|min)', caseSensitive: false)
      .firstMatch(sets);
  if (m == null) return null;
  final n = int.parse(m.group(1)!);
  if (n <= 0) return null;
  return m.group(2)!.toLowerCase() == 'min' ? n * 60 : n;
}

/// Temporizador para ejercicios por tiempo (cardio, plancha, HIIT).
///
/// - Con [targetSeconds]: cuenta regresiva; al llegar a 0 avisa (vibración y
///   sonido) y llama a [onSave] con el tiempo objetivo si [autoSave] es true.
/// - Sin objetivo (o en modo "libre"): cronómetro que cuenta hacia arriba.
///
/// Usa la hora del reloj (no ticks acumulados), así no se desfasa si la app
/// queda en segundo plano unos segundos.
class ExerciseTimer extends StatefulWidget {
  final int? targetSeconds;
  final ValueChanged<int> onSave;
  final bool autoSave;
  final String saveLabel;
  final Future<void> Function()? onFinishedFeedback;

  const ExerciseTimer({
    super.key,
    required this.targetSeconds,
    required this.onSave,
    this.autoSave = true,
    this.saveLabel = 'Guardar serie',
    this.onFinishedFeedback,
  });

  @override
  State<ExerciseTimer> createState() => _ExerciseTimerState();
}

class _ExerciseTimerState extends State<ExerciseTimer> {
  Timer? _ticker;
  DateTime? _runningSince;
  Duration _accumulated = Duration.zero;
  late bool _countdown;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _countdown = widget.targetSeconds != null;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  bool get _running => _runningSince != null;

  Duration get _elapsed => _accumulated +
      (_runningSince == null ? Duration.zero : DateTime.now().difference(_runningSince!));

  int get _elapsedSec => _elapsed.inSeconds;

  int? get _target => _countdown ? widget.targetSeconds : null;

  void _start() {
    if (_finished) _reset();
    setState(() => _runningSince = DateTime.now());
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => _tick());
  }

  void _pause() {
    _ticker?.cancel();
    setState(() {
      _accumulated = _elapsed;
      _runningSince = null;
    });
  }

  void _reset() {
    _ticker?.cancel();
    setState(() {
      _runningSince = null;
      _accumulated = Duration.zero;
      _finished = false;
    });
  }

  void _tick() {
    if (!mounted) return;
    final t = _target;
    if (t != null && _elapsedSec >= t) {
      _ticker?.cancel();
      setState(() {
        _accumulated = Duration(seconds: t);
        _runningSince = null;
        _finished = true;
      });
      (widget.onFinishedFeedback ?? AlarmService.instance.beep)();
      if (widget.autoSave) {
        widget.onSave(t);
        // Queda listo para la siguiente serie.
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (mounted && _finished) _reset();
        });
      }
      return;
    }
    setState(() {});
  }

  void _saveNow() {
    final sec = _elapsedSec;
    if (sec <= 0) return;
    _pause();
    widget.onSave(sec);
    _reset();
  }

  String _fmt(int s) {
    final m = s ~/ 60;
    final r = s % 60;
    return '${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = _target;
    final elapsed = _elapsedSec;
    final shown = t == null ? elapsed : (t - elapsed).clamp(0, t);
    final progress = t == null || t == 0 ? null : (elapsed / t).clamp(0.0, 1.0);
    final color = _finished ? AppColors.success : AppColors.brand;

    return Column(
      children: [
        if (widget.targetSeconds != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.hourglass_bottom_rounded, size: 16),
                  label: Text(formatSeconds(widget.targetSeconds!),
                      style: const TextStyle(fontSize: 12)),
                ),
                const ButtonSegment(
                  value: false,
                  icon: Icon(Icons.timer_outlined, size: 16),
                  label: Text('Libre', style: TextStyle(fontSize: 12)),
                ),
              ],
              selected: {_countdown},
              showSelectedIcon: false,
              onSelectionChanged: _running
                  ? null
                  : (s) => setState(() {
                        _countdown = s.first;
                        _accumulated = Duration.zero;
                        _finished = false;
                      }),
            ),
          ),
        SizedBox(
          width: 150,
          height: 150,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox.expand(
                child: CircularProgressIndicator(
                  value: progress ?? (_running ? null : 0),
                  strokeWidth: 8,
                  color: color,
                  backgroundColor: AppColors.line,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_fmt(shown),
                      style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: _finished ? AppColors.success : AppColors.ink,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                  Text(
                    _finished
                        ? '¡Listo!'
                        : t == null
                            ? 'cronómetro'
                            : 'restante',
                    style: TextStyle(fontSize: 11.5, color: AppColors.muted),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Reiniciar',
              onPressed: elapsed > 0 || _finished ? _reset : null,
              icon: const Icon(Icons.replay_rounded),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 64,
              height: 64,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  shape: const CircleBorder(),
                  padding: EdgeInsets.zero,
                  backgroundColor: AppColors.brand,
                ),
                onPressed: _running ? _pause : _start,
                child: Icon(
                  _running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 34,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: widget.saveLabel,
              onPressed: elapsed > 0 && !(_finished && widget.autoSave) ? _saveNow : null,
              icon: const Icon(Icons.check_rounded),
            ),
          ],
        ),
        if (elapsed > 0 && !_running && !(_finished && widget.autoSave))
          TextButton.icon(
            onPressed: _saveNow,
            icon: const Icon(Icons.save_alt_rounded, size: 18),
            label: Text('${widget.saveLabel} (${formatSeconds(elapsed)})'),
          ),
      ],
    );
  }
}

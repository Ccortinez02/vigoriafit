import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../services/store.dart';
import '../services/water_service.dart';

/// Texto amigable para una cantidad en vasos: "1 vaso", "2 vasos", "½ vaso",
/// "1½ vasos".
String glassesLabel(double glasses) {
  final n = formatGlassCount(glasses);
  final one = n == '1' || n == '½';
  return '$n ${one ? 'vaso' : 'vasos'}';
}

/// Cantidad de vasos redondeada a medios: 0.5 → "½", 2.6 → "2½", 2.8 → "3".
String formatGlassCount(double glasses) {
  final whole = glasses.floor();
  final frac = glasses - whole;
  if (frac >= 0.75) return '${whole + 1}';
  if (frac >= 0.25) return whole == 0 ? '½' : '$whole½';
  return '$whole';
}

/// Agua en vasos: muestra vasos que se llenan según lo tomado hoy.
/// Tocar un vaso vacío suma un vaso; "Quitar" deshace el último registro.
class WaterGlassesCard extends StatelessWidget {
  /// Versión reducida para la pestaña Hoy (sin selector de tamaño).
  final bool compact;
  final VoidCallback? onOtherAmount;
  final VoidCallback? onAdjustGoal;

  const WaterGlassesCard({
    super.key,
    this.compact = false,
    this.onOtherAmount,
    this.onAdjustGoal,
  });

  Future<void> _run(BuildContext context, Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo guardar. Intenta de nuevo.')),
        );
      }
    }
  }

  Future<void> _pickGlassSize(BuildContext context, WaterService w) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('¿De qué tamaño es tu vaso?',
                  style: TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(height: 4),
              Text('Un vaso normal tiene unos 250 ml. Una botella chica, 500 ml.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WaterService.glassOptions
                    .map((ml) => ChoiceChip(
                          label: Text('$ml ml'),
                          selected: w.glassMl == ml,
                          selectedColor: AppColors.water.withValues(alpha: 0.2),
                          showCheckmark: false,
                          onSelected: (_) => Navigator.pop(ctx, ml),
                        ))
                    .toList(),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && context.mounted) {
      await _run(context, () => w.setGlassMl(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = AppStore.instance.waters;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) {
        final today = DateTime.now();
        final totalMl = w.totalMlForDay(today);
        final goalGlasses = w.goalGlasses;
        final drunk = w.glassesFor(totalMl);
        final reached = totalMl >= w.goalMl;
        final hasToday = w.forDay(today).isNotEmpty;
        final extra = (drunk - goalGlasses).floor();

        return Container(
          padding: EdgeInsets.all(compact ? 14 : 16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${formatGlassCount(drunk)} de $goalGlasses vasos',
                          style: TextStyle(
                              fontSize: compact ? 16 : 19,
                              fontWeight: FontWeight.w800,
                              color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$totalMl de ${w.goalMl} ml · vaso de ${w.glassMl} ml',
                          style: TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  if (reached)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text('¡Meta lograda!',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.success)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              // Vasos: uno por cada vaso de la meta.
              Wrap(
                spacing: compact ? 6 : 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  for (var i = 0; i < goalGlasses; i++)
                    _GlassButton(
                      fill: (drunk - i).clamp(0.0, 1.0),
                      size: compact ? 28 : 34,
                      onTap: (drunk - i) >= 1
                          ? null
                          : () => _run(context, () => w.addGlass()),
                    ),
                  if (extra > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('+$extra',
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, color: AppColors.water)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: ElevatedButton.icon(
                      onPressed: () => _run(context, () => w.addGlass()),
                      icon: const Icon(Icons.local_drink_rounded, size: 18),
                      label: const Text('+1 vaso'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.water,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: () => _run(context, () => w.addGlass(0.5)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.water,
                        side: const BorderSide(color: AppColors.water),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      child: const Text('+½'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: hasToday
                          ? () => _run(context, () async {
                                await w.removeLastToday();
                              })
                          : null,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      child: const Text('Quitar'),
                    ),
                  ),
                ],
              ),
              if (!compact) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: () => _pickGlassSize(context, w),
                      icon: const Icon(Icons.local_drink_outlined, size: 16),
                      label: Text('Mi vaso: ${w.glassMl} ml'),
                      style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                    ),
                    if (onOtherAmount != null)
                      TextButton.icon(
                        onPressed: onOtherAmount,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Otra cantidad'),
                        style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                      ),
                    if (onAdjustGoal != null)
                      TextButton.icon(
                        onPressed: onAdjustGoal,
                        icon: const Icon(Icons.tune_rounded, size: 16),
                        label: const Text('Ajustar meta'),
                        style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

}

class _GlassButton extends StatelessWidget {
  final double fill;
  final double size;
  final VoidCallback? onTap;
  const _GlassButton({required this.fill, required this.size, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: fill >= 1 ? 'Vaso lleno' : 'Vaso vacío, toca para sumar',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: CustomPaint(
            size: Size(size * 0.78, size),
            painter: _GlassPainter(
              fill: fill,
              outline: fill > 0 ? AppColors.water : AppColors.faint,
              water: AppColors.water,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dibuja un vaso (trapecio) con agua hasta [fill] (0..1).
class _GlassPainter extends CustomPainter {
  final double fill;
  final Color outline;
  final Color water;
  _GlassPainter({required this.fill, required this.outline, required this.water});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final inset = w * 0.14;
    final glass = Path()
      ..moveTo(0, 0)
      ..lineTo(w, 0)
      ..lineTo(w - inset, h)
      ..lineTo(inset, h)
      ..close();

    if (fill > 0) {
      final level = h * (1 - fill.clamp(0.0, 1.0) * 0.9); // deja borde arriba
      canvas.save();
      canvas.clipPath(glass);
      canvas.drawRect(
        Rect.fromLTRB(0, level, w, h),
        Paint()..color = water.withValues(alpha: 0.85),
      );
      canvas.restore();
    }
    canvas.drawPath(
      glass,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.fill != fill || old.outline != outline || old.water != water;
}

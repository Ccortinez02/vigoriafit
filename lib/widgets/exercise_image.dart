import 'dart:async';

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/exercise_library.dart';

/// Imagen de un ejercicio. Si hay fotos de inicio y fin del movimiento, las
/// alterna para mostrar la técnica (cuando [animate] es true). Si no, muestra
/// la ilustración estática o un ícono de respaldo.
class ExerciseImage extends StatefulWidget {
  final String pose;
  final double? width;
  final double? height;
  final BoxFit fit;
  final bool animate;
  final double radius;

  const ExerciseImage({
    super.key,
    required this.pose,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.animate = false,
    this.radius = 12,
  });

  @override
  State<ExerciseImage> createState() => _ExerciseImageState();
}

class _ExerciseImageState extends State<ExerciseImage> {
  Timer? _timer;
  int _frame = 0;
  late ExerciseMedia _media;

  @override
  void initState() {
    super.initState();
    _media = ExerciseLibrary.mediaFor(widget.pose);
    _setupTimer();
  }

  @override
  void didUpdateWidget(covariant ExerciseImage old) {
    super.didUpdateWidget(old);
    if (old.pose != widget.pose || old.animate != widget.animate) {
      _media = ExerciseLibrary.mediaFor(widget.pose);
      _frame = 0;
      _setupTimer();
    }
  }

  void _setupTimer() {
    _timer?.cancel();
    _timer = null;
    if (widget.animate && _media.frames.length > 1) {
      _timer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
        if (mounted) setState(() => _frame = (_frame + 1) % _media.frames.length);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.animate) {
      for (final f in _media.frames) {
        precacheImage(AssetImage(f), context, onError: (_, _) {});
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _fallback() => Container(
        width: widget.width,
        height: widget.height,
        color: AppColors.surfaceAlt,
        alignment: Alignment.center,
        child: Icon(Icons.fitness_center_rounded,
            color: AppColors.faint,
            size: ((widget.height ?? 48) * 0.4).clamp(16, 48)),
      );

  Widget _asset(String path) => Image.asset(
        path,
        key: ValueKey(path),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (_media.hasPhotos) {
      child = AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        child: _asset(_media.frames[_frame]),
      );
    } else if (_media.still != null) {
      child = Container(color: Colors.white, child: _asset(_media.still!));
    } else {
      child = _fallback();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(width: widget.width, height: widget.height, child: child),
    );
  }
}

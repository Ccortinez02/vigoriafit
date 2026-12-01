import 'package:flutter/material.dart';
import '../services/store.dart';

/// Escucha el flujo real y muestra una sola vez los logros persistidos por UID.
class AchievementNotifications extends StatefulWidget {
  const AchievementNotifications({
    super.key,
    required this.store,
    required this.child,
  });
  final AppStore store;
  final Widget child;
  @override
  State<AchievementNotifications> createState() =>
      _AchievementNotificationsState();
}

class _AchievementNotificationsState extends State<AchievementNotifications> {
  bool _scheduled = false;
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(AchievementNotifications oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_schedule);
      widget.store.addListener(_schedule);
      _schedule();
    }
  }

  void _schedule() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _scheduled = false;
      if (!mounted || !widget.store.loaded) return;
      final store = widget.store;
      final uid = store.currentUid;
      if (uid == null) return;
      final achievements = await store.checkNewAchievements();
      if (!mounted || store != widget.store || uid != store.currentUid) return;
      final messenger = ScaffoldMessenger.of(context);
      for (final achievement in achievements) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Logro desbloqueado: ${achievement.emoji} ${achievement.title}',
            ),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.store.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

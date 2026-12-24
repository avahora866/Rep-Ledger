import 'dart:async';

import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../logic/format.dart';
import '../models.dart';
import '../notifications/reminder_scheduler.dart';

typedef _Prompt = ({int notificationId, ExerciseType type, Reminder reminder});

/// Covers [child] with a full-screen Done / Skip for every "do it now"
/// reminder still waiting in the notification shade, one after another.
///
/// It checks at startup and whenever the app comes to the front. That includes
/// unlocking the phone after a reminder fired while it was locked: Android
/// opens the app behind the lock screen (the full-screen intent), so this is
/// what's there after the unlock.
class ReminderPrompter extends StatefulWidget {
  const ReminderPrompter({
    super.key,
    required this.repo,
    required this.waiting,
    required this.child,
  });

  final LedgerRepository repo;
  final WaitingReminders waiting;
  final Widget child;

  @override
  State<ReminderPrompter> createState() => _ReminderPrompterState();
}

class _ReminderPrompterState extends State<ReminderPrompter>
    with WidgetsBindingObserver {
  final _prompts = ValueNotifier<List<_Prompt>>(const []);
  Route<void>? _route;

  /// Notifications put off with Later. They stay in the shade and aren't
  /// prompted again until they're gone from it (or the app restarts).
  final _later = <int>{};

  /// Only the newest check may change what's shown.
  int _check = 0;
  bool _answering = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prompts.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final check = ++_check;
    var prompts = const <_Prompt>[];
    try {
      prompts = await _load();
    } catch (e, st) {
      // The notifications are still in the shade, so nothing is lost.
      debugPrint('Checking for waiting reminders failed: $e\n$st');
    }
    if (!mounted || check != _check) return;
    _prompts.value = prompts;
    final route = _route;
    if (prompts.isEmpty) {
      _route = null;
      if (route != null) Navigator.of(context).removeRoute(route);
    } else if (route == null) {
      final newRoute = PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => _ReminderPromptScreen(
          prompts: _prompts,
          onAnswer: _answer,
          onLater: _postpone,
        ),
      );
      _route = newRoute;
      unawaited(Navigator.of(context).push(newRoute));
    }
  }

  Future<List<_Prompt>> _load() async {
    final showing = await widget.waiting.ids();
    _later.retainAll(showing);
    final ids = showing.where((id) => !_later.contains(id)).toList();
    if (ids.isEmpty) return const [];
    final types = {for (final t in await widget.repo.exerciseTypes()) t.id!: t};
    final reminders = {for (final r in await widget.repo.reminders()) r.id!: r};
    return [
      for (final id in ids)
        // A reminder deleted since it fired only has its notification left.
        if (reminders[reminderIdOfNotification(id)] case final r?)
          if (types[r.exerciseTypeId] case final t? when !t.archived)
            (notificationId: id, type: t, reminder: r),
    ];
  }

  void _postpone(_Prompt p) {
    if (_answering) return;
    _later.add(p.notificationId);
    unawaited(_refresh());
  }

  Future<void> _answer(_Prompt p, String actionId) async {
    if (_answering) return;
    _answering = true;
    try {
      // It may have been answered from the shade in the meantime; don't log
      // it twice.
      if ((await widget.waiting.ids()).contains(p.notificationId)) {
        await widget.waiting.clear(p.notificationId);
        await handleReminderAction(
          widget.repo,
          actionId: actionId,
          payload: ReminderPayload.of(p.reminder).encode(),
        );
      }
    } finally {
      _answering = false;
      if (mounted) await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ReminderPromptScreen extends StatelessWidget {
  const _ReminderPromptScreen({
    required this.prompts,
    required this.onAnswer,
    required this.onLater,
  });

  final ValueNotifier<List<_Prompt>> prompts;
  final void Function(_Prompt prompt, String actionId) onAnswer;
  final void Function(_Prompt prompt) onLater;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Back means Later, for the reminder on show only.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && prompts.value.isNotEmpty) onLater(prompts.value.first);
      },
      child: Scaffold(
        body: SafeArea(
          child: ValueListenableBuilder(
            valueListenable: prompts,
            builder: (context, waiting, _) {
              if (waiting.isEmpty) return const SizedBox.shrink();
              final p = waiting.first;
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              const Icon(Icons.alarm, size: 64),
                              const SizedBox(height: 24),
                              Text(
                                p.type.name,
                                style: text.headlineMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                describeReminderAmount(p.type.kind, p.reminder),
                                style: text.displaySmall,
                                textAlign: TextAlign.center,
                              ),
                              if (waiting.length > 1) ...[
                                const SizedBox(height: 16),
                                Text('${waiting.length - 1} more after this'),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(64),
                      ),
                      onPressed: () => onAnswer(p, reminderActionDone),
                      child: const Text('Done'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(64),
                      ),
                      onPressed: () => onAnswer(p, reminderActionSkip),
                      child: const Text('Skip'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () => onLater(p),
                      child: const Text('Later (keep notification)'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

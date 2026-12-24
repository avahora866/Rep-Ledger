import 'package:flutter/material.dart';

import 'data/repository.dart';
import 'notifications/local_notifications.dart';
import 'notifications/reminder_scheduler.dart';
import 'ui/home_screen.dart';
import 'ui/reminder_prompt.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await openLedgerDatabase();
  final repo = LedgerRepository(db);
  runApp(RepLedgerApp(repo: repo, waiting: LocalWaitingReminders()));
  try {
    final scheduler = await initNotifications(repo);
    scheduler
      ?..watch()
      ..requestReschedule();
  } catch (e, st) {
    // Reminders are a bonus; never stop the app from starting.
    debugPrint('Notification setup failed: $e\n$st');
  }
}

class RepLedgerApp extends StatelessWidget {
  const RepLedgerApp({super.key, required this.repo, this.waiting});

  final LedgerRepository repo;

  /// Null: never prompt for reminders that are waiting.
  final WaitingReminders? waiting;

  @override
  Widget build(BuildContext context) {
    const seed = Colors.teal;
    return MaterialApp(
      title: 'Rep Ledger',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed)),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
      ),
      home: switch (waiting) {
        null => HomeScreen(repo: repo),
        final w => ReminderPrompter(
          repo: repo,
          waiting: w,
          child: HomeScreen(repo: repo),
        ),
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/logic/format.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/ui/config_screen.dart';
import 'package:rep_ledger_v2/ui/reminders_screen.dart';

import 'app_flow_test.dart' show settle;
import 'helpers.dart';

void main() {
  late LedgerRepository repo;
  late Map<String, ExerciseType> types;
  var permissionRequests = 0;
  ReminderStyle? lastPermissionStyle;

  Future<void> start(WidgetTester tester, String exercise) async {
    repo = (await tester.runAsync(newTestRepo))!;
    types = {
      for (final t in (await tester.runAsync(repo.exerciseTypes))!) t.name: t,
    };
    permissionRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: RemindersScreen(
          repo: repo,
          type: types[exercise]!,
          requestPermissions: (style) async {
            permissionRequests++;
            lastPermissionStyle = style;
          },
        ),
      ),
    );
    await settle(tester);
  }

  Future<List<Reminder>> saved(WidgetTester tester) async =>
      (await tester.runAsync(repo.reminders))!;

  Future<void> openNew(WidgetTester tester) async {
    await tester.tap(find.text('Reminder'));
    await settle(tester);
  }

  Future<void> tapDays(WidgetTester tester, List<String> days) async {
    for (final d in days) {
      await tester.tap(find.byTooltip(d));
      await tester.pump();
    }
  }

  tearDown(() => repo.db.close());

  testWidgets('adds a Mon/Wed/Fri reminder for 15 reps', (tester) async {
    await start(tester, 'Push ups');
    expect(find.text('No reminders yet'), findsOneWidget);

    await openNew(tester);
    await tapDays(tester, ['Monday', 'Wednesday', 'Friday']);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '15');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final r = (await saved(tester)).single;
    expect(r.exerciseTypeId, types['Push ups']!.id);
    expect(r.days, 0x15);
    expect(r.reps, 15);
    expect((r.hour, r.minute), (9, 0));
    expect(find.text('09:00 · Mon, Wed, Fri'), findsOneWidget);
    expect(r.style, ReminderStyle.doNow);
    expect(find.text('Do it now · 15 reps'), findsOneWidget);
    expect(permissionRequests, 1);
    expect(lastPermissionStyle, ReminderStyle.doNow);
  });

  testWidgets('adds a log reminder with an amount', (tester) async {
    await start(tester, 'Push ups');
    await openNew(tester);
    await tester.tap(find.text('Log it'));
    await settle(tester);

    await tapDays(tester, ['Monday']);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '20');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final r = (await saved(tester)).single;
    expect(r.style, ReminderStyle.log);
    expect(r.reps, 20);
    expect(find.text('Log it · 20 reps'), findsOneWidget);
    expect(lastPermissionStyle, ReminderStyle.log);
  });

  testWidgets('needs at least one day', (tester) async {
    await start(tester, 'Push ups');
    await openNew(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '15');
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(find.text('Pick at least one day'), findsOneWidget);
    expect(await saved(tester), isEmpty);
  });

  testWidgets('needs a number of reps', (tester) async {
    await start(tester, 'Push ups');
    await openNew(tester);
    await tapDays(tester, ['Monday']);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '0');
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(find.text('Enter a number of reps'), findsOneWidget);
    expect(await saved(tester), isEmpty);
  });

  testWidgets('weighted reminders store reps and weight', (tester) async {
    await start(tester, 'Dumbbell curls');
    await tester.runAsync(
      () => repo.saveLog(
        LogEntry(
          exerciseTypeId: types['Dumbbell curls']!.id!,
          performedAt: DateTime(2026, 1, 1),
          reps: 8,
          weightKg: 12.5,
        ),
      ),
    );
    await openNew(tester);
    await settle(tester);
    // Weight starts at the last one used.
    expect(find.widgetWithText(TextField, '12.5'), findsOneWidget);

    await tapDays(tester, ['Saturday', 'Sunday']);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '10');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final r = (await saved(tester)).single;
    expect(r.reps, 10);
    expect(r.weightKg, 12.5);
    expect(find.text('09:00 · Weekends'), findsOneWidget);
  });

  testWidgets('timed reminders store a duration', (tester) async {
    await start(tester, 'Hamstring stretch');
    await openNew(tester);
    await tapDays(tester, ['Tuesday']);
    await tester.enterText(find.widgetWithText(TextField, 'Min'), '1');
    await tester.enterText(find.widgetWithText(TextField, 'Sec'), '30');
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect((await saved(tester)).single.durationSeconds, 90);
    expect(find.text('Do it now · 1m 30s'), findsOneWidget);
  });

  testWidgets('editing changes the reminder in place', (tester) async {
    await start(tester, 'Push ups');
    await tester.runAsync(
      () => repo.saveReminder(
        Reminder(
          exerciseTypeId: types['Push ups']!.id!,
          hour: 11,
          minute: 0,
          days: Reminder.allDays,
          reps: 15,
        ),
      ),
    );
    await settle(tester);
    expect(find.text('11:00 · Every day'), findsOneWidget);

    await tester.tap(find.text('11:00 · Every day'));
    await settle(tester);
    await tapDays(tester, ['Saturday', 'Sunday']);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '20');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final r = (await saved(tester)).single;
    expect(r.reps, 20);
    expect(r.hour, 11);
    expect(find.text('11:00 · Weekdays'), findsOneWidget);
  });

  testWidgets('delete removes it', (tester) async {
    await start(tester, 'Push ups');
    await tester.runAsync(
      () => repo.saveReminder(
        Reminder(
          exerciseTypeId: types['Push ups']!.id!,
          hour: 11,
          minute: 0,
          days: 1,
          reps: 15,
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.byTooltip('Delete reminder'));
    await settle(tester);

    expect(await saved(tester), isEmpty);
    expect(find.text('No reminders yet'), findsOneWidget);
  });

  testWidgets('config screen shows the reminder count and opens the screen', (
    tester,
  ) async {
    repo = (await tester.runAsync(newTestRepo))!;
    final pushUps = (await tester.runAsync(
      repo.exerciseTypes,
    ))!.firstWhere((t) => t.name == 'Push ups');
    await tester.runAsync(
      () => repo.saveReminder(
        Reminder(
          exerciseTypeId: pushUps.id!,
          hour: 11,
          minute: 0,
          days: 1,
          reps: 15,
        ),
      ),
    );
    await tester.pumpWidget(MaterialApp(home: ConfigScreen(repo: repo)));
    await settle(tester);
    expect(find.text('Reps · 1 reminder'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Push ups'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Reminders').last);
    await settle(tester);
    expect(find.byType(RemindersScreen), findsOneWidget);
    expect(find.text('11:00 · Mon'), findsOneWidget);
  });

  test('describeDays', () {
    expect(describeDays(Reminder.allDays), 'Every day');
    expect(describeDays(0x1f), 'Weekdays');
    expect(describeDays(0x60), 'Weekends');
    expect(describeDays(0x15), 'Mon, Wed, Fri');
  });
}

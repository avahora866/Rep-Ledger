import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/main.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/notifications/reminder_scheduler.dart';

import 'helpers.dart';

class FakeWaiting implements WaitingReminders {
  final shown = <int>[];

  @override
  Future<List<int>> ids() async => [...shown];

  @override
  Future<void> clear(int id) async => shown.remove(id);
}

void main() {
  late LedgerRepository repo;
  late FakeWaiting waiting;
  late ExerciseType pushUps;

  setUp(() async {
    repo = await newTestRepo();
    waiting = FakeWaiting();
    pushUps = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Push ups',
    );
  });
  tearDown(() => repo.db.close());

  Future<int> fire(int reps) async {
    final r = await repo.saveReminder(
      Reminder(
        exerciseTypeId: pushUps.id!,
        hour: 11,
        minute: 0,
        days: 1,
        reps: reps,
      ),
    );
    final id = reminderNotificationId(r.id!, 1);
    waiting.shown.add(id);
    return id;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(RepLedgerApp(repo: repo, waiting: waiting));
    await tester.pumpAndSettle();
  }

  Future<void> lockAndUnlock(
    WidgetTester tester, {
    Future<void> Function()? whileLocked,
  }) async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await whileLocked?.call();
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
  }

  final done = find.widgetWithText(FilledButton, 'Done');
  final skip = find.widgetWithText(OutlinedButton, 'Skip');
  Future<List<LogEntry>> logs() => repo.logsForDay(DateTime.now());

  testWidgets('no prompt when nothing is waiting', (tester) async {
    await open(tester);
    expect(done, findsNothing);
  });

  testWidgets('waiting reminders show one after another', (tester) async {
    await fire(15);
    await fire(20);
    await open(tester);
    expect(find.text('15 reps'), findsOneWidget);
    expect(find.text('1 more after this'), findsOneWidget);

    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(find.text('20 reps'), findsOneWidget);
    expect((await logs()).single.reps, 15);

    await tester.tap(skip);
    await tester.pumpAndSettle();
    expect(done, findsNothing);
    expect(waiting.shown, isEmpty);
    expect(await logs(), hasLength(1));
  });

  testWidgets('a reminder fired while locked shows after unlock', (
    tester,
  ) async {
    await open(tester);
    await lockAndUnlock(tester, whileLocked: () => fire(15));
    expect(find.text('15 reps'), findsOneWidget);

    // Unlocking again doesn't stack a second screen.
    await lockAndUnlock(tester);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(done, findsNothing);
    expect(await logs(), hasLength(1));
  });

  testWidgets('answered from the shade: prompt closes, no second log', (
    tester,
  ) async {
    final id = await fire(15);
    await open(tester);
    await waiting.clear(id);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(done, findsNothing);
    expect(await logs(), isEmpty);

    await fire(20);
    await lockAndUnlock(tester);
    expect(done, findsOneWidget);
    waiting.shown.clear();
    await lockAndUnlock(tester);
    expect(done, findsNothing);
  });

  testWidgets('double tap logs once', (tester) async {
    await fire(15);
    await open(tester);
    await tester.tap(done);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(await logs(), hasLength(1));
  });

  testWidgets('Later and back close it but keep the notification', (
    tester,
  ) async {
    final first = await fire(15);
    final second = await fire(20);
    await open(tester);
    await tester.tap(find.text('Later (keep notification)'));
    await tester.pumpAndSettle();
    expect(find.text('20 reps'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(done, findsNothing);
    expect(waiting.shown, [first, second]);
    expect(await logs(), isEmpty);

    // Coming back (e.g. from the shade) doesn't bring them up again...
    await lockAndUnlock(tester);
    expect(done, findsNothing);

    // ...but a new reminder still shows, and so does a postponed one that
    // was cleared and fires again.
    await lockAndUnlock(tester, whileLocked: () => fire(25));
    expect(find.text('25 reps'), findsOneWidget);
    await tester.tap(skip);
    await tester.pumpAndSettle();
    waiting.shown.clear();
    await lockAndUnlock(tester);
    waiting.shown.add(first);
    await lockAndUnlock(tester);
    expect(find.text('15 reps'), findsOneWidget);
  });

  testWidgets('a deleted reminder is not prompted', (tester) async {
    final id = await fire(15);
    await repo.deleteReminder(reminderIdOfNotification(id));
    await open(tester);
    expect(done, findsNothing);
  });
}

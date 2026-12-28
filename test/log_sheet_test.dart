import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/main.dart';
import 'package:rep_ledger_v2/models.dart';

import 'app_flow_test.dart' show settle;
import 'helpers.dart';

/// Holds every saveLog until [gate] completes, like a slow device would.
class _SlowSaveRepo extends LedgerRepository {
  _SlowSaveRepo(super.db);
  final gate = Completer<void>();

  @override
  Future<LogEntry> saveLog(LogEntry log) async {
    await gate.future;
    return super.saveLog(log);
  }
}

void main() {
  late LedgerRepository repo;

  Future<ExerciseType> type(WidgetTester tester, String name) async =>
      (await tester.runAsync(
        repo.exerciseTypes,
      ))!.firstWhere((t) => t.name == name);

  Future<List<LogEntry>> today(WidgetTester tester) async =>
      (await tester.runAsync(() => repo.logsForDay(DateTime.now())))!;

  Future<void> start(WidgetTester tester) async {
    repo = (await tester.runAsync(newTestRepo))!;
    await tester.pumpWidget(RepLedgerApp(repo: repo));
    await settle(tester);
  }

  tearDown(() => repo.db.close());

  testWidgets('tapping Add again while saving saves only one log', (
    tester,
  ) async {
    final slow = _SlowSaveRepo((await tester.runAsync(newTestRepo))!.db);
    repo = slow;
    await tester.pumpWidget(RepLedgerApp(repo: repo));
    await settle(tester);
    await tester.tap(find.text('Log'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Push ups'));
    await settle(tester);

    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.tap(find.text('Add'), warnIfMissed: false);
    await tester.pump();
    slow.gate.complete();
    await settle(tester);

    expect((await today(tester)).length, 1);
  });

  testWidgets('rejects missing values with a message', (tester) async {
    await start(tester);
    await tester.tap(find.text('Log'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Dumbbell curls'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '');
    await tester.tap(find.text('Add'));
    await settle(tester);
    expect(find.text('Enter a number of reps'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Reps'), '8');
    await tester.tap(find.text('Add'));
    await settle(tester);
    expect(find.text('Enter a weight'), findsOneWidget);
    expect(await today(tester), isEmpty);
  });

  testWidgets('prefills from the last log of that exercise', (tester) async {
    await start(tester);
    final curls = await type(tester, 'Dumbbell curls');
    await tester.runAsync(
      () => repo.saveLog(
        LogEntry(
          exerciseTypeId: curls.id!,
          performedAt: DateTime(2026, 1, 1, 9),
          reps: 7,
          weightKg: 22.5,
        ),
      ),
    );
    await tester.tap(find.text('Log'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Dumbbell curls'));
    await settle(tester);
    expect(find.widgetWithText(TextField, '7'), findsOneWidget);
    expect(find.widgetWithText(TextField, '22.5'), findsOneWidget);
  });

  testWidgets('archived exercises are hidden from the picker', (tester) async {
    await start(tester);
    final pushUps = await type(tester, 'Push ups');
    await tester.runAsync(
      () => repo.saveExerciseType(pushUps.copyWith(archived: true)),
    );
    await tester.tap(find.text('Log'));
    await settle(tester);
    expect(find.widgetWithText(ChoiceChip, 'Push ups'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Dumbbell curls'), findsOneWidget);
  });

  testWidgets('editing a log keeps its exact weight and time', (tester) async {
    await start(tester);
    final curls = await type(tester, 'Dumbbell curls');
    final at = DateTime.now().copyWith(
      second: 42,
      millisecond: 0,
      microsecond: 0,
    );
    await tester.runAsync(
      () => repo.saveLog(
        LogEntry(
          exerciseTypeId: curls.id!,
          performedAt: at,
          reps: 10,
          weightKg: 12.345,
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('Dumbbell curls'));
    await settle(tester);
    expect(find.text('Edit log'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '10'), '11');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final log = (await today(tester)).single;
    expect(log.reps, 11);
    expect(log.weightKg, 12.345);
    expect(log.performedAt, at);
  });

  testWidgets('search filters the picker but keeps the picked exercise', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.text('Log'));
    await settle(tester);
    final search = find.widgetWithText(TextField, 'Search exercises');
    final pushUps = find.widgetWithText(ChoiceChip, 'Push ups');
    final curls = find.widgetWithText(ChoiceChip, 'Dumbbell curls');

    await tester.enterText(search, 'pushup');
    await settle(tester);
    expect(pushUps, findsOneWidget);
    expect(curls, findsNothing);

    await tester.tap(pushUps);
    await settle(tester);
    await tester.enterText(search, 'zzz');
    await settle(tester);
    expect(find.text('No matching exercises'), findsOneWidget);
    expect(pushUps, findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await settle(tester);
    expect(curls, findsOneWidget);
    await tester.tap(find.text('Add'));
    await settle(tester);
    expect((await today(tester)).length, 1);
  });

  testWidgets('shows the goal of the picked exercise only if it has one', (
    tester,
  ) async {
    await start(tester);
    final pushUps = await type(tester, 'Push ups');
    final stretch = await type(tester, 'Hamstring stretch');
    await tester.runAsync(() async {
      await repo.saveExerciseType(pushUps.copyWith(goal: 50));
      await repo.saveExerciseType(stretch.copyWith(goal: 90));
    });
    await tester.tap(find.text('Log'));
    await settle(tester);
    expect(find.textContaining('Goal:'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Push ups'));
    await settle(tester);
    expect(find.text('Goal: 50 reps/day'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Hamstring stretch'));
    await settle(tester);
    expect(find.text('Goal: 1m 30s/day'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Dumbbell curls'));
    await settle(tester);
    expect(find.textContaining('Goal:'), findsNothing);
  });
}

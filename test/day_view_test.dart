import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/ui/day_view.dart';

import 'app_flow_test.dart' show settle;
import 'helpers.dart';

void main() {
  late LedgerRepository repo;
  late ExerciseType pushUps;
  final day = DateTime(2026, 3, 10);

  Future<void> start(WidgetTester tester, List<DateTime> times) async {
    repo = (await tester.runAsync(newTestRepo))!;
    pushUps = (await tester.runAsync(
      repo.exerciseTypes,
    ))!.firstWhere((t) => t.name == 'Push ups');
    for (final at in times) {
      await tester.runAsync(
        () => repo.saveLog(
          LogEntry(exerciseTypeId: pushUps.id!, performedAt: at, reps: 10),
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DayView(repo: repo, day: day),
        ),
      ),
    );
    await settle(tester);
  }

  Future<List<LogEntry>> logs(WidgetTester tester) async =>
      (await tester.runAsync(() => repo.logsForDay(day)))!;

  tearDown(() => repo.db.close());

  testWidgets('long-press deletes a log and Undo restores it', (tester) async {
    await start(tester, [DateTime(2026, 3, 10, 9)]);
    final before = (await logs(tester)).single;

    await tester.longPress(find.text('Push ups'));
    await settle(tester);
    expect(await logs(tester), isEmpty);
    expect(find.text('Nothing logged'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    final after = (await logs(tester)).single;
    expect(after.id, before.id);
    expect(after.performedAt, before.performedAt);
    expect(find.text('Push ups'), findsOneWidget);
  });

  testWidgets('log another set on a past day goes a minute after the last', (
    tester,
  ) async {
    await start(tester, [DateTime(2026, 3, 10, 9)]);
    await tester.tap(find.byTooltip('Log another set'));
    await settle(tester);
    final all = await logs(tester);
    expect(all.map((l) => l.performedAt), [
      DateTime(2026, 3, 10, 9),
      DateTime(2026, 3, 10, 9, 1),
    ]);
    expect(find.textContaining('20 reps · 2 sets'), findsOneWidget);

    // Undo from the snackbar removes the new set.
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect((await logs(tester)).length, 1);
  });

  testWidgets('log another set never spills past midnight', (tester) async {
    await start(tester, [DateTime(2026, 3, 10, 23, 59, 30)]);
    await tester.tap(find.byTooltip('Log another set'));
    await settle(tester);
    expect(
      (await logs(tester)).last.performedAt,
      DateTime(2026, 3, 10, 23, 59, 59),
    );
  });
}

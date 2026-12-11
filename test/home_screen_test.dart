import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/ui/home_screen.dart';

import 'app_flow_test.dart' show settle;
import 'helpers.dart';

void main() {
  late LedgerRepository repo;
  late DateTime fakeNow;

  Future<void> start(WidgetTester tester) async {
    repo = (await tester.runAsync(newTestRepo))!;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(repo: repo, now: () => fakeNow),
      ),
    );
    await settle(tester);
  }

  tearDown(() => repo.db.close());

  testWidgets('"Today" rolls over when the app resumes after midnight', (
    tester,
  ) async {
    fakeNow = DateTime(2026, 3, 10, 23, 50);
    await start(tester);
    expect(find.text('Today'), findsOneWidget);

    // App sits in the background past midnight, then comes back.
    fakeNow = DateTime(2026, 3, 11, 0, 10);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);

    // Still showing the 10th, which is now yesterday.
    expect(find.text('Yesterday'), findsOneWidget);
    await tester.tap(find.byTooltip('Jump to today'));
    await settle(tester);
    expect(find.text('Today'), findsOneWidget);
  });

  testWidgets('"Today" rolls over at midnight while the app stays open', (
    tester,
  ) async {
    fakeNow = DateTime(2026, 3, 10, 23, 59);
    await start(tester);
    expect(find.text('Today'), findsOneWidget);

    fakeNow = DateTime(2026, 3, 11, 0, 0, 1);
    await tester.pump(const Duration(minutes: 2));
    await settle(tester);
    expect(find.text('Yesterday'), findsOneWidget);
  });

  testWidgets('arrows move between days', (tester) async {
    fakeNow = DateTime(2026, 3, 10, 12);
    await start(tester);
    await tester.tap(find.byTooltip('Next day'));
    await settle(tester);
    expect(find.text('Tomorrow'), findsOneWidget);
    await tester.tap(find.byTooltip('Next day'));
    await settle(tester);
    expect(find.text('Thu 12 Mar'), findsOneWidget);
    await tester.tap(find.byTooltip('Jump to today'));
    await settle(tester);
    expect(find.text('Today'), findsOneWidget);
    expect(find.byTooltip('Jump to today'), findsNothing);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/ui/config_screen.dart';

import 'app_flow_test.dart' show settle;
import 'helpers.dart';

/// Holds every saveExerciseType until [gate] completes, like a slow device.
class _SlowSaveRepo extends LedgerRepository {
  _SlowSaveRepo(super.db);
  final gate = Completer<void>();

  @override
  Future<ExerciseType> saveExerciseType(ExerciseType type) async {
    await gate.future;
    return super.saveExerciseType(type);
  }
}

void main() {
  late LedgerRepository repo;

  Future<void> start(WidgetTester tester, [LedgerRepository? custom]) async {
    repo = custom ?? (await tester.runAsync(newTestRepo))!;
    await tester.pumpWidget(MaterialApp(home: ConfigScreen(repo: repo)));
    await settle(tester);
  }

  Future<ExerciseType> type(WidgetTester tester, String name) async =>
      (await tester.runAsync(
        repo.exerciseTypes,
      ))!.firstWhere((t) => t.name == name);

  Future<void> logOnce(WidgetTester tester, ExerciseType t) => tester.runAsync(
    () => repo.saveLog(
      LogEntry(exerciseTypeId: t.id!, performedAt: DateTime.now(), reps: 5),
    ),
  );

  Future<void> menu(WidgetTester tester, String exercise, String item) async {
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, exercise),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    await settle(tester);
    await tester.tap(find.text(item).last);
    await settle(tester);
  }

  tearDown(() => repo.db.close());

  testWidgets('tapping Save again while saving adds the exercise once', (
    tester,
  ) async {
    final slow = _SlowSaveRepo((await tester.runAsync(newTestRepo))!.db);
    await start(tester, slow);
    await tester.tap(find.text('Exercise'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Lunges');

    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await tester.pump();
    slow.gate.complete();
    await settle(tester);

    final names = (await tester.runAsync(
      repo.exerciseTypes,
    ))!.map((t) => t.name);
    expect(names.where((n) => n == 'Lunges').length, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('duplicate name shows an error and keeps the dialog', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.text('Exercise'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'push ups');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.textContaining('already exists'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('an exercise with logs cannot be deleted', (tester) async {
    await start(tester);
    await logOnce(tester, await type(tester, 'Push ups'));
    await menu(tester, 'Push ups', 'Delete');
    expect(find.textContaining('Archive it instead'), findsOneWidget);
    expect((await type(tester, 'Push ups')).id, isNotNull);
  });

  testWidgets('an exercise without logs is deleted', (tester) async {
    await start(tester);
    await menu(tester, 'Push ups', 'Delete');
    final names = (await tester.runAsync(
      repo.exerciseTypes,
    ))!.map((t) => t.name);
    expect(names, isNot(contains('Push ups')));
    expect(find.text('Push ups'), findsNothing);
  });

  testWidgets('archive moves an exercise to the Archived section', (
    tester,
  ) async {
    await start(tester);
    expect(find.text('Archived'), findsNothing);
    await menu(tester, 'Push ups', 'Archive');
    expect(find.text('Archived'), findsOneWidget);
    expect((await type(tester, 'Push ups')).archived, isTrue);

    await menu(tester, 'Push ups', 'Unarchive');
    expect(find.text('Archived'), findsNothing);
    expect((await type(tester, 'Push ups')).archived, isFalse);
  });

  testWidgets('kind is locked once an exercise has logs', (tester) async {
    await start(tester);
    await logOnce(tester, await type(tester, 'Push ups'));
    await tester.tap(find.text('Push ups'));
    await settle(tester);
    expect(find.textContaining('has logs or reminders'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Duration'),
      ),
    );
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect((await type(tester, 'Push ups')).kind, ExerciseKind.reps);
  });

  testWidgets('kind is locked while an exercise has reminders', (tester) async {
    await start(tester);
    final pushUps = await type(tester, 'Push ups');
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
    await tester.tap(find.text('Push ups'));
    await settle(tester);
    expect(find.textContaining('has logs or reminders'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Duration'),
      ),
    );
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect((await type(tester, 'Push ups')).kind, ExerciseKind.reps);
  });

  testWidgets('a timed goal is entered as minutes and seconds', (tester) async {
    await start(tester);
    await tester.tap(find.text('Hamstring stretch'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Goal minutes'), '1');
    await tester.enterText(
      find.widgetWithText(TextField, 'Goal seconds'),
      '30',
    );
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect((await type(tester, 'Hamstring stretch')).goal, 90);
    expect(find.textContaining('Goal: 1m 30s/day'), findsOneWidget);

    // Clearing the fields removes the goal.
    await tester.tap(find.text('Hamstring stretch'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Goal minutes'), '');
    await tester.enterText(find.widgetWithText(TextField, 'Goal seconds'), '');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect((await type(tester, 'Hamstring stretch')).goal, isNull);
  });

  testWidgets('search filters active and archived exercises', (tester) async {
    await start(tester);
    final curls = await type(tester, 'Dumbbell curls');
    await tester.runAsync(
      () => repo.saveExerciseType(curls.copyWith(archived: true)),
    );
    await settle(tester);
    final search = find.widgetWithText(TextField, 'Search exercises');

    await tester.enterText(search, 'CURL');
    await settle(tester);
    expect(find.widgetWithText(ListTile, 'Dumbbell curls'), findsOneWidget);
    expect(find.text('Archived'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Push ups'), findsNothing);

    await tester.enterText(search, 'zzz');
    await settle(tester);
    expect(find.text('No matching exercises'), findsOneWidget);
    expect(find.text('Archived'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await settle(tester);
    expect(find.widgetWithText(ListTile, 'Push ups'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Dumbbell curls'), findsOneWidget);
  });
}

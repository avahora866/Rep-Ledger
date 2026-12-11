import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';

import 'helpers.dart';

void main() {
  late LedgerRepository repo;
  setUp(() async => repo = await newTestRepo());
  tearDown(() => repo.db.close());

  test('seeds starter exercises', () async {
    final types = await repo.exerciseTypes();
    expect(types.map((t) => t.name), [
      'Dumbbell curls',
      'Hamstring stretch',
      'Push ups',
    ]);
  });

  test('rejects duplicate names case-insensitively', () async {
    await expectLater(
      repo.saveExerciseType(
        const ExerciseType(name: ' push UPS ', kind: ExerciseKind.reps),
      ),
      throwsA(isA<DuplicateExerciseNameException>()),
    );
  });

  test('logsForDay returns only that day, in time order', () async {
    final t = (await repo.exerciseTypes()).first;
    for (final at in [
      DateTime(2026, 11, 16, 23, 59),
      DateTime(2026, 11, 16, 0, 0),
      DateTime(2026, 11, 17, 0, 0),
      DateTime(2026, 11, 15, 23, 59),
    ]) {
      await repo.saveLog(
        LogEntry(exerciseTypeId: t.id!, performedAt: at, reps: 1, weightKg: 5),
      );
    }
    final logs = await repo.logsForDay(DateTime(2026, 11, 16, 12));
    expect(logs.map((l) => l.performedAt.hour), [0, 23]);
  });

  test(
    'cannot delete a type that has logs; restoreLog undoes delete',
    () async {
      final t = (await repo.exerciseTypes()).first;
      final saved = await repo.saveLog(
        LogEntry(exerciseTypeId: t.id!, performedAt: DateTime.now(), reps: 3),
      );
      await expectLater(repo.deleteExerciseType(t.id!), throwsStateError);

      await repo.deleteLog(saved.id!);
      expect(await repo.logCountForType(t.id!), 0);
      await repo.restoreLog(saved);
      final last = await repo.lastLogForType(t.id!);
      expect(last?.id, saved.id);
      expect(last?.reps, 3);
    },
  );

  test('notifies listeners on writes', () async {
    var calls = 0;
    repo.addListener(() => calls++);
    final t = (await repo.exerciseTypes()).first;
    await repo.saveLog(
      LogEntry(exerciseTypeId: t.id!, performedAt: DateTime.now(), reps: 1),
    );
    expect(calls, 1);
  });

  test('renaming keeps the same exercise; names are trimmed', () async {
    final pushUps = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Push ups',
    );
    // Changing only the case of its own name is not a duplicate.
    final saved = await repo.saveExerciseType(
      pushUps.copyWith(name: '  Push Ups  '),
    );
    expect(saved.name, 'Push Ups');
    final again = (await repo.exerciseTypes()).firstWhere(
      (t) => t.id == pushUps.id,
    );
    expect(again.name, 'Push Ups');
  });

  test('archived types can be filtered out', () async {
    final first = (await repo.exerciseTypes()).first;
    await repo.saveExerciseType(first.copyWith(archived: true));
    final active = await repo.exerciseTypes(includeArchived: false);
    expect(active.map((t) => t.id), isNot(contains(first.id)));
    expect((await repo.exerciseTypes()).length, 3);
  });

  test('a type without logs can be deleted', () async {
    final first = (await repo.exerciseTypes()).first;
    await repo.deleteExerciseType(first.id!);
    expect((await repo.exerciseTypes()).length, 2);
  });

  test('lastLogForType and recentlyUsedTypeIds follow log times', () async {
    final types = await repo.exerciseTypes();
    final a = types[0], b = types[1];
    Future<LogEntry> add(ExerciseType t, int hour, int reps) => repo.saveLog(
      LogEntry(
        exerciseTypeId: t.id!,
        performedAt: DateTime(2026, 11, 16, hour),
        reps: reps,
      ),
    );
    expect(await repo.lastLogForType(a.id!), isNull);
    expect(await repo.recentlyUsedTypeIds(), isEmpty);

    await add(a, 9, 1);
    await add(b, 10, 2);
    await add(a, 8, 3); // logged later, but performed earlier
    expect((await repo.lastLogForType(a.id!))?.reps, 1);
    expect(await repo.recentlyUsedTypeIds(), [b.id, a.id]);

    await add(a, 11, 4);
    expect(await repo.recentlyUsedTypeIds(), [a.id, b.id]);
  });

  test('saveLog with an id updates in place', () async {
    final t = (await repo.exerciseTypes()).first;
    final saved = await repo.saveLog(
      LogEntry(
        exerciseTypeId: t.id!,
        performedAt: DateTime(2026, 11, 16, 9),
        reps: 5,
      ),
    );
    await repo.saveLog(saved.copyWith(reps: 6));
    final logs = await repo.logsForDay(DateTime(2026, 11, 16));
    expect(logs.single.id, saved.id);
    expect(logs.single.reps, 6);
  });
}

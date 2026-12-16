import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/notifications/reminder_scheduler.dart';

import 'helpers.dart';

void main() {
  late LedgerRepository repo;
  late Map<String, ExerciseType> types;
  final now = DateTime(2026, 12, 16, 11, 0, 5);

  setUp(() async {
    repo = await newTestRepo();
    types = {for (final t in await repo.exerciseTypes()) t.name: t};
  });
  tearDown(() => repo.db.close());

  Future<bool> act(String? action, ReminderPayload? p) => handleReminderAction(
    repo,
    actionId: action,
    payload: p?.encode(),
    now: () => now,
  );

  Future<List<LogEntry>> logs() => repo.logsForDay(now);

  test('done logs the reps at now', () async {
    final ok = await act(
      reminderActionDone,
      ReminderPayload(typeId: types['Push ups']!.id!, reps: 15),
    );
    expect(ok, isTrue);
    final l = (await logs()).single;
    expect(l.exerciseTypeId, types['Push ups']!.id);
    expect(l.reps, 15);
    expect(l.performedAt, now);
  });

  test('skip logs nothing', () async {
    final ok = await act(
      reminderActionSkip,
      ReminderPayload(typeId: types['Push ups']!.id!, reps: 15),
    );
    expect(ok, isFalse);
    expect(await logs(), isEmpty);
  });

  test('tapping the notification body logs nothing', () async {
    expect(
      await act(null, ReminderPayload(typeId: types['Push ups']!.id!, reps: 1)),
      isFalse,
    );
    expect(await logs(), isEmpty);
  });

  test('done for a deleted exercise logs nothing', () async {
    final id = types['Push ups']!.id!;
    await repo.deleteExerciseType(id);
    expect(await act(reminderActionDone, ReminderPayload(typeId: id)), isFalse);
    expect(await logs(), isEmpty);
  });

  test('done with a bad payload logs nothing', () async {
    final ok = await handleReminderAction(
      repo,
      actionId: reminderActionDone,
      payload: 'junk',
      now: () => now,
    );
    expect(ok, isFalse);
    expect(await logs(), isEmpty);
  });

  test('done logs weight for weighted and duration for timed', () async {
    await act(
      reminderActionDone,
      ReminderPayload(
        typeId: types['Dumbbell curls']!.id!,
        reps: 10,
        weightKg: 12.5,
      ),
    );
    await act(
      reminderActionDone,
      ReminderPayload(
        typeId: types['Hamstring stretch']!.id!,
        durationSeconds: 45,
      ),
    );
    final l = await logs();
    expect(l[0].reps, 10);
    expect(l[0].weightKg, 12.5);
    expect(l[1].durationSeconds, 45);
    expect(l[1].reps, isNull);
  });

  test("done logs nothing when the amount doesn't fit the kind", () async {
    // E.g. a reps reminder whose exercise is now timed.
    for (final (name, p) in [
      ('Hamstring stretch', (int id) => ReminderPayload(typeId: id, reps: 15)),
      (
        'Push ups',
        (int id) => ReminderPayload(typeId: id, durationSeconds: 30),
      ),
      ('Push ups', (int id) => ReminderPayload(typeId: id, reps: 0)),
      ('Dumbbell curls', (int id) => ReminderPayload(typeId: id, reps: 10)),
    ]) {
      expect(
        await act(reminderActionDone, p(types[name]!.id!)),
        isFalse,
        reason: name,
      );
    }
    expect(await logs(), isEmpty);
  });
}

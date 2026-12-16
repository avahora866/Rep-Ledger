import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/notifications/reminder_scheduler.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  late String path;
  late LedgerRepository app;
  late ExerciseType pushUps;

  setUp(() async {
    sqfliteFfiInit();
    dir = await Directory.systemTemp.createTemp('rep_ledger_bg');
    path = '${dir.path}/ledger.db';
    // The app's own connection, opened the way main() opens it.
    app = LedgerRepository(
      await openLedgerDatabase(
        factory: databaseFactoryFfiNoIsolate,
        path: path,
      ),
    );
    pushUps = (await app.exerciseTypes()).firstWhere(
      (t) => t.name == 'Push ups',
    );
  });

  tearDown(() async {
    await app.db.close();
    await dir.delete(recursive: true);
  });

  Future<bool> done(int reps) => logReminderActionWithOwnConnection(
    actionId: reminderActionDone,
    payload: ReminderPayload(typeId: pushUps.id!, reps: reps).encode(),
    factory: databaseFactoryFfiNoIsolate,
    path: path,
  );

  test("Done doesn't close the app's database connection", () async {
    expect(await done(15), isTrue);

    // The app can still read (and sees the new log) and write.
    final logs = await app.db.query('logs');
    expect(logs.single['reps'], 15);
    await app.saveLog(
      LogEntry(
        exerciseTypeId: pushUps.id!,
        performedAt: DateTime.now(),
        reps: 1,
      ),
    );
  });

  test('two Done taps at once both log', () async {
    final results = await Future.wait([done(15), done(10)]);
    expect(results, [true, true]);
    final reps = (await app.db.query('logs')).map((r) => r['reps']).toSet();
    expect(reps, {15, 10});
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

const monWedFri = 0x15; // bits 0, 2, 4

void main() {
  late LedgerRepository repo;
  late ExerciseType pushUps;

  setUp(() async {
    repo = await newTestRepo();
    pushUps = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Push ups',
    );
  });
  tearDown(() => repo.db.close());

  Reminder at(int hour, int minute, {int? typeId}) => Reminder(
    exerciseTypeId: typeId ?? pushUps.id!,
    hour: hour,
    minute: minute,
    days: monWedFri,
    reps: 15,
  );

  test('saveReminder round-trips', () async {
    final saved = await repo.saveReminder(at(11, 0));
    expect(saved.id, isNotNull);
    expect(await repo.reminders(), [saved]);

    final edited = await repo.saveReminder(saved.copyWith(reps: 20));
    expect(await repo.reminders(), [edited]);
    expect((await repo.reminders()).single.reps, 20);
  });

  test('reminders filters by type and sorts by time', () async {
    final curls = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Dumbbell curls',
    );
    final late_ = await repo.saveReminder(at(17, 0));
    final early = await repo.saveReminder(at(9, 30));
    await repo.saveReminder(at(10, 0, typeId: curls.id));

    expect(await repo.reminders(typeId: pushUps.id), [early, late_]);
    expect((await repo.reminders()).length, 3);
  });

  test('deleteReminder removes it', () async {
    final r = await repo.saveReminder(at(11, 0));
    await repo.deleteReminder(r.id!);
    expect(await repo.reminders(), isEmpty);
  });

  test('deleting an exercise deletes its reminders', () async {
    await repo.saveReminder(at(11, 0));
    await repo.deleteExerciseType(pushUps.id!);
    expect(await repo.reminders(), isEmpty);
  });

  test('exerciseType looks up by id', () async {
    expect(await repo.exerciseType(pushUps.id!), pushUps);
    expect(await repo.exerciseType(9999), isNull);
  });

  test('reminderInputs fires for reminder and exercise changes only', () async {
    var n = 0;
    repo.reminderInputs.addListener(() => n++);

    final r = await repo.saveReminder(at(11, 0));
    expect(n, 1);
    await repo.saveExerciseType(pushUps.copyWith(name: 'Press ups'));
    expect(n, 2);
    await repo.saveLog(
      LogEntry(
        exerciseTypeId: pushUps.id!,
        performedAt: DateTime(2026),
        reps: 1,
      ),
    );
    expect(n, 2);
    await repo.deleteReminder(r.id!);
    expect(n, 3);
    repo.notifyChanged();
    expect(n, 4);
    final curls = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Dumbbell curls',
    );
    await repo.deleteExerciseType(curls.id!);
    expect(n, 5);
  });

  test('firesOn and weekdays follow the Monday = bit 0 mask', () {
    final r = at(11, 0);
    expect(r.firesOn(DateTime.monday), isTrue);
    expect(r.firesOn(DateTime.tuesday), isFalse);
    expect(r.firesOn(DateTime.friday), isTrue);
    expect(r.firesOn(DateTime.sunday), isFalse);
    expect(r.weekdays, [DateTime.monday, DateTime.wednesday, DateTime.friday]);
  });

  test('upgrading a v2 database keeps data and adds reminders', () async {
    sqfliteFfiInit();
    final f = databaseFactoryFfiNoIsolate;
    final dir = await Directory.systemTemp.createTemp('rep_ledger_upgrade');
    final path = '${dir.path}/v2.db';
    final old = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE exercise_types (id INTEGER PRIMARY KEY '
            'AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE, '
            'kind TEXT NOT NULL, archived INTEGER NOT NULL DEFAULT 0, '
            'goal INTEGER)',
          );
          await db.execute(
            'CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, '
            'exercise_type_id INTEGER NOT NULL REFERENCES exercise_types(id), '
            'performed_at INTEGER NOT NULL, reps INTEGER, weight_kg REAL, '
            'duration_seconds INTEGER)',
          );
          await db.insert('exercise_types', {
            'name': 'Squats',
            'kind': 'reps',
            'archived': 0,
          });
        },
      ),
    );
    await old.close();

    final db = await openLedgerDatabase(factory: f, path: path);
    final upgraded = LedgerRepository(db);
    final types = await upgraded.exerciseTypes();
    expect(types.map((t) => t.name), ['Squats']);
    final r = await upgraded.saveReminder(
      Reminder(
        exerciseTypeId: types.single.id!,
        hour: 8,
        minute: 0,
        days: 1,
        reps: 10,
      ),
    );
    expect(await upgraded.reminders(), [r]);
    await db.close();
    await dir.delete(recursive: true);
  });

  test('upgrading a v3 database makes existing reminders "do it now"', () async {
    sqfliteFfiInit();
    final f = databaseFactoryFfiNoIsolate;
    final dir = await Directory.systemTemp.createTemp('rep_ledger_upgrade');
    final path = '${dir.path}/v3.db';
    final old = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE exercise_types (id INTEGER PRIMARY KEY '
            'AUTOINCREMENT, name TEXT NOT NULL UNIQUE COLLATE NOCASE, '
            'kind TEXT NOT NULL, archived INTEGER NOT NULL DEFAULT 0, '
            'goal INTEGER)',
          );
          await db.execute(
            'CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, '
            'exercise_type_id INTEGER NOT NULL REFERENCES exercise_types(id), '
            'performed_at INTEGER NOT NULL, reps INTEGER, weight_kg REAL, '
            'duration_seconds INTEGER)',
          );
          await db.execute(
            'CREATE TABLE reminders (id INTEGER PRIMARY KEY AUTOINCREMENT, '
            'exercise_type_id INTEGER NOT NULL REFERENCES exercise_types(id) '
            'ON DELETE CASCADE, hour INTEGER NOT NULL, minute INTEGER NOT '
            'NULL, days INTEGER NOT NULL, reps INTEGER, weight_kg REAL, '
            'duration_seconds INTEGER)',
          );
          final id = await db.insert('exercise_types', {
            'name': 'Squats',
            'kind': 'reps',
            'archived': 0,
          });
          await db.insert('reminders', {
            'exercise_type_id': id,
            'hour': 8,
            'minute': 0,
            'days': 1,
            'reps': 10,
          });
        },
      ),
    );
    await old.close();

    final db = await openLedgerDatabase(factory: f, path: path);
    final upgraded = LedgerRepository(db);
    final r = (await upgraded.reminders()).single;
    expect(r.style, ReminderStyle.doNow);
    expect(r.reps, 10);
    final log = await upgraded.saveReminder(
      Reminder(
        exerciseTypeId: r.exerciseTypeId,
        style: ReminderStyle.log,
        hour: 21,
        minute: 0,
        days: 1,
      ),
    );
    expect((await upgraded.reminders()).last, log);
    await db.close();
    await dir.delete(recursive: true);
  });
}

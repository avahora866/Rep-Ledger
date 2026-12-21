import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/backup.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/models.dart';

import 'helpers.dart';

Future<ExerciseType> typeNamed(LedgerRepository r, String name) async =>
    (await r.exerciseTypes()).firstWhere((t) => t.name == name);

void main() {
  late LedgerRepository repo;
  setUp(() async => repo = await newTestRepo());
  tearDown(() => repo.db.close());

  Future<void> seedLogs(LedgerRepository r) async {
    final curls = await typeNamed(r, 'Dumbbell curls');
    final stretch = await typeNamed(r, 'Hamstring stretch');
    await r.saveLog(
      LogEntry(
        exerciseTypeId: curls.id!,
        performedAt: DateTime(2026, 11, 16, 9, 0, 12),
        reps: 10,
        weightKg: 12.5,
      ),
    );
    await r.saveLog(
      LogEntry(
        exerciseTypeId: stretch.id!,
        performedAt: DateTime(2026, 11, 16, 9, 5),
        durationSeconds: 30,
      ),
    );
    await r.saveExerciseType(
      const ExerciseType(
        name: 'Plank',
        kind: ExerciseKind.timed,
        archived: true,
      ),
    );
  }

  test('export then import into a fresh db round-trips', () async {
    await seedLogs(repo);
    final json = await exportJson(repo);

    final other = await newTestRepo();
    final result = await importJson(other, json, ImportMode.replace);
    expect(result.typesAdded, 4);
    expect(result.logsAdded, 2);

    expect(await exportJson(other), isNot(isEmpty));
    final logs = await other.logsForDay(DateTime(2026, 11, 16));
    expect(logs.length, 2);
    expect(logs.first.weightKg, 12.5);
    expect(logs.first.performedAt, DateTime(2026, 11, 16, 9, 0, 12));
    expect((await typeNamed(other, 'Plank')).archived, isTrue);
    await other.db.close();
  });

  test('merge skips exact duplicates', () async {
    await seedLogs(repo);
    final json = await exportJson(repo);
    final r = await importJson(repo, json, ImportMode.merge);
    expect(r.logsAdded, 0);
    expect(r.logsSkipped, 2);
    expect(r.typesAdded, 0);
  });

  test('replace wipes existing data', () async {
    await seedLogs(repo);
    final file = jsonEncode({
      'app': 'rep_ledger',
      'formatVersion': 1,
      'exerciseTypes': [
        {'name': 'Squats', 'kind': 'reps'},
      ],
      'logs': [
        {
          'exercise': 'Squats',
          'performedAt': '2026-11-16T10:00:00Z',
          'reps': 20,
        },
      ],
    });
    await importJson(repo, file, ImportMode.replace);
    expect((await repo.exerciseTypes()).map((t) => t.name), ['Squats']);
  });

  test('kind conflict on merge aborts without changes', () async {
    final file = jsonEncode({
      'app': 'rep_ledger',
      'formatVersion': 1,
      'exerciseTypes': [
        {'name': 'Push ups', 'kind': 'timed'},
        {'name': 'New one', 'kind': 'reps'},
      ],
      'logs': [],
    });
    await expectLater(
      importJson(repo, file, ImportMode.merge),
      throwsFormatException,
    );
    expect((await repo.exerciseTypes()).length, 3);
  });

  test('rejects invalid files', () async {
    for (final bad in [
      'not json',
      '{"app":"something-else"}',
      jsonEncode({
        'app': 'rep_ledger',
        'formatVersion': 1,
        'exerciseTypes': [],
        'logs': [
          {'exercise': 'Ghost', 'performedAt': '2026-11-16T10:00:00Z'},
        ],
      }),
    ]) {
      await expectLater(
        importJson(repo, bad, ImportMode.replace),
        throwsFormatException,
      );
    }
    expect((await repo.exerciseTypes()).length, 3);
  });

  test('merge adds new exercises and logs alongside existing ones', () async {
    await seedLogs(repo);
    final file = jsonEncode({
      'app': 'rep_ledger',
      'formatVersion': 1,
      'exerciseTypes': [
        {'name': 'dumbbell CURLS', 'kind': 'weighted'},
        {'name': 'Squats', 'kind': 'reps', 'goal': 40},
      ],
      'logs': [
        {
          'exercise': 'dumbbell CURLS',
          'performedAt': '2026-11-16T12:00:00Z',
          'reps': 8,
          'weightKg': 15,
        },
        {
          'exercise': 'Squats',
          'performedAt': '2026-11-16T12:05:00Z',
          'reps': 20,
        },
      ],
    });
    final r = await importJson(repo, file, ImportMode.merge);
    expect(r.typesAdded, 1);
    expect(r.logsAdded, 2);
    expect(r.logsSkipped, 0);

    final types = await repo.exerciseTypes();
    expect(types.length, 5);
    expect(types.firstWhere((t) => t.name == 'Squats').goal, 40);
    // Case-insensitive name match: log attached to the existing exercise.
    final curls = await typeNamed(repo, 'Dumbbell curls');
    expect(await repo.logCountForType(curls.id!), 2);
  });

  test('rejects a newer format version and unknown kinds', () async {
    for (final bad in [
      jsonEncode({'app': 'rep_ledger', 'formatVersion': 99}),
      jsonEncode({'app': 'rep_ledger'}),
      jsonEncode({
        'app': 'rep_ledger',
        'formatVersion': 1,
        'exerciseTypes': [
          {'name': 'Rowing', 'kind': 'distance'},
        ],
      }),
      jsonEncode({
        'app': 'rep_ledger',
        'formatVersion': 1,
        'exerciseTypes': [
          {'name': 'Squats', 'kind': 'reps'},
        ],
        'logs': [
          {'exercise': 'Squats', 'performedAt': 'yesterday'},
        ],
      }),
    ]) {
      await expectLater(
        importJson(repo, bad, ImportMode.replace),
        throwsFormatException,
      );
    }
    expect((await repo.exerciseTypes()).length, 3);
  });

  test('export uses exercise names and omits empty fields', () async {
    await seedLogs(repo);
    final data = jsonDecode(await exportJson(repo)) as Map<String, dynamic>;
    expect(data['app'], 'rep_ledger');
    expect(data['formatVersion'], backupFormatVersion);
    final logs = (data['logs'] as List).cast<Map<String, dynamic>>();
    expect(logs.first, {
      'exercise': 'Dumbbell curls',
      'performedAt': DateTime(2026, 11, 16, 9, 0, 12).toUtc().toIso8601String(),
      'reps': 10,
      'weightKg': 12.5,
    });
    expect(logs.last.containsKey('reps'), isFalse);
    expect(logs.last['durationSeconds'], 30);
  });

  group('reminders', () {
    Future<Reminder> seedReminder(LedgerRepository r) async => r.saveReminder(
      Reminder(
        exerciseTypeId: (await typeNamed(r, 'Push ups')).id!,
        hour: 11,
        minute: 0,
        days: 0x15,
        reps: 15,
      ),
    );

    test('export lists reminders under their exercise', () async {
      await seedReminder(repo);
      final data = jsonDecode(await exportJson(repo)) as Map;
      expect(data['formatVersion'], 3);
      final push = (data['exerciseTypes'] as List).firstWhere(
        (t) => t['name'] == 'Push ups',
      );
      expect(push['reminders'], [
        {'style': 'do', 'hour': 11, 'minute': 0, 'days': 0x15, 'reps': 15},
      ]);
      final curls = (data['exerciseTypes'] as List).firstWhere(
        (t) => t['name'] == 'Dumbbell curls',
      );
      expect(curls.containsKey('reminders'), isFalse);
    });

    test('log reminders round-trip; a missing style imports as do', () async {
      final push = await typeNamed(repo, 'Push ups');
      final log = await repo.saveReminder(
        Reminder(
          exerciseTypeId: push.id!,
          style: ReminderStyle.log,
          hour: 20,
          minute: 30,
          days: Reminder.allDays,
          reps: 20,
        ),
      );
      final other = await newSeparateTestRepo();
      addTearDown(other.dispose);
      await importJson(other, await exportJson(repo), ImportMode.replace);
      final back = (await other.reminders()).single;
      expect(back.style, ReminderStyle.log);
      expect((back.hour, back.minute, back.days), (20, 30, log.days));
      expect(back.reps, 20);

      final v2 = jsonEncode({
        'app': 'rep_ledger',
        'formatVersion': 2,
        'exerciseTypes': [
          {
            'name': 'Push ups',
            'kind': 'reps',
            'archived': false,
            'reminders': [
              {'hour': 7, 'minute': 0, 'days': 1, 'reps': 5},
            ],
          },
        ],
        'logs': [],
      });
      await importJson(other, v2, ImportMode.replace);
      expect((await other.reminders()).single.style, ReminderStyle.doNow);
    });

    test('replace import round-trips reminders', () async {
      await seedReminder(repo);
      final json = await exportJson(repo);
      final other = await newSeparateTestRepo();
      addTearDown(other.dispose);
      await importJson(other, json, ImportMode.replace);

      final r = (await other.reminders()).single;
      expect(r.exerciseTypeId, (await typeNamed(other, 'Push ups')).id);
      expect((r.hour, r.minute, r.days, r.reps), (11, 0, 0x15, 15));
    });

    test('merging the same file twice adds reminders once', () async {
      await seedReminder(repo);
      final json = await exportJson(repo);
      final other = await newSeparateTestRepo();
      addTearDown(other.dispose);
      await importJson(other, json, ImportMode.merge);
      await importJson(other, json, ImportMode.merge);
      expect((await other.reminders()).length, 1);
      // And merging back into the source adds nothing.
      await importJson(repo, json, ImportMode.merge);
      expect((await repo.reminders()).length, 1);
    });

    test('a version 1 file without reminders still imports', () async {
      final r = await importJson(
        repo,
        jsonEncode({
          'app': 'rep_ledger',
          'formatVersion': 1,
          'exerciseTypes': [
            {'name': 'Squats', 'kind': 'reps'},
          ],
          'logs': [],
        }),
        ImportMode.merge,
      );
      expect(r.typesAdded, 1);
      expect(await repo.reminders(), isEmpty);
    });

    test('rejects reminders with bad days or times', () async {
      for (final bad in [
        {'hour': 11, 'minute': 0, 'days': 0, 'reps': 5},
        {'hour': 11, 'minute': 0, 'days': 128, 'reps': 5},
        {'hour': 24, 'minute': 0, 'days': 1, 'reps': 5},
        {'hour': 11, 'minute': 60, 'days': 1, 'reps': 5},
        {'hour': '11', 'minute': 0, 'days': 1, 'reps': 5},
      ]) {
        await expectLater(
          importJson(
            repo,
            jsonEncode({
              'app': 'rep_ledger',
              'formatVersion': 2,
              'exerciseTypes': [
                {
                  'name': 'Push ups',
                  'kind': 'reps',
                  'reminders': [bad],
                },
              ],
              'logs': [],
            }),
            ImportMode.merge,
          ),
          throwsFormatException,
          reason: '$bad',
        );
      }
      expect(await repo.reminders(), isEmpty);
    });
  });
}

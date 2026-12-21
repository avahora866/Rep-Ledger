import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models.dart';
import 'repository.dart';

/// 1: exercises and logs. 2: adds `reminders` under each exercise.
/// 3: adds each reminder's `style` (missing means "do").
const backupFormatVersion = 3;

enum ImportMode {
  /// Keep existing data; add new exercises and logs, skipping exact duplicates.
  merge,

  /// Wipe everything and load the file's contents.
  replace,
}

class ImportResult {
  const ImportResult({
    required this.typesAdded,
    required this.logsAdded,
    required this.logsSkipped,
  });
  final int typesAdded;
  final int logsAdded;
  final int logsSkipped;
}

/// Serialises everything to JSON. Logs reference exercises by name so the
/// file is human-readable and portable between installs.
Future<String> exportJson(LedgerRepository repo) async {
  final types = await repo.exerciseTypes();
  final namesById = {for (final t in types) t.id!: t.name};
  final logRows = await repo.db.query('logs', orderBy: 'performed_at, id');
  final remindersByType = <int, List<Reminder>>{};
  for (final r in await repo.reminders()) {
    remindersByType.putIfAbsent(r.exerciseTypeId, () => []).add(r);
  }
  final logs = logRows.map(LogEntry.fromRow);

  final data = {
    'app': 'rep_ledger',
    'formatVersion': backupFormatVersion,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'exerciseTypes': [
      for (final t in types)
        {
          'name': t.name,
          'kind': t.kind.dbValue,
          'archived': t.archived,
          if (t.goal != null) 'goal': t.goal,
          if (remindersByType[t.id] case final rs?)
            'reminders': [for (final r in rs) _reminderJson(r)],
        },
    ],
    'logs': [
      for (final l in logs)
        {
          'exercise': namesById[l.exerciseTypeId],
          'performedAt': l.performedAt.toUtc().toIso8601String(),
          if (l.reps != null) 'reps': l.reps,
          if (l.weightKg != null) 'weightKg': l.weightKg,
          if (l.durationSeconds != null) 'durationSeconds': l.durationSeconds,
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(data);
}

Map<String, Object?> _reminderJson(Reminder r) => {
  'style': r.style.dbValue,
  'hour': r.hour,
  'minute': r.minute,
  'days': r.days,
  'reps': ?r.reps,
  'weightKg': ?r.weightKg,
  'durationSeconds': ?r.durationSeconds,
};

/// A reminder from the file, not yet tied to an exercise id.
Reminder _parseReminder(Object? raw, String exercise) {
  bool intIn(Object? v, int lo, int hi) => v is int && v >= lo && v <= hi;
  if (raw is! Map ||
      !intIn(raw['hour'], 0, 23) ||
      !intIn(raw['minute'], 0, 59) ||
      !intIn(raw['days'], 1, Reminder.allDays) ||
      !const [null, 'do', 'log'].contains(raw['style'])) {
    throw FormatException('Invalid reminder for "$exercise"');
  }
  return Reminder(
    exerciseTypeId: 0,
    style: ReminderStyle.fromDb(raw['style'] as String?),
    hour: raw['hour'] as int,
    minute: raw['minute'] as int,
    days: raw['days'] as int,
    reps: (raw['reps'] as num?)?.toInt(),
    weightKg: (raw['weightKg'] as num?)?.toDouble(),
    durationSeconds: (raw['durationSeconds'] as num?)?.toInt(),
  );
}

class _ParsedLog {
  _ParsedLog(
    this.exercise,
    this.performedAt,
    this.reps,
    this.weightKg,
    this.durationSeconds,
  );
  final String exercise;
  final DateTime performedAt;
  final int? reps;
  final double? weightKg;
  final int? durationSeconds;
}

/// Validates the whole file before touching the database, then applies it in
/// a single transaction, so a bad file never leaves partial data behind.
Future<ImportResult> importJson(
  LedgerRepository repo,
  String json,
  ImportMode mode,
) async {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw const FormatException('File is not valid JSON');
  }
  if (decoded is! Map || decoded['app'] != 'rep_ledger') {
    throw const FormatException('Not a Rep Ledger export file');
  }
  final version = decoded['formatVersion'];
  if (version is! int || version > backupFormatVersion) {
    throw FormatException('Unsupported export format version: $version');
  }

  final fileTypes = <String, ExerciseType>{}; // lower-case name -> type
  final fileReminders = <String, List<Reminder>>{}; // lower-case name
  for (final raw in (decoded['exerciseTypes'] as List? ?? const [])) {
    if (raw is! Map || raw['name'] is! String || raw['kind'] is! String) {
      throw const FormatException('Invalid exercise entry in file');
    }
    final name = (raw['name'] as String).trim();
    if (name.isEmpty) throw const FormatException('Exercise with empty name');
    fileTypes[name.toLowerCase()] = ExerciseType(
      name: name,
      kind: ExerciseKind.fromDb(raw['kind'] as String),
      archived: raw['archived'] == true,
      goal: switch (raw['goal']) {
        final num g when g > 0 => g.toInt(),
        _ => null,
      },
    );
    fileReminders[name.toLowerCase()] = [
      for (final r in (raw['reminders'] as List? ?? const []))
        _parseReminder(r, name),
    ];
  }

  final logs = <_ParsedLog>[];
  for (final raw in (decoded['logs'] as List? ?? const [])) {
    if (raw is! Map ||
        raw['exercise'] is! String ||
        raw['performedAt'] is! String) {
      throw const FormatException('Invalid log entry in file');
    }
    final exercise = (raw['exercise'] as String).trim();
    if (!fileTypes.containsKey(exercise.toLowerCase())) {
      throw FormatException('Log refers to unknown exercise "$exercise"');
    }
    final performedAt = DateTime.tryParse(raw['performedAt'] as String);
    if (performedAt == null) {
      throw FormatException('Invalid date "${raw['performedAt']}"');
    }
    logs.add(
      _ParsedLog(
        exercise,
        performedAt.toLocal(),
        (raw['reps'] as num?)?.toInt(),
        (raw['weightKg'] as num?)?.toDouble(),
        (raw['durationSeconds'] as num?)?.toInt(),
      ),
    );
  }

  var typesAdded = 0, logsAdded = 0, logsSkipped = 0;

  await repo.db.transaction((txn) async {
    if (mode == ImportMode.replace) {
      await txn.delete('reminders');
      await txn.delete('logs');
      await txn.delete('exercise_types');
    }

    final idByName = <String, int>{};
    final existing = (await txn.query(
      'exercise_types',
    )).map(ExerciseType.fromRow);
    for (final t in existing) {
      idByName[t.name.toLowerCase()] = t.id!;
      final incoming = fileTypes[t.name.toLowerCase()];
      if (incoming != null && incoming.kind != t.kind) {
        throw FormatException(
          '"${t.name}" is "${t.kind.label}" here but '
          '"${incoming.kind.label}" in the file',
        );
      }
    }
    for (final entry in fileTypes.entries) {
      if (idByName.containsKey(entry.key)) continue;
      idByName[entry.key] = await txn.insert(
        'exercise_types',
        entry.value.toRow(),
      );
      typesAdded++;
    }

    for (final MapEntry(key: name, value: reminders) in fileReminders.entries) {
      final typeId = idByName[name]!;
      for (final r in reminders) {
        if (mode == ImportMode.merge) {
          final dup = await txn.rawQuery(
            'SELECT 1 FROM reminders WHERE exercise_type_id = ? AND style = ? '
            'AND hour = ? AND minute = ? AND days = ? AND reps IS ? '
            'AND weight_kg IS ? AND duration_seconds IS ? LIMIT 1',
            [
              typeId,
              r.style.dbValue,
              r.hour,
              r.minute,
              r.days,
              r.reps,
              r.weightKg,
              r.durationSeconds,
            ],
          );
          if (dup.isNotEmpty) continue;
        }
        final row = r.toRow()..['exercise_type_id'] = typeId;
        await txn.insert('reminders', row);
      }
    }

    for (final l in logs) {
      final typeId = idByName[l.exercise.toLowerCase()]!;
      final ms = l.performedAt.millisecondsSinceEpoch;
      if (mode == ImportMode.merge) {
        final dup = await txn.rawQuery(
          'SELECT 1 FROM logs WHERE exercise_type_id = ? AND performed_at = ? '
          'AND reps IS ? AND weight_kg IS ? AND duration_seconds IS ? LIMIT 1',
          [typeId, ms, l.reps, l.weightKg, l.durationSeconds],
        );
        if (dup.isNotEmpty) {
          logsSkipped++;
          continue;
        }
      }
      await txn.insert('logs', {
        'exercise_type_id': typeId,
        'performed_at': ms,
        'reps': l.reps,
        'weight_kg': l.weightKg,
        'duration_seconds': l.durationSeconds,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      logsAdded++;
    }
  });

  repo.notifyChanged();
  return ImportResult(
    typesAdded: typesAdded,
    logsAdded: logsAdded,
    logsSkipped: logsSkipped,
  );
}

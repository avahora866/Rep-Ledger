/// How an exercise is measured.
enum ExerciseKind {
  /// Bodyweight reps, e.g. "10 push ups".
  reps('reps', 'Reps'),

  /// Reps at a weight, e.g. "10 dumbbell curls at 10 kg".
  weighted('weighted', 'Reps + weight'),

  /// Held for a duration, e.g. "hamstring stretch for 30 seconds".
  timed('timed', 'Duration');

  const ExerciseKind(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static ExerciseKind fromDb(String value) => ExerciseKind.values.firstWhere(
    (k) => k.dbValue == value,
    orElse: () => throw FormatException('Unknown exercise kind "$value"'),
  );
}

class ExerciseType {
  const ExerciseType({
    this.id,
    required this.name,
    required this.kind,
    this.archived = false,
    this.goal,
  });

  final int? id;
  final String name;
  final ExerciseKind kind;

  /// Optional daily goal. Total reps for [ExerciseKind.reps] and
  /// [ExerciseKind.weighted]; total seconds for [ExerciseKind.timed].
  /// Null means no goal.
  final int? goal;

  /// Archived types keep their history but are hidden from the add-log picker.
  final bool archived;

  /// Pass [clearGoal] to remove the goal (since a null [goal] means "keep").
  ExerciseType copyWith({
    String? name,
    ExerciseKind? kind,
    bool? archived,
    int? goal,
    bool clearGoal = false,
  }) => ExerciseType(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    archived: archived ?? this.archived,
    goal: clearGoal ? null : (goal ?? this.goal),
  );

  factory ExerciseType.fromRow(Map<String, Object?> row) => ExerciseType(
    id: row['id'] as int,
    name: row['name'] as String,
    kind: ExerciseKind.fromDb(row['kind'] as String),
    archived: (row['archived'] as int) == 1,
    goal: row['goal'] as int?,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'name': name,
    'kind': kind.dbValue,
    'archived': archived ? 1 : 0,
    'goal': goal,
  };

  @override
  bool operator ==(Object other) =>
      other is ExerciseType &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.archived == archived &&
      other.goal == goal;

  @override
  int get hashCode => Object.hash(id, name, kind, archived, goal);
}

class LogEntry {
  const LogEntry({
    this.id,
    required this.exerciseTypeId,
    required this.performedAt,
    this.reps,
    this.weightKg,
    this.durationSeconds,
  });

  final int? id;
  final int exerciseTypeId;
  final DateTime performedAt;
  final int? reps;
  final double? weightKg;
  final int? durationSeconds;

  LogEntry copyWith({
    int? exerciseTypeId,
    DateTime? performedAt,
    int? reps,
    double? weightKg,
    int? durationSeconds,
  }) => LogEntry(
    id: id,
    exerciseTypeId: exerciseTypeId ?? this.exerciseTypeId,
    performedAt: performedAt ?? this.performedAt,
    reps: reps ?? this.reps,
    weightKg: weightKg ?? this.weightKg,
    durationSeconds: durationSeconds ?? this.durationSeconds,
  );

  factory LogEntry.fromRow(Map<String, Object?> row) => LogEntry(
    id: row['id'] as int,
    exerciseTypeId: row['exercise_type_id'] as int,
    performedAt: DateTime.fromMillisecondsSinceEpoch(
      row['performed_at'] as int,
    ),
    reps: row['reps'] as int?,
    weightKg: (row['weight_kg'] as num?)?.toDouble(),
    durationSeconds: row['duration_seconds'] as int?,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'exercise_type_id': exerciseTypeId,
    'performed_at': performedAt.millisecondsSinceEpoch,
    'reps': reps,
    'weight_kg': weightKg,
    'duration_seconds': durationSeconds,
  };
}

/// A daily-or-weekly prompt to do a set amount of an exercise.
///
/// [days] is a bitmask of weekdays: Monday = bit 0 … Sunday = bit 6, so
/// Mon/Wed/Fri is `0x15`. Amount fields follow the exercise's kind like
/// [LogEntry]: [reps] (+ [weightKg]) or [durationSeconds].
/// What a reminder is for, which decides how its notification behaves.
enum ReminderStyle {
  /// "Do it now": carries an amount, has Done / Skip, and stays on screen
  /// until one of them is pressed.
  doNow('do', 'Do it now'),

  /// "Log it": a plain nudge to record what was done. No amount; it's
  /// dismissed with a swipe and a tap opens the app.
  log('log', 'Log it');

  const ReminderStyle(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static ReminderStyle fromDb(String? v) => v == log.dbValue ? log : doNow;
}

class Reminder {
  const Reminder({
    this.id,
    required this.exerciseTypeId,
    this.style = ReminderStyle.doNow,
    required this.hour,
    required this.minute,
    required this.days,
    this.reps,
    this.weightKg,
    this.durationSeconds,
  });

  static const allDays = 0x7f;

  final int? id;
  final int exerciseTypeId;
  final ReminderStyle style;
  final int hour;
  final int minute;
  final int days;
  final int? reps;
  final double? weightKg;
  final int? durationSeconds;

  /// [weekday] uses [DateTime.monday] (1) … [DateTime.sunday] (7).
  bool firesOn(int weekday) => days & (1 << (weekday - 1)) != 0;

  /// The weekdays it fires on, Monday first.
  List<int> get weekdays => [
    for (var d = DateTime.monday; d <= DateTime.sunday; d++)
      if (firesOn(d)) d,
  ];

  Reminder copyWith({
    ReminderStyle? style,
    int? hour,
    int? minute,
    int? days,
    int? reps,
    double? weightKg,
    int? durationSeconds,
  }) => Reminder(
    id: id,
    exerciseTypeId: exerciseTypeId,
    style: style ?? this.style,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    days: days ?? this.days,
    reps: reps ?? this.reps,
    weightKg: weightKg ?? this.weightKg,
    durationSeconds: durationSeconds ?? this.durationSeconds,
  );

  factory Reminder.fromRow(Map<String, Object?> row) => Reminder(
    id: row['id'] as int,
    exerciseTypeId: row['exercise_type_id'] as int,
    style: ReminderStyle.fromDb(row['style'] as String?),
    hour: row['hour'] as int,
    minute: row['minute'] as int,
    days: row['days'] as int,
    reps: row['reps'] as int?,
    weightKg: (row['weight_kg'] as num?)?.toDouble(),
    durationSeconds: row['duration_seconds'] as int?,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'exercise_type_id': exerciseTypeId,
    'style': style.dbValue,
    'hour': hour,
    'minute': minute,
    'days': days,
    'reps': reps,
    'weight_kg': weightKg,
    'duration_seconds': durationSeconds,
  };

  @override
  bool operator ==(Object other) =>
      other is Reminder &&
      other.id == id &&
      other.exerciseTypeId == exerciseTypeId &&
      other.style == style &&
      other.hour == hour &&
      other.minute == minute &&
      other.days == days &&
      other.reps == reps &&
      other.weightKg == weightKg &&
      other.durationSeconds == durationSeconds;

  @override
  int get hashCode => Object.hash(
    id,
    exerciseTypeId,
    style,
    hour,
    minute,
    days,
    reps,
    weightKg,
    durationSeconds,
  );
}

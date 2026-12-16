import '../models.dart';
import 'grouping.dart';

String formatWeight(double kg) {
  final s = kg == kg.roundToDouble()
      ? kg.toStringAsFixed(0)
      // Strip the point too if rounding left only zeros (10.004 -> "10").
      : kg.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '$s kg';
}

String formatDuration(int totalSeconds) {
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  if (h > 0) return '${h}h ${m}m${s > 0 ? ' ${s}s' : ''}';
  if (m > 0) return '${m}m${s > 0 ? ' ${s}s' : ''}';
  return '${s}s';
}

String formatTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// One entry, e.g. "10 reps", "10 × 12.5 kg", "30s".
String describeEntry(ExerciseKind kind, LogEntry e) {
  switch (kind) {
    case ExerciseKind.reps:
      return '${e.reps ?? 0} reps';
    case ExerciseKind.weighted:
      return '${e.reps ?? 0} × ${formatWeight(e.weightKg ?? 0)}';
    case ExerciseKind.timed:
      return formatDuration(e.durationSeconds ?? 0);
  }
}

/// Group total, e.g. "30 reps · 3 sets" or "30 reps @ 10–12.5 kg · 325 kg vol".
String describeGroupTotal(LogGroup g) {
  final sets = '${g.entries.length} sets';
  switch (g.type.kind) {
    case ExerciseKind.reps:
      return '${g.totalReps} reps · $sets';
    case ExerciseKind.weighted:
      final lo = g.minWeight ?? 0, hi = g.maxWeight ?? 0;
      final weight = lo == hi
          ? formatWeight(lo)
          : '${formatWeight(lo).replaceAll(' kg', '')}–${formatWeight(hi)}';
      return '${g.totalReps} reps @ $weight · $sets · '
          '${formatWeight(g.volumeKg)} vol';
    case ExerciseKind.timed:
      return '${formatDuration(g.totalSeconds)} · $sets';
  }
}

/// A goal in its exercise's unit, e.g. "50 reps" or "1m".
String describeGoal(ExerciseKind kind, int goal) =>
    kind == ExerciseKind.timed ? formatDuration(goal) : '$goal reps';

/// A reminder's amount, e.g. "15 reps", "10 reps × 12.5 kg" or "1m 30s".
String describeReminderAmount(ExerciseKind kind, Reminder r) {
  switch (kind) {
    case ExerciseKind.reps:
      return '${r.reps ?? 0} reps';
    case ExerciseKind.weighted:
      return '${r.reps ?? 0} reps × ${formatWeight(r.weightKg ?? 0)}';
    case ExerciseKind.timed:
      return formatDuration(r.durationSeconds ?? 0);
  }
}

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// A reminder's weekday mask, e.g. "Every day", "Weekdays" or "Mon, Wed, Fri".
String describeDays(int days) {
  if (days == Reminder.allDays) return 'Every day';
  if (days == 0x1f) return 'Weekdays';
  if (days == 0x60) return 'Weekends';
  return [
    for (var i = 0; i < 7; i++)
      if (days & (1 << i) != 0) _dayNames[i],
  ].join(', ');
}

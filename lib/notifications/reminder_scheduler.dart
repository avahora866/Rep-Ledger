import 'dart:convert';

import '../data/repository.dart';
import '../logic/format.dart';
import '../models.dart';

/// The bits of the OS notification API the scheduler needs, so it can be
/// tested without a device.
abstract class NotificationGateway {
  /// Fires every week on [weekday] (1 = Monday) at [hour]:[minute] local time.
  Future<void> scheduleWeekly({
    required int id,
    required int weekday,
    required int hour,
    required int minute,
    required String title,
    required String body,
    required String payload,
  });

  /// Cancels scheduled notifications that haven't fired yet. Notifications
  /// already on screen stay.
  Future<void> cancelPending();
}

/// What a reminder notification logs when Done is pressed. Carried in the
/// notification itself, so editing or deleting the reminder afterwards
/// doesn't change what an on-screen notification logs.
class ReminderPayload {
  const ReminderPayload({
    required this.typeId,
    this.reps,
    this.weightKg,
    this.durationSeconds,
  });

  factory ReminderPayload.of(Reminder r) => ReminderPayload(
    typeId: r.exerciseTypeId,
    reps: r.reps,
    weightKg: r.weightKg,
    durationSeconds: r.durationSeconds,
  );

  final int typeId;
  final int? reps;
  final double? weightKg;
  final int? durationSeconds;

  String encode() => jsonEncode({
    'typeId': typeId,
    'reps': ?reps,
    'weightKg': ?weightKg,
    'durationSeconds': ?durationSeconds,
  });

  /// Null for anything that isn't an encoded payload.
  static ReminderPayload? decode(String? s) {
    if (s == null) return null;
    try {
      final m = jsonDecode(s);
      if (m is! Map || m['typeId'] is! int) return null;
      return ReminderPayload(
        typeId: m['typeId'] as int,
        reps: (m['reps'] as num?)?.toInt(),
        weightKg: (m['weightKg'] as num?)?.toDouble(),
        durationSeconds: (m['durationSeconds'] as num?)?.toInt(),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

/// OS notification id for one weekday of one reminder.
int reminderNotificationId(int reminderId, int weekday) =>
    reminderId * 10 + weekday;

class ReminderScheduler {
  ReminderScheduler(this.repo, this.gateway);

  final LedgerRepository repo;
  final NotificationGateway gateway;

  /// Replaces every pending schedule with one per (reminder, weekday) for
  /// exercises that aren't archived.
  Future<void> rescheduleAll() async {
    await gateway.cancelPending();
    final types = {for (final t in await repo.exerciseTypes()) t.id!: t};
    for (final r in await repo.reminders()) {
      final type = types[r.exerciseTypeId];
      if (type == null || type.archived) continue;
      for (final weekday in r.weekdays) {
        await gateway.scheduleWeekly(
          id: reminderNotificationId(r.id!, weekday),
          weekday: weekday,
          hour: r.hour,
          minute: r.minute,
          title: type.name,
          body: describeReminderAmount(type.kind, r),
          payload: ReminderPayload.of(r).encode(),
        );
      }
    }
  }
}

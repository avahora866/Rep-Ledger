import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:sqflite/sqflite.dart';

import '../data/repository.dart';
import '../logic/format.dart';
import '../models.dart';

/// The bits of the OS notification API the scheduler needs, so it can be
/// tested without a device.
abstract class NotificationGateway {
  /// Fires every week on [weekday] (1 = Monday) at [hour]:[minute] local time.
  /// [style] picks how the notification behaves (see [ReminderStyle]).
  Future<void> scheduleWeekly({
    required int id,
    required ReminderStyle style,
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

/// The reminder a [reminderNotificationId] belongs to.
int reminderIdOfNotification(int notificationId) => notificationId ~/ 10;

/// "Do it now" notifications that are showing and not answered yet.
abstract class WaitingReminders {
  /// Their notification ids, in a stable order.
  Future<List<int>> ids();

  /// Removes one from the notification shade.
  Future<void> clear(int id);
}

class ReminderScheduler {
  ReminderScheduler(this.repo, this.gateway);

  final LedgerRepository repo;
  final NotificationGateway gateway;

  Future<void> _running = Future.value();
  bool _queued = false;

  /// Completes once no reschedule is running or queued.
  Future<void> get idle => _running;

  /// Reschedules whenever the repository's reminders or exercises change.
  /// Changes during a run trigger one more run after it, never an overlap.
  void watch() => repo.reminderInputs.addListener(requestReschedule);

  void dispose() => repo.reminderInputs.removeListener(requestReschedule);

  void requestReschedule() {
    if (_queued) return;
    _queued = true;
    _running = _running.then((_) async {
      _queued = false;
      try {
        await rescheduleAll();
      } catch (e, st) {
        // Keep the chain alive so later changes still reschedule.
        debugPrint('Rescheduling reminders failed: $e\n$st');
      }
    });
  }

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
          style: r.style,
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

const reminderActionDone = 'done';
const reminderActionSkip = 'skip';

/// Handles a tap on a reminder notification. Done logs the payload's amount
/// at [now] and returns true; anything else (Skip, a tap on the body, a
/// payload for an exercise that no longer exists) writes nothing.
Future<bool> handleReminderAction(
  LedgerRepository repo, {
  required String? actionId,
  required String? payload,
  DateTime Function() now = DateTime.now,
}) async {
  if (actionId != reminderActionDone) return false;
  final p = ReminderPayload.decode(payload);
  if (p == null) return false;
  final type = await repo.exerciseType(p.typeId);
  if (type == null) return false;
  // The amount must fit the exercise as it is now, or the log would be empty.
  final fits = switch (type.kind) {
    ExerciseKind.reps => (p.reps ?? 0) > 0,
    ExerciseKind.weighted => (p.reps ?? 0) > 0 && p.weightKg != null,
    ExerciseKind.timed => (p.durationSeconds ?? 0) > 0,
  };
  if (!fits) return false;
  await repo.saveLog(
    LogEntry(
      exerciseTypeId: type.id!,
      performedAt: now(),
      reps: type.kind == ExerciseKind.timed ? null : p.reps,
      weightKg: type.kind == ExerciseKind.weighted ? p.weightKg : null,
      durationSeconds: type.kind == ExerciseKind.timed
          ? p.durationSeconds
          : null,
    ),
  );
  return true;
}

/// Runs [handleReminderAction] on a database connection of its own, for the
/// notification's background isolate, then closes that connection.
Future<bool> logReminderActionWithOwnConnection({
  required String? actionId,
  required String? payload,
  DatabaseFactory? factory,
  String? path,
}) async {
  if (actionId != reminderActionDone) return false;
  // A private connection: the shared one may be the app's, and closing it
  // would break the app until restart.
  final db = await openLedgerDatabase(
    factory: factory,
    path: path,
    singleInstance: false,
  );
  try {
    return await handleReminderAction(
      LedgerRepository(db),
      actionId: actionId,
      payload: payload,
    );
  } finally {
    await db.close();
  }
}

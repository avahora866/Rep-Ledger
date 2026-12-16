import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/repository.dart';
import 'reminder_scheduler.dart';

const _channelId = 'reminders';
const _channelName = 'Exercise reminders';

final _plugin = FlutterLocalNotificationsPlugin();

const _details = NotificationDetails(
  android: AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: 'Reminders to do a set amount of an exercise',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
    // Stays until Done or Skip (or a swipe, which Android 14+ always allows).
    ongoing: true,
    autoCancel: false,
    actions: [
      AndroidNotificationAction(reminderActionDone, 'Done'),
      AndroidNotificationAction(reminderActionSkip, 'Skip'),
    ],
  ),
);

/// Done and Skip run here, in a background isolate, whether or not the app
/// is open. The plugin removes the notification itself (actions cancel by
/// default); open screens pick up the new log when the app resumes.
@pragma('vm:entry-point')
Future<void> onReminderActionInBackground(NotificationResponse r) async {
  if (r.actionId != reminderActionDone) return;
  DartPluginRegistrant.ensureInitialized();
  final db = await openLedgerDatabase();
  try {
    await handleReminderAction(
      LedgerRepository(db),
      actionId: r.actionId,
      payload: r.payload,
    );
  } finally {
    await db.close();
  }
}

/// The next [weekday] (1 = Monday) at [hour]:[minute] in the local zone,
/// strictly after [from].
tz.TZDateTime nextWeekdayTime(
  int weekday,
  int hour,
  int minute, {
  required tz.TZDateTime from,
}) {
  var t = tz.TZDateTime(
    from.location,
    from.year,
    from.month,
    from.day,
    hour,
    minute,
  );
  while (t.weekday != weekday || !t.isAfter(from)) {
    t = tz.TZDateTime(t.location, t.year, t.month, t.day + 1, hour, minute);
  }
  return t;
}

class LocalNotificationGateway implements NotificationGateway {
  @override
  Future<void> cancelPending() => _plugin.cancelAllPendingNotifications();

  @override
  Future<void> scheduleWeekly({
    required int id,
    required int weekday,
    required int hour,
    required int minute,
    required String title,
    required String body,
    required String payload,
  }) async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final exact = await android?.canScheduleExactNotifications() ?? false;
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      payload: payload,
      scheduledDate: nextWeekdayTime(
        weekday,
        hour,
        minute,
        from: tz.TZDateTime.now(tz.local),
      ),
      notificationDetails: _details,
      // Without the exact alarm permission, Android may deliver it a few
      // minutes late rather than not at all.
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }
}

/// Sets up time zones and the plugin, asks to post notifications if any
/// reminders exist, and returns a
/// scheduler bound to the device. Returns null off Android.
Future<ReminderScheduler?> initNotifications(LedgerRepository repo) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  tzdata.initializeTimeZones();
  try {
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
  } catch (_) {
    // Unknown zone name: fall back to UTC rather than not scheduling.
  }
  await _plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ),
    onDidReceiveBackgroundNotificationResponse: onReminderActionInBackground,
  );
  if ((await repo.reminders()).isNotEmpty) {
    await requestReminderPermissions(askExact: false);
  }
  return ReminderScheduler(repo, LocalNotificationGateway());
}

/// Asks to post notifications (Android shows the prompt only while it's
/// undecided). With [askExact], also opens the "Alarms & reminders" setting
/// if exact timing isn't allowed yet; that's a full settings page, so it's
/// only done right after the user saves a reminder.
Future<void> requestReminderPermissions({required bool askExact}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  final android = _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.requestNotificationsPermission();
  if (askExact && await android?.canScheduleExactNotifications() == false) {
    await android?.requestExactAlarmsPermission();
  }
}

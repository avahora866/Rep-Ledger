import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/repository.dart';
import '../models.dart';
import 'reminder_scheduler.dart';

final _plugin = FlutterLocalNotificationsPlugin();

const _doNowChannelId = 'reminders';

/// "Do it now": meant to be hard to miss. The full-screen intent keeps the
/// pop-up on screen until Done or Skip instead of sliding away after a few
/// seconds (Android 14+ needs the "full screen notifications" permission for
/// that; without it this is a normal high-priority notification). On a locked
/// phone it opens the app instead, which shows [LocalWaitingReminders] full
/// screen once unlocked. Ongoing so
/// it can't be cleared with "Clear all"; Android 14+ still lets a deliberate
/// swipe remove it.
const _doNowDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    _doNowChannelId,
    'Exercise now',
    channelDescription: 'Reminders to do a set amount of an exercise',
    importance: Importance.max,
    priority: Priority.max,
    category: AndroidNotificationCategory.alarm,
    fullScreenIntent: true,
    ongoing: true,
    autoCancel: false,
    actions: [
      AndroidNotificationAction(reminderActionDone, 'Done'),
      AndroidNotificationAction(reminderActionSkip, 'Skip'),
    ],
  ),
);

/// "Log it": the same Done / Skip, but an ordinary notification that pops
/// up briefly, then sits in the shade and can be swiped away.
const _logDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    'log_reminders',
    'Log reminders',
    channelDescription: 'Reminders that slide away into the notification shade',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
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
  await logReminderActionWithOwnConnection(
    actionId: r.actionId,
    payload: r.payload,
  );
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
    required ReminderStyle style,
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
      notificationDetails: style == ReminderStyle.doNow
          ? _doNowDetails
          : _logDetails,
      // Without the exact alarm permission, Android may deliver it a few
      // minutes late rather than not at all.
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }
}

class LocalWaitingReminders implements WaitingReminders {
  @override
  Future<List<int>> ids() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return [];
    // Android doesn't promise an order, nor does the plugin report post
    // times, so go by id to keep the order stable.
    return [
      for (final n in await _plugin.getActiveNotifications())
        if (n.channelId == _doNowChannelId && n.id != null) n.id!,
    ]..sort();
  }

  @override
  Future<void> clear(int id) => _plugin.cancel(id: id);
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
/// if exact timing isn't allowed yet; with [askFullScreen], the "full screen
/// notifications" setting that keeps "do it now" reminders on screen (Android
/// 14+ only, and only while it isn't granted). Those are full settings pages,
/// so they're only opened right after the user saves a reminder.
Future<void> requestReminderPermissions({
  required bool askExact,
  bool askFullScreen = false,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  final android = _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.requestNotificationsPermission();
  if (askExact && await android?.canScheduleExactNotifications() == false) {
    await android?.requestExactAlarmsPermission();
  }
  if (askFullScreen) await android?.requestFullScreenIntentPermission();
}

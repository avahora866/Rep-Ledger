import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/data/repository.dart';
import 'package:rep_ledger_v2/logic/format.dart';
import 'package:rep_ledger_v2/models.dart';
import 'package:rep_ledger_v2/notifications/reminder_scheduler.dart';

import 'helpers.dart';

class FakeGateway implements NotificationGateway {
  final calls = <String>[];
  final scheduled = <Map<String, Object>>[];

  @override
  Future<void> cancelPending() async => calls.add('cancelPending');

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
    calls.add('schedule');
    scheduled.add({
      'id': id,
      'style': style,
      'weekday': weekday,
      'hour': hour,
      'minute': minute,
      'title': title,
      'body': body,
      'payload': payload,
    });
  }
}

void main() {
  late LedgerRepository repo;
  late FakeGateway gateway;
  late ExerciseType pushUps;

  setUp(() async {
    repo = await newTestRepo();
    gateway = FakeGateway();
    pushUps = (await repo.exerciseTypes()).firstWhere(
      (t) => t.name == 'Push ups',
    );
  });
  tearDown(() => repo.db.close());

  test('schedules one weekly alarm per selected weekday', () async {
    final r = await repo.saveReminder(
      Reminder(
        exerciseTypeId: pushUps.id!,
        hour: 11,
        minute: 0,
        days: 0x15,
        reps: 15,
      ),
    );
    await ReminderScheduler(repo, gateway).rescheduleAll();

    expect(gateway.calls.first, 'cancelPending');
    expect(gateway.scheduled.map((s) => s['id']), [
      r.id! * 10 + 1,
      r.id! * 10 + 3,
      r.id! * 10 + 5,
    ]);
    expect(gateway.scheduled.map((s) => s['weekday']), [1, 3, 5]);
    final first = gateway.scheduled.first;
    expect(first['hour'], 11);
    expect(first['minute'], 0);
    expect(first['style'], ReminderStyle.doNow);
    expect(first['title'], 'Push ups');
    expect(first['body'], '15 reps');
    final payload = ReminderPayload.decode(first['payload'] as String)!;
    expect(payload.typeId, pushUps.id);
    expect(payload.reps, 15);
  });

  test('log reminders schedule a nudge without an amount', () async {
    await repo.saveReminder(
      Reminder(
        exerciseTypeId: pushUps.id!,
        style: ReminderStyle.log,
        hour: 20,
        minute: 0,
        days: 1,
      ),
    );
    await ReminderScheduler(repo, gateway).rescheduleAll();

    final s = gateway.scheduled.single;
    expect(s['style'], ReminderStyle.log);
    expect(s['title'], 'Log your Push ups');
    expect(s['body'], "Tap to record what you've done.");
    expect(ReminderPayload.decode(s['payload'] as String), isNull);
  });

  test('archived exercises are not scheduled', () async {
    await repo.saveReminder(
      Reminder(
        exerciseTypeId: pushUps.id!,
        hour: 11,
        minute: 0,
        days: Reminder.allDays,
        reps: 15,
      ),
    );
    await repo.saveExerciseType(pushUps.copyWith(archived: true));
    await ReminderScheduler(repo, gateway).rescheduleAll();

    expect(gateway.calls, ['cancelPending']);
  });

  test('watch reschedules after changes, one run at a time', () async {
    final scheduler = ReminderScheduler(repo, gateway)..watch();
    Reminder r(int h) => Reminder(
      exerciseTypeId: pushUps.id!,
      hour: h,
      minute: 0,
      days: 1,
      reps: 5,
    );
    // Two quick changes: the second lands while the first run is going.
    await repo.saveReminder(r(9));
    await repo.saveReminder(r(10));
    await scheduler.idle;

    // Last run saw both reminders; runs never overlapped.
    final lastCancel = gateway.calls.lastIndexOf('cancelPending');
    expect(gateway.calls.sublist(lastCancel + 1), ['schedule', 'schedule']);
    expect(
      gateway.calls.where((c) => c == 'cancelPending').length,
      lessThanOrEqualTo(2),
    );

    scheduler.dispose();
    gateway.calls.clear();
    await repo.saveReminder(r(11));
    await scheduler.idle;
    expect(gateway.calls, isEmpty);
  });

  test('payload round-trips and junk decodes to null', () {
    const p = ReminderPayload(
      typeId: 3,
      reps: 8,
      weightKg: 12.5,
      durationSeconds: null,
    );
    final back = ReminderPayload.decode(p.encode())!;
    expect(back.typeId, 3);
    expect(back.reps, 8);
    expect(back.weightKg, 12.5);
    expect(back.durationSeconds, isNull);
    expect(ReminderPayload.decode('junk'), isNull);
    expect(ReminderPayload.decode(null), isNull);
    expect(ReminderPayload.decode('{"reps": 3}'), isNull);
  });

  test('describeReminderAmount by kind', () {
    Reminder r({int? reps, double? kg, int? secs}) => Reminder(
      exerciseTypeId: 1,
      hour: 0,
      minute: 0,
      days: 1,
      reps: reps,
      weightKg: kg,
      durationSeconds: secs,
    );
    expect(describeReminderAmount(ExerciseKind.reps, r(reps: 15)), '15 reps');
    expect(
      describeReminderAmount(ExerciseKind.weighted, r(reps: 10, kg: 12.5)),
      '10 reps × 12.5 kg',
    );
    expect(describeReminderAmount(ExerciseKind.timed, r(secs: 90)), '1m 30s');
  });
}

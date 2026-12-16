import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/notifications/local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  tzdata.initializeTimeZones();
  final london = tz.getLocation('Europe/London');

  // Wednesday 16 Dec 2026.
  final wed10 = tz.TZDateTime(london, 2026, 12, 16, 10, 0);

  test('later today when today matches and the time is still ahead', () {
    expect(
      nextWeekdayTime(DateTime.wednesday, 11, 0, from: wed10),
      tz.TZDateTime(london, 2026, 12, 16, 11, 0),
    );
  });

  test('next week when today matches but the time has passed', () {
    expect(
      nextWeekdayTime(DateTime.wednesday, 9, 0, from: wed10),
      tz.TZDateTime(london, 2026, 12, 23, 9, 0),
    );
  });

  test('exactly now counts as passed', () {
    expect(
      nextWeekdayTime(DateTime.wednesday, 10, 0, from: wed10),
      tz.TZDateTime(london, 2026, 12, 23, 10, 0),
    );
  });

  test('a later weekday this week and an earlier one next week', () {
    expect(
      nextWeekdayTime(DateTime.friday, 11, 0, from: wed10),
      tz.TZDateTime(london, 2026, 12, 18, 11, 0),
    );
    expect(
      nextWeekdayTime(DateTime.monday, 11, 0, from: wed10),
      tz.TZDateTime(london, 2026, 12, 21, 11, 0),
    );
  });

  test('keeps the wall-clock time across a DST change', () {
    // Clocks go forward on Sunday 29 March 2026 in London.
    final fri = tz.TZDateTime(london, 2026, 3, 27, 12, 0);
    final t = nextWeekdayTime(DateTime.monday, 11, 0, from: fri);
    expect(t, tz.TZDateTime(london, 2026, 3, 30, 11, 0));
    expect(t.hour, 11);
  });
}

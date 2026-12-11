import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/logic/format.dart';
import 'package:rep_ledger_v2/models.dart';

void main() {
  test('formatWeight drops trailing zeros', () {
    expect(formatWeight(10), '10 kg');
    expect(formatWeight(12.5), '12.5 kg');
    expect(formatWeight(12.25), '12.25 kg');
    expect(formatWeight(0), '0 kg');
  });

  test('formatWeight never leaves a dangling decimal point', () {
    // These round to a whole number at two decimals.
    expect(formatWeight(10.004), '10 kg');
    expect(formatWeight(12.999), '13 kg');
  });

  test('formatDuration', () {
    expect(formatDuration(0), '0s');
    expect(formatDuration(45), '45s');
    expect(formatDuration(60), '1m');
    expect(formatDuration(95), '1m 35s');
    expect(formatDuration(3600), '1h 0m');
    expect(formatDuration(3725), '1h 2m 5s');
  });

  test('formatTime pads hours and minutes', () {
    expect(formatTime(DateTime(2026, 1, 1, 7, 5)), '07:05');
    expect(formatTime(DateTime(2026, 1, 1, 23, 59)), '23:59');
  });

  test('describeGoal uses the kind\'s unit', () {
    expect(describeGoal(ExerciseKind.reps, 50), '50 reps');
    expect(describeGoal(ExerciseKind.weighted, 20), '20 reps');
    expect(describeGoal(ExerciseKind.timed, 90), '1m 30s');
  });
}

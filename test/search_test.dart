import 'package:flutter_test/flutter_test.dart';
import 'package:rep_ledger_v2/logic/search.dart';

void main() {
  test('ignores case, spaces and hyphens', () {
    for (final q in ['', '  ', 'push', 'UPS', 'pushup', 'push-ups', 'ups pu']) {
      expect(matchesSearch('Push ups', q), isTrue, reason: '"$q"');
    }
    expect(matchesSearch('Pull-ups', 'pull ups'), isTrue);
  });

  test('every word must match', () {
    expect(matchesSearch('Dumbbell curls', 'curl dumb'), isTrue);
    expect(matchesSearch('Dumbbell curls', 'curl barbell'), isFalse);
  });
}

import 'package:basketball_stats/match_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pause freezes time, resume uses the remainder and zero stops', () {
    final started = MatchClock(minutes: 1).toggleAt(100);
    expect(started.remainingAt(10100), 50000);
    final paused = started.toggleAt(10100);
    final restored = MatchClock.fromJson(paused.toJson());
    expect(restored.runningAt(20000), isFalse);
    expect(restored.remainingAt(20000), 50000);
    final resumed = restored.toggleAt(20000);
    final runningRestored = MatchClock.fromJson(resumed.toJson());
    expect(runningRestored.remainingAt(20500), 49500);
    expect(runningRestored.remainingAt(75000), 0);
    expect(runningRestored.runningAt(75000), isFalse);
    expect(formatClock(49500), '00:50');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:basketball_stats/shot_tracker.dart';

void main() {
  BallObservation p(double x, double y, int ms) =>
      BallObservation(x, y, Duration(milliseconds: ms));

  test(
    'confirmed visual descent distinguishes central make and outside miss',
    () {
      final tracker = ShotTracker(left: .4, right: .6, rimY: .5);
      expect(tracker.add(p(.5, .40, 0)), isNull);
      expect(tracker.add(p(.5, .51, 100)), isNull);
      expect(tracker.add(p(.5, .58, 200)), ShotOutcome.possibleMake);
      expect(tracker.add(p(.5, .40, 300)), isNull);
      expect(tracker.add(p(.5, .51, 400)), isNull);
      expect(tracker.add(p(.5, .58, 500)), isNull);
      expect(tracker.add(p(.32, .40, 2000)), isNull);
      expect(tracker.add(p(.32, .52, 2100)), isNull);
      expect(tracker.add(p(.31, .58, 2200)), ShotOutcome.possibleMiss);
    },
  );

  test('occlusion, rim edge and upward travel do not create a result', () {
    final tracker = ShotTracker(left: .4, right: .6, rimY: .5);
    expect(tracker.add(p(.5, .36, 0)), isNull);
    expect(tracker.add(p(.5, .54, 450)), isNull);
    expect(tracker.add(p(.5, .6, 500)), isNull);
    expect(tracker.add(p(.42, .36, 600)), isNull);
    expect(tracker.add(p(.42, .51, 700)), isNull);
    expect(tracker.add(p(.42, .58, 800)), isNull);
    expect(tracker.add(p(.5, .53, 900)), isNull);
    expect(tracker.add(p(.5, .45, 1000)), isNull);
  });
}

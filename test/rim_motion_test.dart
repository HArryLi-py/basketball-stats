import 'dart:typed_data';

import 'package:basketball_stats/rim_motion.dart';
import 'package:basketball_stats/shot_notice.dart';
import 'package:basketball_stats/shot_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List patch(int? y, {int x = 48, int bg = 20}) {
  const side = RimMotion.side;
  final data = Uint8List(side * side)..fillRange(0, side * side, bg);
  if (y != null) {
    for (var row = y - 6; row < y + 6; row++) {
      final start = row * side + x - 6;
      data.fillRange(start, start + 12, 200);
    }
  }
  return data;
}

void main() {
  late ShotTracker tracker;
  setUp(() {
    tracker = ShotTracker(left: .375, right: .625, rimY: .5);
    tracker.scan([], patch: patch(null), time: Duration.zero);
  });
  ({BallObservation? ball, ShotOutcome? outcome, bool motion}) step(
    int ms,
    int? y, {
    int x = 48,
    double? neural,
    int bg = 20,
  }) {
    final t = Duration(milliseconds: ms);
    return tracker.scan(
      [if (neural != null) BallObservation(neural, y! / 96, t)],
      patch: patch(y, x: x, bg: bg),
      time: t,
    );
  }

  test('固定镜头出现完整下落才提示，网络往返后保留运动辅助来源', () {
    expect(step(100, 28).outcome, isNull);
    expect(step(200, 50).outcome, isNull);
    final result = step(300, 63);
    expect(result.motion, isTrue);
    expect(result.outcome, ShotOutcome.possibleMake);
    expect(tracker.motionCandidates, 1);
    expect(tracker.ballFrames, 0);
    final notice = ShotNotice(
      id: 'demo',
      basket: '篮筐 A',
      outcome: result.outcome,
      motion: result.motion,
      capturedAt: DateTime.utc(2026),
    );
    expect(ShotNotice.fromJson(notice.toJson())!.message, contains('运动辅助'));
    step(400, 28, neural: .5);
    step(500, 50, neural: .5);
    expect(step(600, 63, neural: .5).outcome, isNull);
    expect(tracker.candidates, 1);
  });

  test('镜头抖动、采样空档和上行都不能完成轨迹', () {
    step(100, 28);
    step(150, null, bg: 230);
    step(200, 50);
    expect(step(300, 63).outcome, isNull);
    expect(tracker.unstableFrames, 1);
    step(400, 28);
    step(700, 50);
    expect(step(800, 63).outcome, isNull);
    step(900, 50);
    expect(step(1000, 28).outcome, isNull);
    expect(tracker.candidates, 0);
  });

  test('两路结果冲突不提报，达成一致只提报一次', () {
    step(100, 28, neural: .25);
    step(200, 50, neural: .25);
    expect(step(300, 63, neural: .25).outcome, isNull);
    step(2000, null);
    step(2100, 28, neural: .5);
    step(2200, 50, neural: .5);
    final result = step(2300, 63, neural: .5);
    expect(result.outcome, ShotOutcome.possibleMake);
    expect(result.motion, isFalse);
    expect(tracker.candidates, 1);
  });

  test('两路各自不完整的轨迹不会拼接', () {
    tracker.scan([const BallObservation(.5, .28, Duration(milliseconds: 100))]);
    step(200, 50);
    expect(step(300, 63).outcome, isNull);
    expect(tracker.candidates, 0);
  });
}

import 'dart:typed_data';

import 'rim_motion.dart';

/// Ball center in normalized upright image coordinates.
class BallObservation {
  const BallObservation(this.x, this.y, this.time, {this.score = 1});
  final double x, y;
  final Duration time;
  final double score;
}

enum ShotOutcome { possibleMake, possibleMiss }

/// Uses visual evidence above, at, and below the marked rim. A gap can
/// invalidate evidence but cannot itself produce a make or a miss.
class ShotTracker {
  ShotTracker({required this.left, required this.right, required this.rimY}) {
    if (!(left >= 0 && left < right && right <= 1 && rimY > 0 && rimY < 1)) {
      throw ArgumentError('篮筐坐标必须在 0 到 1 之间');
    }
  }

  final double left, right, rimY;
  static const maxGap = Duration(milliseconds: 320);
  static const maxFlight = Duration(milliseconds: 1100);
  static const cooldown = Duration(milliseconds: 1500);
  BallObservation? _above;
  BallObservation? _last;
  ShotOutcome? _crossing;
  Duration? _lastEvent;

  int frames = 0, ballFrames = 0, trackedFrames = 0, candidates = 0;
  int motionCandidates = 0;
  RimMotion? _motion;
  ShotTracker? _motionPath;
  int get unstableFrames => _motion?.unstableFrames ?? 0;

  // A processed frame is not necessarily a detected ball, let alone a basket.
  ({BallObservation? ball, ShotOutcome? outcome, bool motion}) scan(
    List<BallObservation> detected, {
    Uint8List? patch,
    Duration? time,
  }) {
    frames++;
    if (detected.isNotEmpty) ballFrames++;
    final ball = choose(detected);
    if (ball != null) trackedFrames++;
    final lastEvent = _lastEvent;
    final neural = ball == null ? null : add(ball);
    // Never stitch a motion blob to a model detection. Each path must
    // independently show a downward crossing and a follow-through.
    ShotOutcome? movement;
    if (patch != null && time != null) {
      final motion = _motion ??= RimMotion();
      final spot = motion.locate(patch, time);
      if (motion.unstable) _motionPath = null;
      if (spot != null) {
        final path = _motionPath ??= ShotTracker(
          left: .375,
          right: .625,
          rimY: .5,
        );
        path._lastEvent = lastEvent;
        final previous = path._last;
        if (previous != null &&
            time - previous.time > const Duration(milliseconds: 210)) {
          path._clearEvidence();
        }
        movement = path.add(BallObservation(spot.x, spot.y, time));
      }
    }
    final conflict = neural != null && movement != null && movement != neural;
    final outcome = conflict ? null : neural ?? movement;
    if (neural != null || movement != null) {
      _clearEvidence();
      _motionPath?._clearEvidence();
      final at = neural != null ? ball!.time : time!;
      _lastEvent = at;
      _motionPath?._lastEvent = at;
    }
    final motionOnly = outcome != null && neural == null;
    if (motionOnly) motionCandidates++;
    if (outcome != null) candidates++;
    return (ball: ball, outcome: outcome, motion: motionOnly);
  }

  String get summary =>
      '已分析 $frames 帧 · 模型检出球 $ballFrames 帧 · 纳入轨迹 $trackedFrames 帧';

  String? get guidance {
    if (frames == 0) return null;
    if (frames >= 10 && unstableFrames * 3 > frames) {
      return '篮圈周围画面变化过大，请固定机位并检查遮挡。';
    }
    if (motionCandidates > 0) {
      return '其中 $motionCandidates 次来自运动辅助，可能受篮网或人手干扰，请逐次核对。';
    }
    if (candidates > 0) return null;
    if (ballFrames == 0) return '未检出球。若已试投，请靠近篮筐、改善逆光或改用人工标记。';
    if (trackedFrames == 0) return '没有可跟踪的篮圈附近球点，请检查篮圈标定。';
    return '球的轨迹不足以判定结果，请人工核对。';
  }

  double get _width => right - left;
  double get _margin => _width * .25;
  double get _clear => (_width * .16).clamp(.008, .07);

  void _clearEvidence() {
    _above = null;
    _last = null;
    _crossing = null;
  }

  BallObservation? choose(List<BallObservation> detected) {
    final nearby = detected
        .where(
          (sample) =>
              sample.x.isFinite &&
              sample.y.isFinite &&
              sample.score >= .30 &&
              sample.x >= left - _width * 1.25 &&
              sample.x <= right + _width * 1.25 &&
              (sample.y - rimY).abs() <= (_width * 2.2).clamp(.1, .38),
        )
        .toList();
    if (nearby.isEmpty) return null;
    final preceding = _last;
    double merit(BallObservation sample) {
      if (preceding == null || sample.time - preceding.time > maxGap) {
        return sample.score;
      }
      final distance =
          (sample.x - preceding.x).abs() + (sample.y - preceding.y).abs();
      return sample.score - distance * 1.5;
    }

    nearby.sort((a, b) => merit(b).compareTo(merit(a)));
    if (nearby.length > 1 &&
        merit(nearby[0]) - merit(nearby[1]) < .08 &&
        (nearby[0].x - nearby[1].x).abs() > _width * .4) {
      return null;
    }
    return nearby.first;
  }

  ShotOutcome? add(BallObservation ball) {
    if (!ball.x.isFinite ||
        !ball.y.isFinite ||
        ball.score < .30 ||
        ball.x < 0 ||
        ball.x > 1 ||
        ball.y < 0 ||
        ball.y > 1) {
      _clearEvidence();
      return null;
    }
    final last = _last;
    if (last != null &&
        (ball.time <= last.time || ball.time - last.time > maxGap)) {
      _clearEvidence();
      if (ball.time <= last.time) return null;
    }
    final previous = _last;
    _last = ball;
    if (_lastEvent case final recent? when ball.time - recent < cooldown) {
      return null;
    }
    if (_above case final origin? when ball.time - origin.time > maxFlight) {
      _above = null;
      _crossing = null;
    }

    final inCorridor = ball.x >= left - _width && ball.x <= right + _width;
    if (!inCorridor) {
      _clearEvidence();
      return null;
    }
    if (ball.y < rimY - _clear) {
      _above = ball;
      _crossing = null;
      return null;
    }
    if (_above == null || previous == null) return null;
    if (ball.y + .006 < previous.y) {
      _clearEvidence();
      return null;
    }
    if (previous.y < rimY && ball.y >= rimY) {
      final crossingX =
          previous.x +
          (ball.x - previous.x) * (rimY - previous.y) / (ball.y - previous.y);
      if (crossingX > left + _margin && crossingX < right - _margin) {
        _crossing = ShotOutcome.possibleMake;
      } else if (crossingX < left - _margin || crossingX > right + _margin) {
        _crossing = ShotOutcome.possibleMiss;
      } else {
        _crossing = null;
      }
      return null;
    }

    final outcome = _crossing;
    if (outcome == null || ball.y <= rimY + _clear || ball.y <= previous.y) {
      return null;
    }
    final inside = ball.x >= left && ball.x <= right;
    final outside = ball.x < left - _margin || ball.x > right + _margin;
    if ((outcome == ShotOutcome.possibleMake && !inside) ||
        (outcome == ShotOutcome.possibleMiss && !outside)) {
      _clearEvidence();
      return null;
    }
    _clearEvidence();
    _lastEvent = ball.time;
    return outcome;
  }
}

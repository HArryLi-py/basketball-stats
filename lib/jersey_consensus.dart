import 'dart:math';

class JerseyReading {
  const JerseyReading(this.number, this.x, this.y, this.height);

  final String number;
  final double x, y, height;

  static JerseyReading? parse(Object? value) {
    if (value is! Map) return null;
    final number = value['number'];
    final x = value['x'];
    final y = value['y'];
    final height = value['height'];
    if (number is! String ||
        !RegExp(r'^[0-9]{1,2}$').hasMatch(number) ||
        x is! num ||
        y is! num ||
        height is! num ||
        !(x >= 0 && x <= 1 && y >= 0 && y <= 1 && height > 0 && height <= 1)) {
      return null;
    }
    return JerseyReading(number, x.toDouble(), y.toDouble(), height.toDouble());
  }
}

class _Sight {
  _Sight(this.reading, this.time, this.hits);
  final JerseyReading reading;
  final int time;
  final int hits;
}

/// Uses separate timestamps and nearby torso positions as supporting evidence.
/// This produces visible-number hints, not a persistent player identity.
class JerseyConsensus {
  static const maxGapMs = 1850;
  List<_Sight> _previous = [];
  final _confirmedAt = <String, int>{};
  int? _lastFrameMs;

  void reset() {
    _previous = [];
    _confirmedAt.clear();
    _lastFrameMs = null;
  }

  List<String> observe(int timeMs, Iterable<JerseyReading> readings) {
    final previousTime = _lastFrameMs;
    if (previousTime != null && timeMs <= previousTime) return const [];
    _lastFrameMs = timeMs;
    final available = _previous
        .where((s) => timeMs - s.time <= maxGapMs)
        .toList();
    final next = <_Sight>[];
    final observed = <String>{};
    for (final reading in readings) {
      _Sight? best;
      double bestDistance = double.infinity;
      for (final sight in available) {
        if (sight.reading.number != reading.number) continue;
        final dx = reading.x - sight.reading.x;
        final dy = reading.y - sight.reading.y;
        final distance = sqrt(dx * dx + dy * dy);
        final tolerance = (max(reading.height, sight.reading.height) * .45)
            .clamp(.06, .16);
        if (distance <= tolerance && distance < bestDistance) {
          best = sight;
          bestDistance = distance;
        }
      }
      if (best != null) available.remove(best);
      final hits = (best?.hits ?? 0) + 1;
      next.add(_Sight(reading, timeMs, hits));
      if (hits >= 2) {
        observed.add(reading.number);
        _confirmedAt[reading.number] = timeMs;
      }
    }
    // Allow one missed OCR observation without carrying it across a long gap.
    _previous = [...next, ...available.where((s) => timeMs - s.time < 1000)];
    return observed.toList()..sort();
  }

  List<String> near(int timeMs, {int horizonMs = 1800}) =>
      _confirmedAt.entries
          .where((e) => e.value <= timeMs && timeMs - e.value <= horizonMs)
          .map((e) => e.key)
          .toList()
        ..sort();
}

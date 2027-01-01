import 'dart:typed_data';

/// Fixed view only. The patch spans four rim widths with the rim at (48,48).
/// Returns a moving region, not a semantic ball detection. This is kept
/// separate from the neural detector, including in the UI and event logs.
class RimMotion {
  static const side = 96, rimPixels = 24, _stride = side + 1;
  final _background = Int32List(side * side);
  final _sum = Int32List(_stride * _stride);
  Duration? _last;
  int unstableFrames = 0;
  bool unstable = false;

  int _area(int x, int y, int size) {
    final i = y * _stride + x, offset = size * _stride;
    return _sum[i + size + offset] -
        _sum[i + size] -
        _sum[i + offset] +
        _sum[i];
  }

  ({double x, double y})? locate(Uint8List frame, Duration time) {
    final last = _last;
    unstable = false;
    if (frame.length != side * side || (last != null && time <= last)) {
      return null;
    }
    _last = time;
    if (last == null || (time - last).inMilliseconds > 400) {
      _background.setAll(0, frame);
      return null;
    }
    // A clipped background update avoids copying the passing ball into the
    // reference image. The summed-area table gives constant-time window sums.
    final rate = ((time - last).inMilliseconds * .06).round().clamp(1, 12);
    for (var y = 0; y < side; y++) {
      var count = 0;
      var p = (y + 1) * _stride + 1;
      for (var x = 0; x < side; x++, p++) {
        final i = y * side + x;
        final delta = frame[i] - _background[i];
        _background[i] += delta.clamp(-rate, rate);
        if (delta.abs() > 34) count++;
        _sum[p] = _sum[p - _stride] + count;
      }
    }
    final changed = _sum.last;
    // Widespread differences are typical of a moving camera, exposure change
    // or an obstruction. Invalidate the track, even on a single bad frame.
    if (changed > 440) {
      unstable = true;
      unstableFrames++;
      return null;
    }
    // A ball is about half the diameter of the rim. Look for one dense,
    // isolated 12x12 patch, rejecting long silhouettes and competing blobs.
    if (changed < 75) return null;
    const window = rimPixels ~/ 2;
    int best = 0, bx = 0, by = 0;
    for (int y = 0; y <= side - window; y++) {
      for (int x = 0; x <= side - window; x++) {
        final n = _area(x, y, window);
        if (n > best) {
          best = n;
          bx = x;
          by = y;
        }
      }
    }
    if (best < 75 || best * 4 < changed) return null;
    for (int y = 0; y <= side - window; y += 2) {
      for (int x = 0; x <= side - window; x += 2) {
        if ((x - bx).abs() < window && (y - by).abs() < window) continue;
        if (_area(x, y, window) >= best * .78) return null;
      }
    }
    return (x: (bx + window / 2) / side, y: (by + window / 2) / side);
  }
}

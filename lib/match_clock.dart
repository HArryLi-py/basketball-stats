class MatchClock {
  MatchClock({this.minutes = 10, int? remainingMs, this.deadlineMs})
    : remainingMs = remainingMs ?? minutes * 60000;

  final int minutes;
  final int remainingMs;
  final int? deadlineMs;

  int remainingAt(int nowMs) {
    final deadline = deadlineMs;
    return deadline == null
        ? remainingMs
        : (deadline - nowMs).clamp(0, remainingMs);
  }

  bool runningAt(int nowMs) => deadlineMs != null && remainingAt(nowMs) > 0;

  MatchClock toggleAt(int nowMs) {
    final remaining = remainingAt(nowMs);
    if (remaining == 0) return this;
    return MatchClock(
      minutes: minutes,
      remainingMs: remaining,
      deadlineMs: runningAt(nowMs) ? null : nowMs + remaining,
    );
  }

  Map<String, dynamic> toJson() => {
    'minutes': minutes,
    'remainingMs': remainingMs,
    'deadlineMs': deadlineMs,
  };

  factory MatchClock.fromJson(Object? saved) {
    if (saved is! Map) return MatchClock();
    final minutes = (saved['minutes'] as int? ?? 10).clamp(1, 60);
    return MatchClock(
      minutes: minutes,
      remainingMs: (saved['remainingMs'] as int? ?? minutes * 60000).clamp(
        0,
        minutes * 60000,
      ),
      deadlineMs: saved['deadlineMs'] as int?,
    );
  }
}

String formatClock(int milliseconds) {
  final seconds = (milliseconds + 999) ~/ 1000;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

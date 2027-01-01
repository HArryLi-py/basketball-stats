import 'shot_tracker.dart';

class VideoFinding {
  const VideoFinding({
    required this.clipId,
    required this.clipName,
    required this.timeMs,
    required this.numbers,
    this.outcome,
    this.motion = false,
  });

  final String clipId, clipName;
  final int timeMs;
  final List<String> numbers;
  final ShotOutcome? outcome;
  final bool motion;

  String get id =>
      'video:$clipId:$timeMs:${outcome == null ? 'review' : 'shot'}';
  String get label =>
      '${motion ? "运动辅助 · " : ""}${switch (outcome) {
        ShotOutcome.possibleMake => '疑似进球',
        ShotOutcome.possibleMiss => '疑似未中',
        null => '录像事件待核对',
      }}';
}

String videoTime(int ms) {
  final totalSeconds = ms ~/ 1000;
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds.${(ms % 1000) ~/ 100}';
}

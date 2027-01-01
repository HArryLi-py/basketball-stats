import 'shot_tracker.dart';

class ShotNotice {
  const ShotNotice({
    required this.id,
    required this.basket,
    required this.outcome,
    required this.capturedAt,
    this.motion = false,
    this.visibleNumbers = const [],
  });

  final String id;
  final String basket;
  final ShotOutcome? outcome;
  final DateTime capturedAt;
  final bool motion;
  final List<String> visibleNumbers;

  String get message => outcome == null
      ? '$basket · 人工标记待复核'
      : '$basket · ${motion ? "运动辅助 · " : ""}${outcome == ShotOutcome.possibleMake ? '疑似进球' : '疑似未中'}';

  Map<String, Object> toJson() => {
    'id': id,
    'basket': basket,
    'outcome': outcome?.name ?? 'marker',
    'capturedAt': capturedAt.toUtc().toIso8601String(),
    if (motion) 'motion': true,
    if (visibleNumbers.isNotEmpty) 'visibleNumbers': visibleNumbers,
  };

  static ShotNotice? fromJson(Object? data) {
    if (data is! Map) return null;
    final id = data['id'];
    final basket = data['basket'];
    final time = data['capturedAt'];
    final outcome = switch (data['outcome']) {
      'possibleMake' => ShotOutcome.possibleMake,
      'possibleMiss' => ShotOutcome.possibleMiss,
      _ => null,
    };
    if (id is! String ||
        id.isEmpty ||
        id.length > 80 ||
        (basket != '篮筐 A' && basket != '篮筐 B') ||
        time is! String ||
        outcome == null && data['outcome'] != 'marker') {
      return null;
    }
    final numbers = data['visibleNumbers'];
    if (numbers != null &&
        (numbers is! List ||
            numbers.length > 10 ||
            numbers.any(
              (n) => n is! String || !RegExp(r'^[0-9]{1,2}$').hasMatch(n),
            ))) {
      return null;
    }
    final capturedAt = DateTime.tryParse(time);
    if (capturedAt == null) return null;
    return ShotNotice(
      id: id,
      basket: basket as String,
      outcome: outcome,
      capturedAt: capturedAt,
      motion: outcome != null && data['motion'] == true,
      visibleNumbers: numbers == null
          ? const []
          : List<String>.from(numbers as List),
    );
  }
}

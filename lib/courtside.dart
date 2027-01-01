import 'match_clock.dart';

typedef Event = Map<String, dynamic>;

const unassigned = '球队（待补球员）';
const foulActions = ['犯规', '投篮犯规', '进攻犯规', '技术犯规', '违体犯规', '取消资格犯规'];
const violations = [
  '携带球',
  '拖延比赛',
  '走步',
  '二次运球',
  '回场',
  '持球出界',
  '三秒违例',
  '五秒违例',
  '八秒违例',
  '进攻超时',
  '脚踢球',
  '干扰球',
  '罚球违例',
];
final actionPoints = <String, int>{
  '两分命中': 2,
  '三分命中': 3,
  '罚球命中': 1,
  '两分未中': 0,
  '三分未中': 0,
  '罚球未中': 0,
  '篮板': 0,
  '助攻': 0,
  '犯规': 0,
  '抢断': 0,
  '盖帽': 0,
  '失误': 0,
  '前场篮板': 0,
  '后场篮板': 0,
  '被犯规': 0,
  for (final a in foulActions) a: 0,
  for (final a in violations) a: 0,
  '争球': 0,
  '受伤': 0,
  '伤退': 0,
  '裁判复核': 0,
  '场地中断': 0,
  '其他备注': 0,
};
const quickActions = [
  '两分命中',
  '三分命中',
  '罚球命中',
  '两分未中',
  '三分未中',
  '罚球未中',
  '篮板',
  '助攻',
  '犯规',
  '抢断',
  '盖帽',
  '失误',
];

class Box {
  final counts = <String, int>{};
  int points = 0;
  Box(Iterable<Event> events) {
    for (final e in events) {
      final key = e['action'] as String;
      counts[key] = count(key) + 1;
      points += e['points'] as int;
    }
  }
  int count(String key) => counts[key] ?? 0;
  int get fouls => foulActions.fold(0, (n, a) => n + count(a));
  int get rebounds => count('篮板') + count('前场篮板') + count('后场篮板');
  int get turnovers =>
      count('失误') +
      count('进攻犯规') +
      [
        '携带球',
        '拖延比赛',
        '走步',
        '二次运球',
        '回场',
        '持球出界',
        '三秒违例',
        '五秒违例',
        '八秒违例',
        '进攻超时',
      ].fold<int>(0, (n, a) => n + count(a));
  bool disqualified(int limit) =>
      fouls >= limit ||
      count('取消资格犯规') > 0 ||
      count('技术犯规') + count('违体犯规') >= 2;
  String shots(String type) {
    final made = count('$type命中'), total = made + count('$type未中');
    return '$type $made/$total${total > 0 ? ' ${(100 * made / total).round()}%' : ''}';
  }
}

// All times are milliseconds. The possession and player clocks advance only
// by time actually used on the game clock, even when the UI is suspended.
class Court {
  bool school = false, checkedIn = false, between = false;
  factory Court.league() => Court()
    ..school = true
    ..timeoutLimit = 1
    ..overtime = 3;
  MatchClock game = MatchClock();
  int periods = 4,
      regulation = 10,
      overtime = 5,
      timeoutSec = 60,
      intervalSec = 120;
  int foulLimit = 5, teamLimit = 5, timeoutLimit = 5, lineupSize = 5;
  int shotSec = 24, shortSec = 14;
  bool shotEnabled = false, sound = true, awake = true, swapped = false;
  int? possession, arrow;
  int shotBase = 24000, playedBase = 0;
  int? breakEnd;
  String? breakLabel;
  String title = '';
  String id = DateTime.now().microsecondsSinceEpoch.toString();

  String label(int p) => p > periods ? '加时 ${p - periods}' : '第 $p 节';
  int minutesFor(int p) => p <= periods
      ? regulation
      : school && p > periods + 1
      ? 2
      : overtime;
  int elapsed(int now) => game.remainingMs - game.remainingAt(now);
  int played(int now) => playedBase + elapsed(now);
  int shot(int now) => (shotBase - elapsed(now)).clamp(0, 60000);
  int rest(int now) => ((breakEnd ?? 0) - now).clamp(0, 3600000);
  bool showShot(int now) => shotEnabled && shot(now) < game.remainingAt(now);
  void settle(int now) {
    final left = game.remainingAt(now);
    shotBase = shot(now);
    playedBase = played(now);
    game = MatchClock(minutes: game.minutes, remainingMs: left);
  }

  void toggle(int now) {
    if (game.runningAt(now)) {
      settle(now);
      return;
    }
    if (game.remainingAt(now) == 0 || breakEnd != null) return;
    game = game.toggleAt(now);
  }

  void resetShot(int seconds, int now) {
    final running = game.runningAt(now);
    settle(now);
    shotBase = seconds * 1000;
    if (running) toggle(now);
  }

  void startBreak(String label, int seconds, int now) {
    settle(now);
    breakEnd = now + seconds * 1000;
    breakLabel = label;
  }

  void endBreak() {
    breakEnd = null;
    breakLabel = null;
  }

  void setTime(int p, int ms, int now) {
    settle(now);
    final m = minutesFor(p);
    game = MatchClock(minutes: m, remainingMs: ms.clamp(0, m * 60000));
  }

  void next(int p, int now) {
    if (school && (p == 2 || p == 4)) swapped = !swapped;
    between = false;
    endBreak();
    settle(now);
    game = MatchClock(minutes: minutesFor(p));
    shotBase = shotSec * 1000;
    possession = null;
  }

  Event toJson() => {
    'school': school,
    'checkedIn': checkedIn,
    'between': between,
    'id': id,
    'title': title,
    'periods': periods,
    'regulation': regulation,
    'overtime': overtime,
    'timeoutSec': timeoutSec,
    'intervalSec': intervalSec,
    'timeoutLimit': timeoutLimit,
    'foulLimit': foulLimit,
    'teamLimit': teamLimit,
    'lineupSize': lineupSize,
    'shotSec': shotSec,
    'shortSec': shortSec,
    'shotEnabled': shotEnabled,
    'sound': sound,
    'awake': awake,
    'swapped': swapped,
    'possession': possession,
    'arrow': arrow,
    'shotBase': shotBase,
    'playedBase': playedBase,
    'breakEnd': breakEnd,
    'breakLabel': breakLabel,
  };
  Court();
  factory Court.fromMatch(Event data) {
    final r = Court()..game = MatchClock.fromJson(data['clock']);
    final d = data['court'] as Map? ?? {};
    int num(String k, int fallback, [int max = 60]) =>
        ((d[k] as int?) ?? fallback).clamp(1, max);
    return r
      ..school = d['school'] == true
      ..checkedIn = d['checkedIn'] == true
      ..between = d['between'] == true
      ..id = d['id'] ?? r.id
      ..title = d['title'] ?? ''
      ..periods = num('periods', 4, 12)
      ..regulation = num('regulation', r.game.minutes)
      ..overtime = num('overtime', 5)
      ..timeoutSec = num('timeoutSec', 60, 600)
      ..intervalSec = num('intervalSec', 120, 3600)
      ..timeoutLimit = num('timeoutLimit', 5, 20)
      ..foulLimit = num('foulLimit', 5, 20)
      ..teamLimit = num('teamLimit', 5, 20)
      ..lineupSize = num('lineupSize', 5, 10)
      ..shotSec = num('shotSec', 24)
      ..shortSec = num('shortSec', 14)
      ..shotEnabled = d['shotEnabled'] ?? false
      ..sound = d['sound'] ?? true
      ..awake = d['awake'] ?? true
      ..swapped = d['swapped'] ?? false
      ..possession = d['possession']
      ..arrow = d['arrow']
      ..shotBase = d['shotBase'] ?? 24000
      ..playedBase = d['playedBase'] ?? 0
      ..breakEnd = d['breakEnd']
      ..breakLabel = d['breakLabel'];
  }
  Court fresh() => Court.fromMatch({'court': toJson()})
    ..game = MatchClock(minutes: regulation)
    ..id = DateTime.now().microsecondsSinceEpoch.toString()
    ..title = ''
    ..checkedIn = false
    ..between = false
    ..swapped = false
    ..possession = null
    ..arrow = null
    ..playedBase = 0
    ..shotBase = shotSec * 1000
    ..endBreak();
}

// A lineup change is a complete snapshot. This also lets undo and deletion
// reconstruct playing time without attempting to reverse every substitution.
List<String> lineup(Iterable<Event> events, int team) {
  final e = events
      .where((e) => e['team'] == team && e['lineup'] is List)
      .lastOrNull;
  return List<String>.from(e?['lineup'] ?? []);
}

Map<String, int> minutesPlayed(Iterable<Event> events, int team, int elapsed) {
  final totals = <String, int>{};
  var start = 0;
  List<String> on = [];
  void credit(int at) {
    for (final name in on) {
      totals[name] = (totals[name] ?? 0) + (at - start);
    }
    start = at;
  }

  for (final e in events) {
    if (e['team'] != team || e['lineup'] is! List) continue;
    credit((e['playedMs'] as int).clamp(start, elapsed));
    on = List<String>.from(e['lineup']);
  }
  credit(elapsed);
  return totals;
}

String playingTime(int ms) => formatClock(ms ~/ 1000 * 1000);
int? parseTime(String text) {
  final match = RegExp(r'^(\d{1,2})[:：]([0-5]\d)$').firstMatch(text.trim());
  if (match == null) return null;
  return (int.parse(match[1]!) * 60 + int.parse(match[2]!)) * 1000;
}

bool possibleDuplicate(Event item, Iterable<Event> events) {
  final at = DateTime.tryParse(item['time'] ?? '');
  if (at == null || item['source'] == 'video') return false;
  return events.any((e) {
    final when = DateTime.tryParse(e['time'] ?? '');
    return when != null &&
        e['period'] == item['period'] &&
        (e['points'] ?? 0) > 0 &&
        when.difference(at).inMilliseconds.abs() < 4500;
  });
}

// League quotas are derived from the event log, including after corrections.
abstract final class School {
  static int phase(int p) => p <= 2
      ? 1
      : p <= 4
      ? 3
      : p;
  static String phaseName(int p) => p <= 2
      ? '上半场'
      : p <= 4
      ? '下半场'
      : '本次加时';
  static int used(Iterable<Event> events, int team, int p) => events
      .where(
        (e) =>
            e['team'] == team &&
            e['action'] == '球队暂停' &&
            e['period'] >= phase(p) &&
            e['period'] <= p,
      )
      .length;
  static int restSeconds(int p) => p == 2
      ? 480
      : p >= 5
      ? 60
      : 120;
  static bool finalScore(int p, int remaining, int a, int b) =>
      p >= 4 && remaining == 0 && a != b;
  static bool excluded(Box b) => b.fouls >= 5 || b.count('取消资格犯规') > 0;
  static const shots = ['两分未中', '三分未中', '进球有效'];
  // Only display a suggestion for the latest foul and contiguous free throws.
  static ({int team, int left})? pendingThrows(List<Event> events, int period) {
    int attempts = 0;
    int? shooter;
    for (final e in events.reversed) {
      if (e['period'] != period) break;
      final a = e['action'];
      if (['换人', '场地中断', '球队暂停', '其他备注'].contains(a)) continue;
      if (a == '罚球命中' || a == '罚球未中') {
        shooter ??= e['team'];
        if (shooter != e['team']) break;
        attempts++;
        continue;
      }
      if (!foulActions.contains(a)) break;
      final other = 1 - (e['team'] as int);
      if (shooter != null && shooter != other) break;
      final count = switch (a) {
        '投篮犯规' => switch (e['shotResult']) {
          '进球有效' => 1,
          '三分未中' => 3,
          '两分未中' => 2,
          _ => 0,
        },
        '犯规' =>
          Box(
                    events.where(
                      (r) => r['period'] == period && r['team'] == e['team'],
                    ),
                  ).fouls >=
                  5
              ? 2
              : 0,
        _ => 0,
      };
      if (count > attempts) return (team: other, left: count - attempts);
      break;
    }
    return null;
  }

  static String penalty(String foul, int teamFouls, String shot) =>
      switch (foul) {
        '进攻犯规' => '对方掷球，不执行队犯罚球',
        '投篮犯规' => switch (shot) {
          '进球有效' => '进球有效，核对得分后加罚 1 球',
          '三分未中' => '罚 3 球',
          '两分未中' => '罚 2 球',
          _ => '请确认投篮结果',
        },
        '技术犯规' => '通常罚 1 球，球权由主裁判定',
        '违体犯规' => '罚球并给球权，罚球数由主裁判定',
        '取消资格犯规' => '立即离场，报告老师及组委会',
        _ => teamFouls >= 5 ? '罚 2 球' : '对方掷球',
      };
}

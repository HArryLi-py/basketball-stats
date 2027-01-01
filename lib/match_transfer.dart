import 'dart:convert';

import 'courtside.dart';

/// A portable, paused snapshot. Never transfer a live LAN session or history.
String makeTransfer(Event current, int now) {
  final c = Court.fromMatch(current)
    ..settle(now)
    ..endBreak();
  return jsonEncode(
    {
        ...current,
        'schema': 'class-match/1',
        'clock': c.game.toJson(),
        'court': c.toJson(),
        'savedAt': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String(),
      }
      ..remove('history')
      ..remove('league'),
  );
}

Event parseTransfer(String raw) {
  void check(bool ok) {
    if (!ok) throw const FormatException('比赛数据格式错误');
  }

  try {
    check(raw.length <= 900000);
    final d = jsonDecode(raw) as Event;
    d.remove('league');
    check(d['schema'] == 'class-match/1');
    final teams = List<String>.from(d['teams']);
    final players = (d['players'] as List)
        .map((r) => List<String>.from(r))
        .toList();
    check(
      teams.length == 2 &&
          players.length == 2 &&
          teams.every((s) => s.trim().isNotEmpty),
    );
    for (final side in players) {
      check(
        side.length <= 100 &&
            side.toSet().length == side.length &&
            !side.contains(unassigned) &&
            side.every((n) => n.trim().isNotEmpty),
      );
    }
    final p = d['period'] as int;
    check(p >= 1 && p <= 100);
    check(
      d['clock'] is Map &&
          d['clock']['minutes'] is int &&
          d['clock']['remainingMs'] is int &&
          d['court'] is Map,
    );
    final c = Court.fromMatch(d);
    check(
      c.game.minutes == d['clock']['minutes'] &&
          c.game.remainingMs == d['clock']['remainingMs'],
    );
    check(
      c.game.deadlineMs == null &&
          c.breakEnd == null &&
          c.playedBase >= 0 &&
          c.shotBase >= 0 &&
          c.shotBase <= 60000,
    );
    check(
      [0, 1, null].contains(c.arrow) && [0, 1, null].contains(c.possession),
    );
    final ids = Set<String>.from(d['receivedShotIds']);
    final rows = List<Event>.from(d['events']);
    final pending = List<Event>.from(d['candidates']);
    final ignored = List<Event>.from(d['ignored'] ?? []);
    for (final r in [...rows, ...pending, ...ignored]) {
      check(r['period'] is int && r['period'] >= 1 && r['period'] <= p);
      for (final field in [
        'player',
        'action',
        'time',
        'source',
        'note',
        'clipName',
        'id',
        'candidateId',
        'message',
        'basket',
      ]) {
        check(r[field] == null || r[field] is String);
      }
      for (final field in [
        'videoTimeMs',
        'clockMs',
        'shotMs',
        'playedMs',
        'breakEnd',
      ]) {
        check(r[field] == null || r[field] is int && r[field] >= 0);
      }
      if (r['visibleNumbers'] != null) List<String>.from(r['visibleNumbers']);
    }
    for (final r in rows) {
      final t = r['team'] as int;
      check(t == 0 || t == 1);
      check(r['player'] == unassigned || players[t].contains(r['player']));
      final a = r['action'] as String;
      check(actionPoints.containsKey(a) || ['阵容', '换人', '球队暂停'].contains(a));
      check(r['points'] is int && r['points'] == (actionPoints[a] ?? 0));
      if (r['lineup'] != null) {
        final on = List<String>.from(r['lineup']);
        check(
          on.length <= 10 &&
              on.toSet().length == on.length &&
              on.every(players[t].contains),
        );
        check(r['playedMs'] is int && r['playedMs'] <= c.playedBase);
      }
    }
    for (final r in [...pending, ...ignored]) {
      check(
        r['message'] is String &&
            r['time'] is String &&
            r['time'].length >= 19 &&
            DateTime.tryParse(r['time']) != null,
      );
      check(
        r['suggestedTeam'] == null ||
            r['suggestedTeam'] is int && [0, 1].contains(r['suggestedTeam']),
      );
    }
    c.id = DateTime.now().microsecondsSinceEpoch.toString();
    return {
      'teams': teams,
      'players': players,
      'events': rows,
      'period': p,
      'candidates': pending,
      'ignored': ignored,
      'receivedShotIds': ids.toList(),
      'court': c.toJson(),
      'clock': c.game.toJson(),
    };
  } catch (_) {
    throw const FormatException('请粘贴完整的新版比赛备份');
  }
}

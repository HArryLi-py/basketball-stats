import 'dart:convert';
import 'dart:typed_data';

import 'video_evidence.dart';
import 'courtside.dart';
import 'match_clock.dart';

String _cell(Object? value) {
  var s = value?.toString() ?? '';
  // 防止电子表格将球队名、球员名等文本当作公式执行。
  if (value is String && RegExp(r'^[\s]*[=+\-@\t\r]').hasMatch(s)) s = "'$s";
  return '"${s.replaceAll('"', '""')}"';
}

Uint8List _encode(List<List<Object?>> rows) => Uint8List.fromList([
  0xef,
  0xbb,
  0xbf,
  ...utf8.encode('${rows.map((r) => r.map(_cell).join(',')).join('\r\n')}\r\n'),
]);

Uint8List playerSummaryCsv(
  List<String> teams,
  List<List<String>> players,
  List<Map<String, dynamic>> events, {
  int elapsed = 0,
}) {
  final rows = <List<Object?>>[
    [
      '球队',
      '球员',
      '得分',
      '两分命中',
      '两分出手',
      '三分命中',
      '三分出手',
      '罚球命中',
      '罚球出手',
      '篮板',
      '助攻',
      '抢断',
      '失误',
      '犯规',
      '盖帽',
      '前场篮板',
      '后场篮板',
      '进攻犯规',
      '技术犯规',
      '违体犯规',
      '被犯规',
      '上场时间',
    ],
  ];
  for (var t = 0; t < teams.length; t++) {
    final minutes = minutesPlayed(events, t, elapsed);
    for (final player in [
      ...players[t],
      if (events.any(
        (e) =>
            e['team'] == t &&
            e['player'] == unassigned &&
            actionPoints.containsKey(e['action']),
      ))
        unassigned,
    ]) {
      final es = events
          .where((e) => e['team'] == t && e['player'] == player)
          .toList();
      final box = Box(es);
      int count(String action) => es.where((e) => e['action'] == action).length;
      int points = es.fold(
        0,
        (n, e) => n + ((e['points'] as num?)?.toInt() ?? 0),
      );
      rows.add([
        teams[t],
        player,
        points,
        count('两分命中'),
        count('两分命中') + count('两分未中'),
        count('三分命中'),
        count('三分命中') + count('三分未中'),
        count('罚球命中'),
        count('罚球命中') + count('罚球未中'),
        box.rebounds,
        count('助攻'),
        count('抢断'),
        box.turnovers,
        box.fouls,
        count('盖帽'),
        count('前场篮板'),
        count('后场篮板'),
        count('进攻犯规'),
        count('技术犯规'),
        count('违体犯规'),
        count('被犯规'),
        minutes.containsKey(player) ? playingTime(minutes[player]!) : null,
      ]);
    }
  }
  return _encode(rows);
}

Uint8List eventCsv(List<String> teams, List<Map<String, dynamic>> events) {
  final rows = <List<Object?>>[
    [
      '序号',
      '时间',
      '节次',
      '球队',
      '球员',
      '事件',
      '得分',
      '来源',
      '录像文件',
      '录像时间点',
      '可见球衣号',
      '比赛剩余',
      '进攻剩余秒',
      '备注',
      '已更正',
      '机位',
      '场上阵容',
    ],
  ];
  for (var i = 0; i < events.length; i++) {
    final e = events[i];
    final t = e['team'];
    final name = t is int && t >= 0 && t < teams.length ? teams[t] : '未知球队';
    const sources = {
      'manual': '手动',
      'voice': '语音',
      'remote': '机位候选',
      'marker': '机位人工标记',
      'camera': '机位 AI · 人工确认',
      'video': '录像复核',
    };
    rows.add([
      i + 1,
      e['time'],
      e['period'],
      name,
      e['player'],
      e['action'],
      e['points'],
      e['motion'] == true
          ? (e['source'] == 'video' ? '录像运动辅助 · 人工确认' : '机位运动辅助 · 人工确认')
          : sources[e['source']] ?? e['source'],
      e['clipName'],
      e['videoTimeMs'] is int ? videoTime(e['videoTimeMs'] as int) : null,
      (e['visibleNumbers'] as List?)?.join('、'),
      if (e['clockMs'] is int) formatClock(e['clockMs']) else null,
      if (e['shotMs'] is int) (e['shotMs'] + 999) ~/ 1000 else null,
      e['note'],
      e['edited'] == true ? '是' : '',
      e['basket'],
      (e['lineup'] as List?)?.join('、'),
    ]);
  }
  return _encode(rows);
}

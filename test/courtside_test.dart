import 'dart:convert';

import 'package:basketball_stats/courtside.dart';
import 'package:basketball_stats/scoreboard.dart';
import 'package:basketball_stats/csv_export.dart';
import 'package:basketball_stats/voice_command.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('双表同步、暂停、重启、后台归零和加时', () {
    final c = Court()
      ..shotEnabled = true
      ..toggle(100);
    c.resetShot(14, 5100);
    expect(c.game.remainingAt(6100), 594000);
    expect(c.shot(6100), 13000);
    c.startBreak('主队暂停', 60, 10100);
    expect(c.game.runningAt(11100), isFalse);
    expect(c.shot(11100), 9000);
    final d = Court.fromMatch(
      jsonDecode(jsonEncode({'clock': c.game.toJson(), 'court': c.toJson()})),
    );
    expect(d.rest(60100), 10000);
    d.toggle(65100);
    expect(d.game.runningAt(65101), isFalse);
    expect(d.rest(80100), 0);
    d
      ..endBreak()
      ..toggle(80100);
    expect(d.shot(90100), 0);
    expect(d.game.remainingAt(90100), 580000);
    d
      ..resetShot(24, 90100)
      ..settle(92100)
      ..setTime(1, 12000, 92100);
    expect(d.showShot(92100), isFalse);
    d.toggle(92100);
    expect(d.played(112100), 34000);
    expect(d.game.remainingAt(112100), 0);
    d.next(5, 112100);
    expect(d.label(5), '加时 1');
    expect(d.game.remainingAt(112101), 300000);
    expect(d.shot(112101), 24000);
    expect(d.played(112101), 34000);
    expect(d.fresh().played(112101), 0);
    expect(d.fresh().game.minutes, 10);
    expect(parseTime('00:59'), 59000);
    expect(parseTime('00:60'), isNull);
  });
  test('换人统计只用实际比赛时长，删除和改名后重算', () {
    final events = <Event>[
      {
        'team': 0,
        'lineup': ['1', '2'],
        'playedMs': 0,
      },
      {
        'team': 1,
        'lineup': ['1'],
        'playedMs': 1500,
      },
      {
        'team': 0,
        'lineup': ['2', '3'],
        'playedMs': 5000,
      },
    ];
    expect(minutesPlayed(events, 0, 9000), {'1': 5000, '2': 9000, '3': 4000});
    expect(minutesPlayed(events, 1, 9000), {'1': 7500});
    events.removeLast();
    expect(lineup(events, 0), ['1', '2']);
    expect(minutesPlayed(events, 0, 9000)['1'], 9000);
  });
  test('未分配得分不丢，犯规及篮板分类在记分牌与导出一致', () {
    const teams = ['A', 'B'];
    final e = <Event>[
      for (final a in [
        '前场篮板',
        '后场篮板',
        '篮板',
        '盖帽',
        '技术犯规',
        '违体犯规',
        '走步',
        '进攻犯规',
        '球队暂停',
        '两分命中',
      ])
        {
          'team': 0,
          'period': 1,
          'player': '7',
          'action': a,
          'points': actionPoints[a] ?? 0,
        },
      {
        'team': 0,
        'period': 2,
        'player': unassigned,
        'action': '三分命中',
        'points': 3,
      },
    ];
    final b = Box(e);
    expect(b.fouls, 3);
    expect(b.disqualified(5), isTrue);
    expect(b.turnovers, 2);
    expect(b.rebounds, 3);
    final board = boardSnapshot(Court(), 2, teams, e, 0);
    expect(board['scores'], [5, 0]);
    expect(board['timeouts'], [1, 0]);
    expect(board['fouls'], [0, 0]);
    expect(board.containsKey('players'), isFalse);
    final csv = utf8.decode(
      playerSummaryCsv(teams, [
        ['7'],
        [],
      ], e),
    );
    expect(csv, contains('"$unassigned","3"'));
    expect(csv, contains('"3","0","0","2","3","1","1","1"'));
  });
  test('语音区分特殊犯规、盖帽、前后板和计时，拒绝歧义', () {
    expect(parseVoiceCommand('主队七号进攻犯规'), '进攻犯规');
    expect(parseVoiceCommand('给他记一个技术犯规'), '技术犯规');
    expect(parseVoiceCommand('三号进攻篮板'), '前场篮板');
    expect(parseVoiceCommand('三号没有盖帽'), isNull);
    expect(parseVoiceCommand('三号盖帽和抢断'), isNull);
    expect(
      resolveVoiceEntry(
        '盖帽',
        ['A', 'B'],
        [
          ['1'],
          [],
        ],
        selectedTeam: 0,
        selectedPlayer: '1',
      )?.action,
      '盖帽',
    );
    expect(voiceControl('主队请求暂停。'), '主队暂停');
    expect(voiceControl('不要停表'), isNull);
  });
  test('同一节临近进球弹出复核，录像时间不与现场混用', () {
    final item = {'period': 1, 'time': '2026-01-01T00:00:03'};
    final e = <Event>[
      {'period': 1, 'points': 2, 'time': '2026-01-01T00:00:00'},
    ];
    expect(possibleDuplicate(item, e), isTrue);
    expect(possibleDuplicate({...item, 'source': 'video'}, e), isFalse);
    expect(possibleDuplicate({...item, 'period': 2}, e), isFalse);
  });
}

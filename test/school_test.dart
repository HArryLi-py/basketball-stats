import 'dart:convert';
import 'dart:io';

import 'package:basketball_stats/courtside.dart';
import 'package:basketball_stats/league.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'console_test.dart' show open, read, tap;

Event sample({int p = 1, int left = 600000, bool started = true}) {
  final c = Court.league()..checkedIn = started;
  c.setTime(p, left, 0);
  final roster = [for (int i = 1; i <= 6; i++) '$i 号'];
  return {
    'teams': ['A 联队', 'D 联队'],
    'players': [roster, roster],
    'period': p,
    'court': c.toJson(),
    'clock': c.game.toJson(),
    'events': <Event>[
      for (int t = 0; t < 2; t++)
        {
          'team': t,
          'player': unassigned,
          'action': '阵容',
          'playedMs': 0,
          'lineup': roster.take(5).toList(),
          'period': 1,
          'points': 0,
        },
    ],
  };
}

void main() {
  test('四节至第二次加时，连续计时与暂停、换边、恢复、球队汇总', () {
    var c = Court.league()..checkedIn = true;
    final g = sample();
    final rows = g['events'] as List<Event>;
    int now = 0;
    for (int p = 1; p <= 6; p++) {
      expect(c.game.minutes, [10, 10, 10, 10, 3, 2][p - 1]);
      expect(c.swapped, [false, true, true, false, false, false][p - 1]);
      expect(c.shotEnabled, false);
      final log = rows;
      expect(School.used(log, 0, p), [0, 1, 0, 1, 0, 0][p - 1]);
      c.toggle(now);
      now += 3000;
      if (School.used(log, 0, p) == 0) {
        c.startBreak('暂停', 60, now);
        log.add({
          'team': 0,
          'period': p,
          'action': '球队暂停',
          'points': 0,
          'player': unassigned,
        });
        final left = c.game.remainingAt(now);
        now += 60000;
        expect(c.game.remainingAt(now), left);
        expect(c.rest(now), 0);
        c.endBreak();
        c.toggle(now);
      }
      now += c.game.remainingAt(now);
      expect(c.game.remainingAt(now), 0);
      expect(School.finalScore(p, 0, 4, 4), false);
      expect(School.finalScore(p, 1000, 5, 4), false);
      if (p == 6) break;
      expect(School.restSeconds(p), [120, 480, 120, 120, 60][p - 1]);
      c.between = true;
      c.startBreak('休息', School.restSeconds(p), now);
      c = Court.fromMatch({'court': c.toJson(), 'clock': c.game.toJson()});
      expect(c.between && c.school && c.checkedIn, true);
      now += c.rest(now);
      c.next(p + 1, now);
    }
    expect(c.played(now), 2700000);
    rows.addAll([
      {
        'team': 0,
        'period': 6,
        'points': 2,
        'action': '两分命中',
        'player': unassigned,
      },
      {'team': 1, 'period': 1, 'points': 0, 'action': '犯规', 'player': '1 号'},
    ]);
    final body = leagueSnapshot({
      ...g,
      'period': 6,
      'finishedAt': 'done',
      'court': c.toJson(),
      'clock': c.game.toJson(),
      'league': {
        'teamIds': ['A', 'D'],
        'updatedMs': now,
        'fixtureId': 'G01',
        'revision': 120,
        'rosters': [
          {for (int i = 1; i <= 10; i++) '$i 号': 'A-$i'},
          {for (int i = 1; i <= 9; i++) '$i 号': 'D-$i'},
        ],
      },
    });
    expect(body['teams'][0]['timeoutsByPeriod'], [1, 0, 1, 0, 1, 1]);
    expect(body['teams'][1]['foulsByPeriod'], [1, 0, 0, 0, 0, 0]);
    expect(body['teams'][1]['players'][0]['fouls'], 1);
    expect(body['teams'][0]['unassigned']['points'], 2);
    expect(body['remainingMs'], 0);
    expect(body['status'], 'final');
    if (const bool.fromEnvironment('EXPORT_SCHOOL_TEST')) {
      File('.dart_tool/school-final.json').writeAsStringSync(jsonEncode(body));
    }
  });
  testWidgets('投篮结果需要裁判选择，三罚与撤销逐球核对', (tester) async {
    await open(tester, data: sample());
    await tap(tester, find.text('犯规').first);
    await tap(tester, find.text('1 号 · 0犯'));
    await tap(tester, find.text('投篮犯规'));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, '确认 1 号 · 第 1 犯'),
          )
          .onPressed,
      isNull,
    );
    await tap(tester, find.text('三分未中'));
    await tap(tester, find.text('确认 1 号 · 第 1 犯'));
    expect(find.text('D 联队 · 待罚 3 球'), findsOneWidget);
    await tap(tester, find.text('罚进'));
    await tap(tester, find.text('罚失'));
    expect(find.text('D 联队 · 待罚 1 球'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.undo));
    expect(find.text('D 联队 · 待罚 2 球'), findsOneWidget);
  });
  test('判罚分支', () {
    expect(School.penalty('犯规', 4, ''), contains('掷球'));
    expect(School.penalty('犯规', 5, ''), '罚 2 球');
    expect(School.penalty('进攻犯规', 6, ''), contains('不执行'));
    expect(School.penalty('投篮犯规', 6, '三分未中'), '罚 3 球');
    expect(School.penalty('投篮犯规', 6, '进球有效'), contains('加罚 1 球'));
    expect(
      School.excluded(
        Box([
          {'action': '取消资格犯规', 'points': 0},
        ]),
      ),
      isTrue,
    );
  });
  testWidgets('320 宽主裁开赛，计分不停表，批准暂停与撤销', (tester) async {
    await open(tester, data: sample(started: false), width: 320);
    await tap(tester, find.text('核对并开赛'));
    await tap(tester, find.text('确认并开表'));
    await tap(tester, find.text('+2').first);
    expect((await read())['events'].last['points'], 2);
    expect((await read())['clock']['deadlineMs'], isNotNull);
    await tap(tester, find.text('暂停 · 余 1').first);
    await tap(tester, find.text('批准并停表'));
    expect((await read())['clock']['deadlineMs'], isNull);
    expect(find.text('暂停已用'), findsOneWidget);
    await tap(tester, find.byIcon(Icons.undo));
    expect(find.text('暂停 · 余 1'), findsNWidgets(2));
  });
  testWidgets('五犯提示及换下，不能再次上场', (tester) async {
    final g = sample();
    for (int i = 0; i < 4; i++) {
      g['events'].add({
        'team': 0,
        'player': '1 号',
        'points': 0,
        'period': 1,
        'action': '犯规',
      });
    }
    await open(tester, data: g);
    await tap(tester, find.text('犯规').first);
    await tap(tester, find.text('1 号 · 4犯'));
    await tap(tester, find.textContaining('确认 1 号'));
    expect((await read())['events'].last['note'], contains('罚 2 球'));
    await tap(tester, find.textContaining('A 联队 · 1 号 立即换下'));
    await tap(tester, find.text('1 号').first);
    await tap(tester, find.text('6 号'));
    await tap(tester, find.text('确认换人'));
    expect((await read())['events'].last['lineup'], isNot(contains('1 号')));
  });
  testWidgets('第四节平分只进加时，核对后启动休息', (tester) async {
    await open(tester, data: sample(p: 4, left: 0));
    await tap(tester, find.text('节末核对'));
    expect(find.textContaining('加时 1'), findsOneWidget);
    await tap(tester, find.text('核对并休息'));
    expect((await read())['court']['between'], true);
    expect(find.text('休息中'), findsOneWidget);
  });
  testWidgets('加时终场压哨补分后确认存档', (tester) async {
    await open(tester, data: sample(p: 5, left: 0));
    await tap(tester, find.text('+3').last);
    await tap(tester, find.text('核对完赛'));
    expect(find.textContaining('胜方 · D 联队'), findsOneWidget);
    await tap(tester, find.text('确认存档'));
    expect((await read())['history'][0]['scores'], [0, 3]);
  });
}

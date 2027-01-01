import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basketball_stats/main.dart';
import 'package:basketball_stats/courtside.dart';

Future<void> open(
  WidgetTester tester, {
  Event? data,
  double width = 360,
}) async {
  tester.view.physicalSize = Size(width, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({
    if (data != null) 'game': jsonEncode(data),
  });
  await tester.pumpWidget(const App());
  await tester.pumpAndSettle();
}

Future<Event> read() async =>
    jsonDecode((await SharedPreferences.getInstance()).getString('game')!);
Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Event fixture() => {
  'teams': ['一班', '二班'],
  'players': [
    ['7 小明', '8 大伟'],
    ['3 小红'],
  ],
  'period': 1,
  'events': [],
  'court': <String, dynamic>{'shotEnabled': true},
};
void main() {
  testWidgets('320 宽的记分区保留键位顺序和触控面积', (tester) async {
    await open(tester, data: fixture(), width: 320);
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    final keys = [
      for (final name in quickActions)
        find.widgetWithText(FilledButton, name),
    ];
    for (var i = 0; i < keys.length; i++) {
      final rect = tester.getRect(keys[i]);
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      if (i % 3 != 0) {
        expect(rect.left, greaterThan(tester.getRect(keys[i - 1]).right));
      }
      if (i >= 3) {
        expect(rect.top, greaterThan(tester.getRect(keys[i - 3]).bottom));
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏开表、暂停计次、休息结束不得自动开表，球权重置和加时', (tester) async {
    final data = fixture();
    data['court']['periods'] = 1;
    await open(tester, data: data, width: 320);
    await tap(tester, find.text('开始计时'));
    await tap(tester, find.text('暂停 / 球权'));
    await tap(tester, find.text('一班 · 0/5'));
    var d = await read();
    expect(d['clock']['deadlineMs'], isNull);
    expect(d['court']['breakEnd'], isNotNull);
    expect(d['events'].single['action'], '球队暂停');
    await tap(tester, find.text('结束暂停'));
    expect((await read())['clock']['deadlineMs'], isNull);
    await tap(tester, find.text('暂停 / 球权'));
    await tap(tester, find.widgetWithText(FilledButton, '二班').first);
    d = await read();
    expect(d['court']['possession'], 1);
    await tap(tester, find.byTooltip('短重置'));
    expect((await read())['court']['shotBase'], 14000);
    await tap(tester, find.text('进入加时'));
    await tap(tester, find.text('确认加时'));
    expect(find.text('加时 1'), findsOneWidget);
    expect(find.text('05:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('批量同号去重，替换阵容，撤销与恢复', (tester) async {
    await open(tester);
    await tap(tester, find.text('批量录入'));
    await tester.enterText(find.byType(EditableText), '7 小明\n7 重号\n8 大伟');
    await tap(tester, find.text('确定'));
    expect((await read())['players'][0], ['7 小明', '8 大伟']);
    await tap(tester, find.text('换人'));
    await tap(tester, find.widgetWithText(CheckboxListTile, '7 小明'));
    await tap(tester, find.text('确认阵容'));
    await tap(tester, find.text('换人'));
    for (final name in ['7 小明', '8 大伟']) {
      await tap(tester, find.widgetWithText(CheckboxListTile, name));
    }
    await tap(tester, find.text('确认换人'));
    expect((await read())['events'].last['lineup'], ['8 大伟']);
    await tap(tester, find.textContaining('撤销上一条'));
    expect((await read())['events'].last['lineup'], ['7 小明']);
    await tap(tester, find.text('恢复'));
    expect((await read())['events'].last['lineup'], ['8 大伟']);
  });
  testWidgets('球队先记三分，随后补球员和修正两分，锁屏需长按退出', (tester) async {
    await open(tester, data: fixture());
    await tap(tester, find.text('三分命中'));
    expect((await read())['events'].single['player'], unassigned);
    await tap(tester, find.byType(PopupMenuButton<String>));
    await tap(tester, find.text('比赛记录与更正'));
    await tap(tester, find.textContaining('一班 · $unassigned').last);
    await tap(tester, find.byType(DropdownButton<String>).first);
    await tap(tester, find.text('7 小明').last);
    await tap(tester, find.byType(DropdownButton<String>).last);
    await tap(tester, find.text('两分命中').last);
    await tap(tester, find.text('保存'));
    final row = (await read())['events'].single;
    expect(row['player'], '7 小明');
    expect(row['points'], 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('锁屏记分牌'));
    await tap(tester, find.textContaining('长按解锁'));
    expect(find.textContaining('长按解锁'), findsOneWidget);
    await tester.longPress(find.textContaining('长按解锁'));
    await tester.pumpAndSettle();
    expect(find.text('一句话录入'), findsOneWidget);
  });
  testWidgets('校时保存及重启，连续罚球逐条计入', (tester) async {
    await open(tester, data: fixture(), width: 320);
    await tap(tester, find.byTooltip('赛制与校时'));
    await tap(tester, find.byTooltip('减一秒'));
    await tap(tester, find.text('保存'));
    expect((await read())['clock']['remainingMs'], 599000);
    await tap(tester, find.text('7 小明'));
    await tap(tester, find.text('更多事件 ›'));
    await tap(tester, find.text('连续罚球'));
    await tap(tester, find.text('罚球命中').last);
    await tap(tester, find.text('罚球未中').last);
    await tap(tester, find.text('逐条入账'));
    expect((await read())['events'].length, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('09:59'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });
  testWidgets('历史副本更正不影响原存档', (tester) async {
    final data = fixture();
    data['history'] = [
      {
        ...fixture(),
        'scores': [2, 0],
        'events': [
          {
            'period': 1,
            'action': '两分命中',
            'points': 2,
            'team': 0,
            'player': '7 小明',
          },
        ],
      },
    ];
    data['players'] = [[], []];
    data['teams'] = ['主队', '客队'];
    await open(tester, data: data);
    await tap(tester, find.byType(PopupMenuButton<String>));
    await tap(tester, find.text('比赛历史'));
    await tap(tester, find.text('一班  2 : 0  二班'));
    await tap(tester, find.byType(PopupMenuButton<String>));
    await tap(tester, find.text('从副本继续比赛'));
    await tap(tester, find.text('确认'));
    await tester.longPress(find.text('7 小明'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '7 改名');
    await tap(tester, find.text('确定'));
    final d = await read();
    expect(d['events'].first['player'], '7 改名');
    expect(d['history'].first['events'].first['player'], '7 小明');
  });
}

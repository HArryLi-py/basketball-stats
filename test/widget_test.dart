import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:basketball_stats/main.dart';

void main() {
  testWidgets('创建球员并记录得分', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加球员'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '7 小明');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('7 小明'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 小明'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('两分命中'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('两分命中'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.textContaining('撤销上一条'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);
  });
  testWidgets('待确认候选选择球员后记分并保存', (tester) async {
    SharedPreferences.setMockInitialValues({
      'game': jsonEncode({
        'teams': ['主队', '客队'],
        'players': [
          ['7 小明'],
          [],
        ],
        'events': [],
        'period': 1,
        'candidates': [
          {'message': '进球候选', 'period': 1, 'time': '2026-12-10T12:00:00'},
        ],
      }),
    });
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('待确认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('进球候选'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 小明').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认入账'));
    await tester.pumpAndSettle();
    final saved = jsonDecode(
      (await SharedPreferences.getInstance()).getString('game')!,
    );
    expect(saved['candidates'], isEmpty);
    expect(saved['events'].single['points'], 2);
    expect(saved['events'].single['source'], 'remote');
  });

  testWidgets('小屏顶部不溢出且换节需要确认', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('进入下一节'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 节'), findsOneWidget);
    await tester.tap(find.text('进入下一节'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认换节'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 节'), findsOneWidget);
  });
  testWidgets('完赛将当前比赛保存进应用历史并在重启后恢复', (tester) async {
    SharedPreferences.setMockInitialValues({
      'game': jsonEncode({
        'teams': ['一班', '二班'],
        'players': [
          ['7 小明'],
          ['8 小红'],
        ],
        'events': [
          {
            'team': 0,
            'player': '7 小明',
            'action': '两分命中',
            'points': 2,
            'period': 1,
            'source': 'manual',
            'clockMs': 527000,
          },
        ],
        'period': 1,
      }),
    });
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完赛存档'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认存档'));
    await tester.pumpAndSettle();
    expect(find.text('比赛历史'), findsOneWidget);
    expect(find.text('一班  2 : 0  二班'), findsOneWidget);
    await tester.tap(find.text('一班  2 : 0  二班'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('一班 · 7 小明 · 两分命中'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('一班 · 7 小明 · 两分命中'), findsOneWidget);
    expect(find.text('第 1 节 · 08:47 · 手动'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('主队'), findsWidgets);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('比赛历史'));
    await tester.pumpAndSettle();
    expect(find.text('一班  2 : 0  二班'), findsOneWidget);
  });
  testWidgets('录像候选需要核对球队、动作并保留录像时间', (tester) async {
    SharedPreferences.setMockInitialValues({
      'game': jsonEncode({
        'teams': ['一班', '二班'],
        'players': [
          ['23 小明'],
          ['23 小红'],
        ],
        'events': [],
        'period': 1,
        'candidates': [
          {
            'id': 'video-test',
            'message': '录像事件待核对',
            'period': 1,
            'time': '2026-12-12T12:00:00',
            'source': 'video',
            'clipName': '班赛.mp4',
            'videoTimeMs': 12600,
            'videoEventType': 'review',
            'visibleNumbers': ['23'],
          },
        ],
      }),
    });
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('待确认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('录像事件待核对'));
    await tester.pumpAndSettle();
    expect(find.text('一班 · 23 小明'), findsOneWidget);
    expect(find.text('二班 · 23 小红'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确认入账'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('二班 · 23 小红'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('篮板').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认入账'));
    await tester.pumpAndSettle();
    final data = jsonDecode(
      (await SharedPreferences.getInstance()).getString('game')!,
    );
    final event = data['events'].single;
    expect(event['team'], 1);
    expect(event['player'], '23 小红');
    expect(event['action'], '篮板');
    expect(event['points'], 0);
    expect(event['videoTimeMs'], 12600);
    expect(event['clipName'], '班赛.mp4');
  });
}

import 'dart:convert';

import 'package:basketball_stats/main.dart';
import 'package:basketball_stats/match_transfer.dart';
import 'package:basketball_stats/courtside.dart';
import 'package:basketball_stats/shot_notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final marker = ShotNotice(
    id: 'm',
    basket: '篮筐 A',
    outcome: null,
    capturedAt: DateTime.utc(2026, 12, 12),
    visibleNumbers: ['00'],
  );
  Event sample() {
    final c = Court()
      ..shotEnabled = true
      ..toggle(100);
    return {
      'teams': ['一班', '二班'],
      'players': [
        ['00 甲'],
        [],
      ],
      'period': 2,
      'clock': c.game.toJson(),
      'court': c.toJson(),
      'events': [
        {
          'team': 0,
          'player': '00 甲',
          'action': '三分命中',
          'points': 3,
          'period': 2,
        },
      ],
      'candidates': [
        {
          ...marker.toJson(),
          'time': marker.capturedAt.toIso8601String(),
          'source': 'marker',
          'period': 2,
          'message': marker.message,
        },
      ],
      'receivedShotIds': ['m'],
      'history': [
        {'private': 'private'},
      ],
    };
  }

  test('换机只复制本场并冻结双表，拒绝不完整和分值不一致的备份', () {
    final d = sample();
    final text = makeTransfer(d, 3100);
    final next = parseTransfer(text);
    expect(next['history'], isNull);
    expect(next['court']['id'], isNot(d['court']['id']));
    expect(next['clock']['deadlineMs'], isNull);
    expect(next['clock']['remainingMs'], 597000);
    expect(next['court']['shotBase'], 21000);
    expect(next['events'].single['points'], 3);
    expect(next['candidates'].single['id'], 'm');
    expect(() => parseTransfer(text.substring(1)), throwsFormatException);
    expect(
      () => parseTransfer(text.replaceFirst('"points":3', '"points":4')),
      throwsFormatException,
    );
  });
  test('手动机位标记不推断得分，拒绝未知类型', () {
    expect(ShotNotice.fromJson(marker.toJson())!.outcome, isNull);
    expect(
      ShotNotice.fromJson({...marker.toJson(), 'outcome': 'other'}),
      isNull,
    );
  });
  testWidgets('损坏快照回退后可恢复误忽略的机位事件', (t) async {
    final good = makeTransfer(sample(), 3100);
    SharedPreferences.setMockInitialValues({'game': '{', 'previousGame': good});
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
    expect(find.text('09:57'), findsOneWidget);
    await t.tap(find.byTooltip('待确认'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('忽略'));
    await t.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('game')!)['ignored'].single['id'], 'm');
    expect(prefs.getString('previousGame'), good);
    await t.tap(find.text('已忽略 · 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('恢复候选'));
    await t.pumpAndSettle();
    expect(
      jsonDecode(prefs.getString('game')!)['candidates'].single['id'],
      'm',
    );
    await t.tap(find.text(marker.message));
    await t.pumpAndSettle();
    expect(find.text('一班 · 00 甲'), findsOneWidget);
    expect(find.text('选择实际事件'), findsOneWidget);
  });
}

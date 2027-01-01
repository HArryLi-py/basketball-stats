import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:basketball_stats/csv_export.dart';

void main() {
  test('汇总含中文 BOM、统计、特殊字符和公式防护', () {
    final result = playerSummaryCsv(
      ['主队', '客队'],
      [
        ['7 小明', '=危险,"球员"'],
        [],
      ],
      [
        {'team': 0, 'player': '7 小明', 'action': '两分命中', 'points': 2},
        {'team': 0, 'player': '7 小明', 'action': '两分未中', 'points': 0},
        {'team': 0, 'player': '7 小明', 'action': '犯规', 'points': 0},
      ],
    );
    expect(result.take(3), [0xef, 0xbb, 0xbf]);
    final text = utf8.decode(result.skip(3).toList());
    expect(text, contains('"主队","7 小明","2","1","2"'));
    expect(text, contains('"\'=危险,""球员"""'));
    expect(text, contains('"篮板","助攻","抢断","失误","犯规"'));
  });
  test('事件保留时间、节次和来源', () {
    final result = eventCsv(
      ['一班', '二班'],
      [
        {
          'team': 1,
          'player': '5 王',
          'action': '犯规',
          'points': 0,
          'source': 'voice',
          'time': '2026-01-01T10:00:00',
          'period': 2,
        },
      ],
    );
    final text = utf8.decode(result.skip(3).toList());
    expect(
      text,
      contains('"2026-01-01T10:00:00","2","二班","5 王","犯规","0","语音"'),
    );
  });
}

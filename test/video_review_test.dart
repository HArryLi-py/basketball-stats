import 'dart:async';
import 'dart:convert';

import 'package:basketball_stats/video_review_page.dart';
import 'package:basketball_stats/video_evidence.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('长片只扫描未完成区间，按号码筛选并保存时间点', (tester) async {
    const channel = MethodChannel('basketball/video_review');
    final scans = <int>[], saved = <VideoFinding>[];
    final gate = Completer<void>();
    final frame = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pick') {
        return {
          'name': 'test.mp4',
          'id': 'test',
          'durationMs': 25000,
          'thumbnail': frame,
        };
      }
      if (call.method == 'preview') return frame;
      if (call.method == 'scan') {
        final int cursor = call.arguments['startMs'];
        scans.add(cursor);
        if (cursor == 0) await gate.future;
        return [
          for (int t = cursor; t < call.arguments['endMs']; t += 600)
            {
              'timeMs': t,
              'jerseys': [
                {'number': '23', 'x': .5, 'y': .5, 'height': .3},
              ],
            },
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: VideoReviewPage(
          onFinding: (f) async {
            saved.add(f);
            return true;
          },
        ),
      ),
    );
    await tester.tap(find.text('选择本地录像'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('直到片尾'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分析球衣号码'));
    await tester.pump();
    await tester.tap(find.text('暂停分析'));
    gate.complete();
    await tester.pumpAndSettle();
    expect(scans, [0]);
    await tester.tap(find.textContaining('继续分析'));
    await tester.pumpAndSettle();
    expect(scans, [for (int i = 0; i < 25000; i += 1200) i]);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('仅看附近').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('加入比赛待确认').first);
    await tester.pumpAndSettle();
    expect(saved.single.numbers, ['23']);
    expect(saved.single.timeMs, 600);
  });
}

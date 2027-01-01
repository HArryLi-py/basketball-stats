import 'package:basketball_stats/pose_video_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('手机录像分析结果只作为待复核动作展示', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('basketball/pose_video');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'analyze');
          return {
            'frames': 10,
            'durationMs': 2000,
            'events': [
              {'timeMs': 1200, 'arm': '右臂'},
            ],
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await tester.pumpWidget(const MaterialApp(home: PoseVideoPage()));
    await tester.tap(find.text('选择录像并分析'));
    await tester.pumpAndSettle();
    expect(find.text('疑似动作 · 1'), findsOneWidget);
    expect(find.text('1.2 秒 · 右臂'), findsOneWidget);
    expect(find.text('疑似动作，请回看录像确认'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}

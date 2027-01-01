import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:basketball_stats/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const font = '/System/Library/Fonts/STHeiti Medium.ttc';
  testWidgets('裁判台手机预览', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final bytes = await File(font).readAsBytes();
      for (final family in ['Roboto', 'Ahem']) {
        await (FontLoader(
          family,
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
    const school = bool.fromEnvironment('SCHOOL_PREVIEW');
    const names = ['7 小明', '12 阿凯', '3 小杰', '9 大伟', '21 小林'];
    SharedPreferences.setMockInitialValues({
      'game': jsonEncode({
        'teams': school ? ['A 联队', 'D 联队'] : ['初二一班', '初二四班'],
        'players': [
          names,
          if (school) ['10 小强', '6 小方', '4 小华', '2 阿成', '12 晓天'] else ['10 小强'],
        ],
        'period': 3,
        'clock': {'minutes': 10, 'remainingMs': 286000},
        'court': {
          'title': '年级半决赛',
          'shotEnabled': !school,
          'school': school,
          'checkedIn': school,
          'shotBase': 16000,
          'possession': 0,
          'playedBase': 900000,
        },
        'events': [
          {
            'team': 0,
            'period': 1,
            'player': names.first,
            'lineup': names,
            'action': '阵容',
            'playedMs': 0,
            'points': 0,
          },
          if (school)
            {
              'team': 1,
              'period': 1,
              'player': '球队（待补球员）',
              'action': '阵容',
              'lineup': ['10 小强', '6 小方', '4 小华', '2 阿成', '12 晓天'],
              'playedMs': 0,
              'points': 0,
            },
          for (int i = 0; i < 25; i++)
            {
              'team': i % 2,
              'period': 1,
              'player': i % 2 == 0 ? names.first : '10 小强',
              'action': '两分命中',
              'points': 2,
            },
          for (int i = 0; i < 5; i++)
            {
              'team': i % 2,
              'period': 3,
              'player': i % 2 == 0 ? names[1] : '10 小强',
              'action': '犯规',
              'points': 0,
            },
          {
            'team': 0,
            'period': 3,
            'player': names[2],
            'action': '三分命中',
            'points': 3,
            'clockMs': 310000,
          },
          {
            'team': 1,
            'period': 3,
            'player': '10 小强',
            'action': '罚球命中',
            'points': 1,
            'clockMs': 300000,
          },
        ],
      }),
    });
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: const App()));
    await tester.pumpAndSettle();
    if (!school) await tester.tap(find.text('3'));
    await tester.pumpAndSettle();
    Future<void> capture(String file) async {
      final repaint =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await repaint.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('docs').create();
        await File('docs/$file.png').writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    if (school) {
      await capture('school-console');
      await tester.tap(find.text('犯规').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('12 阿凯 · 3犯'));
      await tester.tap(find.text('投篮犯规'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三分未中'));
      await tester.pumpAndSettle();
      await capture('school-foul');
      return;
    }
    await capture('console');
    await tester.tap(find.text('暂停 / 球权'));
    await tester.pumpAndSettle();
    await capture('controls');
  }, skip: !File(font).existsSync() || !const bool.fromEnvironment('PREVIEW'));
}

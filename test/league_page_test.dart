import 'package:basketball_stats/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('裁判台进入联赛，错误地址不污染本地存档', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    final entry = find.text('剑高篮球联赛');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('https://hfls.harryli.top/api/'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'http://example.org');
    await tester.enterText(find.byType(TextField).last, 'DEMO');
    await tester.ensureVisible(find.text('连接并同步'));
    await tester.tap(find.text('连接并同步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入 HTTPS'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).containsKey('game'),
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });
}

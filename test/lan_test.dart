import 'package:basketball_stats/courtside.dart';
import 'package:basketball_stats/scoreboard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:basketball_stats/lan_io.dart';
import 'package:basketball_stats/shot_notice.dart';
import 'package:basketball_stats/shot_tracker.dart';

void main() {
  test('局域网候选需连接码，且不会自动记分', () async {
    final host = LanHost();
    final messages = <String>[];
    await host.start('123456', messages.add);
    addTearDown(host.stop);
    await expectLater(
      sendCandidate('127.0.0.1', 'wrong', '进球候选'),
      throwsA(anything),
    );
    expect(messages, isEmpty);
    await sendCandidate('127.0.0.1', '123456', '进球候选');
    expect(messages, ['进球候选']);
  });
  test('机位候选单独携带篮筐、结果、时间和稳定的重试编号', () async {
    final host = LanHost();
    final received = <ShotNotice>[];
    await host.start('123456', (_) => fail('不应收到手动消息'), onShot: received.add);
    addTearDown(host.stop);
    final notice = ShotNotice(
      id: 'test-id',
      basket: '篮筐 B',
      visibleNumbers: ['23', '00'],
      outcome: ShotOutcome.possibleMiss,
      capturedAt: DateTime.utc(2026, 12, 12, 8),
    );
    await sendShotNotice('127.0.0.1', '123456', notice);
    await sendShotNotice('127.0.0.1', '123456', notice);
    expect(received.map((event) => event.toJson()), [
      notice.toJson(),
      notice.toJson(),
    ]);
  });

  test('PIN 保护只读同步，拒收其他场次的重发', () async {
    final host = LanHost();
    final c = Court();
    final received = <ShotNotice>[];
    await host.start(
      '123456',
      (_) {},
      onShot: received.add,
      board: () => boardSnapshot(c, 1, ['主队', '客队'], [], 0),
    );
    addTearDown(host.stop);
    await expectLater(readBoard('127.0.0.1', '000000'), throwsA(anything));
    final data = await readBoard('127.0.0.1', '123456');
    expect(data['id'], c.id);
    expect(data['teams'], ['主队', '客队']);
    final n = ShotNotice(
      id: '42',
      basket: '篮筐 A',
      outcome: ShotOutcome.possibleMake,
      capturedAt: DateTime.now(),
    );
    await expectLater(
      sendShotNotice('127.0.0.1', '123456', n, 'other'),
      throwsA(anything),
    );
    expect(received, isEmpty);
    await sendShotNotice('127.0.0.1', '123456', n, c.id);
    expect(received.single.id, '42');
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:basketball_stats/courtside.dart';
import 'package:basketball_stats/league.dart';
import 'package:basketball_stats/match_transfer.dart';
import 'package:basketball_stats/shot_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

Event loadJson(String path) => jsonDecode(File(path).readAsStringSync());
Event schedule() => loadJson('docs/league/fixtures.json');
Event archive(int n) => loadJson('docs/three-device/game-$n.json');
const url = 'https://league.invalid/api/';
Event example(int n, int revision, {String endpoint = url}) {
  final g = archive(n);
  final binding = LeagueFixture.parse(schedule()).single
      .binding(Uri.parse(endpoint));
  g['league'] = {...binding, 'revision': revision, 'updatedMs': 123456};
  return g;
}

Future<void> until(bool Function() done) async {
  for (int i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  test('粘贴官网或裁判入口会转到正式接口，保留自定义地址', () {
    for (final value in [
      'hfls.harryli.top',
      'https://hfls.harryli.top/',
      'https://hfls.harryli.top/#/referee',
      leagueEndpoint,
    ]) {
      expect(leagueBase(value).toString(), leagueEndpoint);
    }
    expect(leagueBase(url).toString(), url);
    expect(() => leagueBase('$leagueEndpoint?key=bad'), throwsFormatException);
  });

  test('缺少号码时可在登记后刷新赛程，版本冲突等待人工处理', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final endpoint = 'http://127.0.0.1:${server.port}/api/';
    var registered = false;
    var attempts = 0;
    server.listen((r) async {
      if (r.method == 'GET') {
        r.response.write(jsonEncode(registered ? schedule() : {
          'schema': leagueSchema,
          'registrationRequired': true,
          'fixtures': [],
        }));
      } else {
        await r.drain<void>();
        attempts++;
        r.response.statusCode = 409;
      }
      await r.response.close();
    });
    final sync = LeagueSync(onFinal: (_) async {});
    addTearDown(() async {
      sync.dispose();
      await server.close(force: true);
    });
    sync.connect(LeagueApi(endpoint, 'demo-key'));
    await sync.reloadSchedule();
    expect(sync.needsNumbers, isTrue);
    registered = true;
    await sync.reloadSchedule();
    expect(sync.needsNumbers, isFalse);
    expect(sync.schedule, hasLength(1));
    sync.enqueue(example(1, 1, endpoint: endpoint));
    await until(() => sync.error != null);
    expect(sync.retryScheduled, isFalse);
    expect(sync.waiting, 1);
    sync.retry();
    await until(() => attempts == 2 && sync.error != null);
  });

  test('去除候选、录像、姓名和令牌，按 ID 核对首场双方 7 号和加时赛', () {
    for (final n in [1, 2]) {
      final g = example(n, 2);
      g['candidates'] = [
        {'note': 'DO_NOT_SEND', 'points': 3},
      ];
      g['events'][0]['clipName'] = 'DO_NOT_SEND';
      g['players'][0].add('33 DO_NOT_SEND');
      final msg = leagueSnapshot(g);
      final sides = msg['teams'] as List;
      expect(sides.map((t) => t['score']), g['scores']);
      expect(msg['status'], 'final');
      expect(jsonEncode(msg), isNot(contains('DO_NOT_SEND')));
      expect(msg.containsKey('events'), isFalse);
      expect(msg.containsKey('league'), isFalse);
      expect(sides[0]['players'][0]['id'], 'home-7');
      expect(sides[1]['players'][0]['id'], 'away-7');
      if (n == 1) {
        expect(sides[0]['byPeriod'], [5, 3, 3, 6]);
        expect(sides[1]['byPeriod'], [5, 3, 5, 3]);
        expect(sides[0]['players'][0]['points'], 5);
        expect(sides[1]['players'][0]['points'], 6);
        expect(sides[0]['players'].last['playedMs'], 120000);
        expect(sides[0]['players'][2]['assists'], 3);
      } else {
        expect(msg['period'], 5);
        expect(sides[0]['byPeriod'], [2, 3, 2, 1, 3]);
      }
      for (final team in sides) {
        expect(team['unassignedCount'], 0);
        expect(
          (team['players'] as List).fold<int>(
            0,
            (s, p) => s + (p['points'] as int),
          ),
          team['score'],
        );
      }
      expect(jsonDecode(makeTransfer(g, 123456)).containsKey('league'), false);
    }
  });

  test('临时球员不冒用联赛 ID，暂停时上报冻结的比赛表和单独的休息表', () {
    final game = example(1, 7);
    game['events'] = [
      for (final name in ['7 新增', unassigned])
        {'team': 0, 'player': name, 'action': '两分命中', 'points': 2, 'period': 1},
    ];
    final team = leagueSnapshot(game)['teams'][0];
    expect(team['score'], 4);
    expect(team['unassignedCount'], 2);
    expect(team['unassigned']['points'], 4);
    expect(team['players'][0]['points'], 0);
    expect(team['players'][0]['playedMs'], isNull);
    game.remove('finishedAt');
    game['clock'] = {'minutes': 10, 'remainingMs': 500000};
    game['court']['breakEnd'] = 153456;
    game['court']['shotEnabled'] = true;
    game['court']['shotBase'] = 12000;
    final msg = leagueSnapshot(game);
    expect(msg['status'], 'break');
    expect(msg['restMs'], 30000);
    expect(msg['shotMs'], 12000);
    expect(msg['remainingMs'], 500000);
  });

  test('赛程校验、0 与 00、重复名单、非 HTTPS 和跨站', () {
    final f = schedule();
    final players = f['fixtures'][0]['teams'][0]['players'];
    players[0]['number'] = '0';
    players[1]['number'] = '00';
    players[0]['name'] = '甲';
    expect(LeagueFixture.parse(f).single.players.first['0 甲'], 'home-7');
    players[1]['number'] = '0';
    expect(() => LeagueFixture.parse(f), throwsFormatException);
    expect(() => leagueBase('http://league.invalid/'), throwsFormatException);
    expect(
      () => leagueBase('https://league.invalid/?token=123'),
      throwsFormatException,
    );
    final s = LeagueSync(onFinal: (_) async {});
    s.connect(LeagueApi('https://elsewhere.invalid', 'test'));
    s.enqueue(example(1, 1));
    expect(s.waiting, 0);
    s.dispose();
  });

  test('本地 HTTP 联调，导入、确认、撤销、断网、重放、补发终场及版本回执', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final endpoint = 'http://127.0.0.1:${server.port}/api/';
    final received = <Event>[];
    final receipts = <String>[];
    var offline = false, wrongAck = false;
    server.listen((r) async {
      final resp = r.response;
      if (r.headers.value('authorization') != 'Bearer demo-key') {
        resp.statusCode = 403;
      } else if (r.method == 'GET' && r.uri.path == '/api/v1/fixtures') {
        resp.write(jsonEncode(schedule()));
      } else if (r.method == 'PUT' &&
          r.uri.path == '/api/v1/fixtures/match-01/score') {
        final body = await utf8.decoder.bind(r).join();
        expect(r.contentLength, utf8.encode(body).length);
        final Event msg = jsonDecode(body);
        if (offline) {
          resp.statusCode = 503;
        } else {
          received.add(msg);
          resp.write(
            jsonEncode({
              'fixtureId': msg['fixtureId'],
              'gameId': msg['gameId'],
              'revision': wrongAck ? 0 : msg['revision'],
            }),
          );
        }
      } else {
        resp.statusCode = 404;
      }
      await resp.close();
    });
    final sync = LeagueSync(
      onFinal: (id) async {
        receipts.add(id);
      },
    );
    addTearDown(() async {
      sync.dispose();
      await server.close(force: true);
    });
    await expectLater(
      LeagueApi(endpoint, 'bad').schedule(),
      throwsFormatException,
    );
    final api = LeagueApi(endpoint, 'demo-key');
    final scheduleRows = await api.schedule();
    expect(scheduleRows.single.players.first.length, 6);
    final g = example(1, 1, endpoint: endpoint)..remove('finishedAt');
    g['events'] = [];
    g['candidates'] = [
      {'action': '三分命中', 'points': 3},
    ];
    g['clock'] = {'minutes': 1, 'remainingMs': 60000, 'deadlineMs': 153456};
    sync.connect(api);
    sync.enqueue(g);
    await until(() => sync.waiting == 0);
    expect(received.single['remainingMs'], 30000);
    expect(received.single['status'], 'running');
    expect(received.single['teams'][0]['score'], 0);
    expect(received.single['teams'][0].containsKey('players'), false);
    g['events'].add({
      'period': 4,
      'team': 0,
      'player': '7',
      'action': '三分命中',
      'points': 3,
    });
    g['league']['revision'] = 2;
    sync.enqueue(g);
    await until(() => sync.waiting == 0);
    expect(received.last['teams'][0]['score'], 3);
    g['events'] = [];
    g['league']['revision'] = 3;
    sync.enqueue(g);
    await until(() => sync.waiting == 0);
    expect(received.last['teams'][0]['score'], 0);
    offline = true;
    g['league']['revision'] = 4;
    sync.enqueue(g);
    await until(() => sync.error != null);
    final finalGame = example(1, 5, endpoint: endpoint);
    sync.enqueue(finalGame);
    expect(sync.waiting, 1);
    offline = false;
    wrongAck = true;
    sync.retry();
    await until(() => sync.error?.contains('版本') == true);
    expect(receipts, isEmpty);
    wrongAck = false;
    sync.retry();
    await until(() => sync.waiting == 0);
    expect(receipts, [g['court']['id']]);
    expect(received.map((e) => e['revision']), [1, 2, 3, 5, 5]);
    expect(received.last, received[3]);
    expect(received.last['status'], 'final');
    expect(received.last['teams'][0]['score'], 17);
  });

  test('视频检测分别统计空画面、球点与完整进球', () {
    final s = ShotTracker(left: .4, right: .6, rimY: .5);
    s.scan([]);
    expect(s.guidance, contains('未检出'));
    s.scan([const BallObservation(.01, .01, Duration.zero)]);
    expect(s.guidance, contains('标定'));
    for (final n in [1, 2, 3]) {
      s.scan([
        BallObservation(.5, .30 + n * .1, Duration(milliseconds: 100 * n)),
      ]);
    }
    expect(
      [s.frames, s.ballFrames, s.trackedFrames, s.candidates],
      [5, 4, 3, 1],
    );
    expect(s.guidance, isNull);
  });
}

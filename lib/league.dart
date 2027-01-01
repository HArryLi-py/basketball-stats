import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'courtside.dart';
import 'voice_command.dart';
import 'league_stub.dart' if (dart.library.io) 'league_io.dart';

const leagueSchema = 'league-score/1';
const leagueEndpoint = 'https://hfls.harryli.top/api/';

Uri leagueBase(String text) {
  if (const {
    'hfls.harryli.top',
    'https://hfls.harryli.top',
    'https://hfls.harryli.top/',
    'https://hfls.harryli.top/#/referee',
  }.contains(text.trim())) {
    return Uri.parse(leagueEndpoint);
  }
  final u = Uri.tryParse(text.trim());
  if (u == null ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      (u.scheme != 'https' &&
          !(u.scheme == 'http' &&
              const ['127.0.0.1', '::1', 'localhost'].contains(u.host)))) {
    throw const FormatException('请输入 HTTPS 接口根地址，不能包含账号、参数或密钥。');
  }
  return u.path.endsWith('/') ? u : u.replace(path: '${u.path}/');
}

String _field(Object? raw, {bool id = false}) {
  if (raw is! String ||
      raw.trim().isEmpty ||
      raw.length > 100 ||
      raw.contains(RegExp(r'[\x00-\x1f]')) ||
      (id && !RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(raw))) {
    throw const FormatException('赛程字段不符合约定');
  }
  return raw.trim();
}

class LeagueFixture {
  final String id, title, start;
  final List<String> teams, teamIds;
  final List<Map<String, String>> players;
  LeagueFixture._(
    this.id,
    this.title,
    this.start,
    this.teams,
    this.teamIds,
    this.players,
  );
  static List<LeagueFixture> parse(Object? response) {
    if (response is! Event ||
        response['schema'] != leagueSchema ||
        response['fixtures'] is! List ||
        response['fixtures'].length > 200) {
      throw const FormatException('网站未返回兼容的联赛赛程');
    }
    final result = <LeagueFixture>[], ids = <String>{};
    for (final f in response['fixtures']) {
      if (f is! Event || f['teams'] is! List || f['teams'].length != 2) {
        throw const FormatException('每场比赛需要主客两队');
      }
      final id = _field(f['id'], id: true),
          title = _field(f['title']),
          start = _field(f['startsAt']);
      if (!ids.add(id) || DateTime.tryParse(start)?.isUtc != true) {
        throw const FormatException('场次重复或开赛时间缺少时区');
      }
      final names = <String>[],
          teams = <String>[],
          rosters = <Map<String, String>>[],
          players = <String>{};
      for (final t in f['teams']) {
        if (t is! Event ||
            t['players'] is! List ||
            t['players'].length == 0 ||
            t['players'].length > 100) {
          throw const FormatException('请先在网站补全名单');
        }
        final tid = _field(t['id'], id: true);
        if (teams.contains(tid)) throw const FormatException('两队 ID 不能相同');
        names.add(_field(t['name']));
        teams.add(tid);
        final roster = <String, String>{}, numbers = <String>{};
        for (final p in t['players']) {
          if (p is! Event) throw const FormatException('球员格式错误');
          final pid = _field(p['id'], id: true), number = _field(p['number']);
          if (!RegExp(r'^\d{1,2}$').hasMatch(number) ||
              !numbers.add(jerseyOnRoster(number)!) ||
              !players.add(pid)) {
            throw const FormatException('球员 ID 或同队号码重复，或号码格式错误');
          }
          final suffix = p['name'] == null ? '' : ' ${_field(p['name'])}';
          roster[number + suffix] = pid;
        }
        rosters.add(roster);
      }
      result.add(LeagueFixture._(id, title, start, names, teams, rosters));
    }
    return result;
  }

  Event binding(Uri base) => {
    'base': base.toString(),
    'fixtureId': id,
    'teamIds': teamIds,
    'rosters': players,
    'revision': 0,
  };
}

Event advanceLeague(Event binding, int timestamp) => {
  ...binding,
  'revision': (binding['revision'] as int) + 1,
  'updatedMs': timestamp,
};

Event _box(Box b) => {
  'points': b.points,
  'rebounds': b.rebounds,
  'assists': b.count('助攻'),
  'steals': b.count('抢断'),
  'blocks': b.count('盖帽'),
  'fouls': b.fouls,
  'turnovers': b.turnovers,
  'offensiveRebounds': b.count('前场篮板'),
  'defensiveRebounds': b.count('后场篮板'),
  for (final e in const {'two': '两分', 'three': '三分', 'freeThrow': '罚球'}.entries)
    e.key: {
      'made': b.count('${e.value}命中'),
      'attempted': b.count('${e.value}命中') + b.count('${e.value}未中'),
    },
};

// Allowlist only. Local player names, notes, footage and AI suggestions stay private.
Event leagueSnapshot(Event game) {
  final link = game['league'] as Event;
  final court = Court.fromMatch(game);
  final now = link['updatedMs'] as int, period = game['period'] as int;
  final finished = game['finishedAt'] != null;
  final events = (game['events'] as List).cast<Event>();
  final sides = <Event>[];
  for (var i = 0; i < 2; i++) {
    final roster = Map<String, String>.from(link['rosters'][i]);
    final team = events.where((e) => e['team'] == i).toList();
    final total = Box(team);
    final minutes = minutesPlayed(team, i, court.played(now));
    final unknown = team.where(
      (e) =>
          !roster.containsKey(e['player']) &&
          actionPoints.containsKey(e['action']),
    );
    sides.add({
      'id': link['teamIds'][i],
      'score': total.points,
      'byPeriod': [
        for (var n = 1; n <= period; n++)
          Box(team.where((e) => e['period'] == n)).points,
      ],
      'periodFouls': Box(team.where((e) => e['period'] == period)).fouls,
      'timeouts': total.count('球队暂停'),
      if (court.school) ...{
        'foulsByPeriod': [
          for (int p = 1; p <= period; p++)
            Box(team.where((e) => e['period'] == p)).fouls,
        ],
        'timeoutsByPeriod': [
          for (int p = 1; p <= period; p++)
            Box(team.where((e) => e['period'] == p)).count('球队暂停'),
        ],
      },
      if (finished) ...{
        'totals': _box(total),
        'unassigned': _box(Box(unknown)),
        'unassignedCount': unknown.length,
        'players': [
          for (final p in roster.entries)
            {
              'id': p.value,
              'playedMs': minutes[p.key],
              ..._box(Box(team.where((e) => e['player'] == p.key))),
            },
        ],
      },
    });
  }
  return {
    'schema': leagueSchema,
    'fixtureId': link['fixtureId'],
    'gameId': court.id,
    'revision': link['revision'],
    'updatedMs': now,
    'status': finished
        ? 'final'
        : court.breakEnd != null
        ? 'break'
        : court.game.runningAt(now)
        ? 'running'
        : 'stopped',
    'period': period,
    'regulationPeriods': court.periods,
    'remainingMs': court.game.remainingAt(now),
    'shotMs': court.showShot(now) ? court.shot(now) : null,
    'restMs': court.rest(now),
    'possession': court.possession,
    'teams': sides,
  };
}

class LeagueApi {
  LeagueApi(String endpoint, this._token) : base = leagueBase(endpoint) {
    if (!RegExp(r'^[!-~]{1,1024}$').hasMatch(_token)) {
      throw const FormatException('请填写裁判令牌');
    }
  }
  final Uri base;
  final String _token;
  bool registrationRequired = false;
  Future<List<LeagueFixture>> schedule() async {
    final response = await requestLeague(
      base.resolve('v1/fixtures'),
      _token,
      null,
    );
    final items = LeagueFixture.parse(response);
    registrationRequired =
        response is Event && response['registrationRequired'] == true;
    return items;
  }

  Future<void> send(Event msg) async {
    final fixture = _field(msg['fixtureId'], id: true);
    final reply = await requestLeague(
      base.resolve('v1/fixtures/$fixture/score'),
      _token,
      jsonEncode(msg),
    );
    if (reply is! Event ||
        reply['fixtureId'] != fixture ||
        reply['gameId'] != msg['gameId'] ||
        reply['revision'] != msg['revision']) {
      throw const FormatException('网站未确认本场版本');
    }
  }
}

// Coalesce offline updates per game. Only complete snapshots are transmitted.
class LeagueSync extends ChangeNotifier {
  LeagueSync({required this.onFinal});
  final Future<void> Function(String) onFinal;
  final _pending = <String, Event>{};
  final _blocked = <String, String>{};
  List<LeagueFixture> schedule = const [];
  LeagueApi? _api;
  Timer? _backoff;
  bool _sending = false, _disposed = false;
  int _delay = 2;
  String? _networkError, lastAck;
  String? get error => _networkError ?? _blocked.values.firstOrNull;
  DateTime? lastReceipt;
  bool get needsNumbers => _api?.registrationRequired ?? false;
  bool get retryScheduled => _backoff != null;
  Future<void> reloadSchedule() async {
    final api = _api;
    if (api == null) return;
    final items = await api.schedule();
    if (_disposed || api != _api) return;
    schedule = items;
    notifyListeners();
  }

  Uri? get base => _api?.base;
  int get waiting => _pending.length;
  String get status => base == null
      ? '联赛未连接'
      : error ?? (waiting > 0 ? '同步中 · $waiting 场' : lastAck ?? '已连接');

  void connect(LeagueApi api) {
    disconnect();
    _api = api;
    notifyListeners();
  }

  void disconnect() {
    schedule = const [];
    _backoff?.cancel();
    _backoff = null;
    _delay = 2;
    _api = null;
    _networkError = lastAck = null;
    _blocked.clear();
    lastReceipt = null;
    _pending.clear();
    notifyListeners();
  }

  void enqueue(Event game) {
    final link = game['league'];
    if (_api == null || link == null || link['base'] != base.toString()) return;
    final snapshot = leagueSnapshot(game);
    final id = snapshot['gameId'] as String;
    final old = _pending[id];
    if (old != null && old['revision'] >= snapshot['revision']) return;
    _pending[id] = snapshot;
    notifyListeners();
    unawaited(_pump());
  }

  void retry() {
    _backoff?.cancel();
    _backoff = null;
    _blocked.clear();
    _networkError = null;
    unawaited(_pump());
  }

  Future<void> _pump() async {
    final api = _api;
    if (_disposed ||
        _sending ||
        _backoff != null ||
        api == null ||
        _pending.isEmpty) {
      return;
    }
    final item = _pending.entries
        .where((e) => !_blocked.containsKey(e.key))
        .firstOrNull;
    if (item == null) return;
    _sending = true;
    final id = item.key, body = item.value;
    try {
      await api.send(body);
      if (_disposed || api != _api) return;
      if (body['status'] == 'final') await onFinal(id);
      if (_disposed || api != _api) return;
      if (identical(_pending[id], body)) _pending.remove(id);
      lastReceipt = DateTime.now();
      schedule = schedule.where((f) => f.id != body['fixtureId']).toList();
      lastAck = body['status'] == 'final' ? '完赛数据已同步' : '比分已同步';
      _delay = 2;
      _networkError = null;
    } catch (e) {
      if (_disposed || api != _api) return;
      final failed = _pending.remove(id);
      if (failed != null) _pending[id] = failed;
      if (e is LeagueRejected) {
        _networkError = null;
        _blocked[id] = "${body['fixtureId']} · ${e.message}";
      } else {
        _networkError = e is FormatException ? e.message : '暂未送达，稍后自动重试';
        _backoff = Timer(Duration(seconds: _delay), () {
          _backoff = null;
          unawaited(_pump());
        });
        _delay = (_delay * 2).clamp(2, 60);
      }
    } finally {
      _sending = false;
      if (!_disposed) {
        notifyListeners();
        if (_pending.isNotEmpty && _api != null && _backoff == null) {
          unawaited(_pump());
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _api = null;
    _backoff?.cancel();
    super.dispose();
  }
}

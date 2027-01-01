import 'keep_screen.dart';

import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;

import 'courtside.dart';
import 'scoreboard.dart';
import 'rule_editor.dart';
import 'match_transfer.dart';

import 'dart:convert';

import 'package:file_saver/file_saver.dart';

import 'csv_export.dart';

import 'camera_page.dart';
import 'pose_video_page.dart';
import 'voice_command.dart';
import 'voice_capture.dart';
import 'match_clock.dart';
import 'match_history.dart';
import 'shot_notice.dart';
import 'video_evidence.dart';
import 'video_review_page.dart';
import 'lan.dart';
import 'lan_page.dart';
import 'league.dart';
import 'league_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'match_ops.dart';
part 'console.dart';
part 'school_console.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '班赛记分',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: courtBlue).copyWith(
        primary: courtBlue,
        onPrimary: Colors.white,
        surface: Colors.white,
        onSurface: ink,
        onSurfaceVariant: courtMuted,
        outlineVariant: courtLine,
      ),
      scaffoldBackgroundColor: Colors.white,
      dividerColor: courtLine,
      appBarTheme: const AppBarThemeData(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: ink,
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          color: ink,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      useMaterial3: true,
    ),
    home: const Game(),
  );
}

class Game extends StatefulWidget {
  const Game({super.key});
  @override
  State<Game> createState() => _GameState();
}

class _GameState extends State<Game> {
  final ticks = ValueNotifier(0);
  final redo = <Event>[];
  Timer? ticker;
  int lastTick = -1;
  String? lastAlert;
  bool damaged = false;
  int nextBatteryCheck = 0;
  int? battery;
  Future<void> checkBattery() async {
    try {
      final level = await const MethodChannel('basketball/referee')
          .invokeMethod<int>('battery');
      if (!mounted || level == null || level < 0 || level > 100) return;
      if (level <= 15 && (battery ?? 100) > 15) hint('电量仅剩 $level%，请接入电源');
      if (level != battery) setState(() => battery = level);
    } catch (_) {}
  }

  void refresh(VoidCallback f) => setState(f);
  void awake(bool enabled) => KeepScreen.set(this, enabled);

  void tick() {
    if (!ready || finishing || damaged) return;
    final now = nowMs;
    if (now >= nextBatteryCheck) {
      nextBatteryCheck = now + 60000;
      checkBattery();
    }
    final left = clock.remainingAt(now);
    final rest = court.rest(now);
    final shot = court.shot(now);
    final expired = court.breakEnd != null && rest == 0
        ? '暂停或休息时间到'
        : clock.deadlineMs != null && left == 0
        ? '本节时间到'
        : court.showShot(now) && shot == 0
        ? '进攻时间到'
        : null;
    if (expired != lastAlert) {
      lastAlert = expired;
      if (expired != null) {
        hint(expired);
        if (court.sound) {
          HapticFeedback.heavyImpact();
          const MethodChannel('basketball/referee')
              .invokeMethod<void>('buzz')
              .catchError(
                (Object _) => SystemSound.play(SystemSoundType.alert),
              );
        }
      }
    }
    final stamp = Object.hash(
      (left + 999) ~/ 1000,
      (rest + 999) ~/ 1000,
      (shot + 999) ~/ 1000,
    );
    if (stamp != lastTick) {
      lastTick = stamp;
      ticks.value++;
    }
  }

  final LanHost lan = LanHost();
  Event? league;
  final _confirmedFinals = <String>{};
  late final _leagueSync = LeagueSync(
    onFinal: (id) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool('leagueFinal.$id', true)) {
        throw StateError('未保存网站回执');
      }
      _confirmedFinals.add(id);
    },
  );

  List<Event> get _unsentFinals => history
      .where(
        (g) =>
            g['league'] != null && !_confirmedFinals.contains(g['court']['id']),
      )
      .toList();

  void openLeague() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LeaguePage(
          sync: _leagueSync,
          active: league,
          blocked: hasMatch || lan.pin != null,
          pending: () => _unsentFinals,
          onConnect: (api) {
            _leagueSync.connect(api);
            if (league != null) change(() {});
            for (final archive in _unsentFinals) {
              _leagueSync.enqueue(archive);
            }
          },
          onImport: (fixture) {
            final base = _leagueSync.base;
            if (base == null ||
                finishing ||
                hasMatch ||
                lan.pin != null ||
                history.any(
                  (g) =>
                      g['league']?['base'] == base.toString() &&
                      g['league']?['fixtureId'] == fixture.id,
                )) {
              return false;
            }
            change(() {
              league = fixture.binding(base);
              court =
                  (base.host == 'hfls.harryli.top' || court.school
                        ? Court.league()
                        : court.fresh())
                    ..title = fixture.title;
              teams = List.of(fixture.teams);
              players = [
                for (final side in fixture.players) side.keys.toList(),
              ];
              team = 0;
              player = null;
              redo.clear();
            });
            return true;
          },
        ),
      ),
    );
  }

  final _candidateUpdates = ValueNotifier(0);
  @override
  void dispose() {
    ticker?.cancel();
    ticks.dispose();
    awake(false);
    lan.stop();
    _leagueSync.dispose();
    voice.dispose();
    _candidateUpdates.dispose();
    super.dispose();
  }

  void receiveCandidate(String message) {
    if (!mounted || finishing) return;
    change(
      () => candidates.add({
        'message': message,
        'period': period,
        'clockMs': clock.remainingAt(DateTime.now().millisecondsSinceEpoch),
        'time': DateTime.now().toIso8601String(),
      }),
    );
    _candidateUpdates.value++;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('收到进球候选，请在待确认中处理')));
  }

  Future<void> receiveShot(ShotNotice notice) async {
    if (!mounted || finishing) throw StateError('本场已结束，请检查裁判机连接码');
    if (!receivedShotIds.contains(notice.id)) {
      final now = DateTime.now();
      setState(() {
        receivedShotIds.add(notice.id);
        candidates.add({
          ...notice.toJson(),
          'message': notice.message,
          'period': period,
          'clockMs':
              now.difference(notice.capturedAt).abs() <=
                  const Duration(seconds: 2)
              ? clock.remainingAt(now.millisecondsSinceEpoch)
              : null,
          'time': notice.capturedAt.toLocal().toIso8601String(),
          'source': notice.outcome == null ? 'marker' : 'camera',
          if (notice.outcome != null &&
              now.difference(notice.capturedAt).abs() <=
                  const Duration(seconds: 5))
            'suggestedTeam': (notice.basket == '篮筐 A') == !court.swapped
                ? 0
                : 1,
        });
      });
      _candidateUpdates.value++;
    }
    // Repeat submissions keep their ID and acknowledge only after the snapshot writes.
    await writeSnapshot({...activeMatch(), 'history': history});
  }

  Future<bool> receiveVideoFinding(VideoFinding finding) async {
    if (!mounted || finishing) throw StateError('当前无法接收录像候选');
    final added = !receivedShotIds.contains(finding.id);
    if (added) {
      setState(() {
        receivedShotIds.add(finding.id);
        candidates.add({
          'id': finding.id,
          'message': finding.label,
          'period': period,
          'time': DateTime.now().toIso8601String(),
          'source': 'video',
          'clipName': finding.clipName,
          if (finding.motion) 'motion': true,
          'videoTimeMs': finding.timeMs,
          'videoEventType': finding.outcome?.name ?? 'review',
          'visibleNumbers': finding.numbers.take(10).toList(),
        });
      });
      _candidateUpdates.value++;
    }
    await writeSnapshot({...activeMatch(), 'history': history});
    return added;
  }

  String candidateDetails(Map<String, dynamic> item) {
    final numbers = (item['visibleNumbers'] as List?) ?? [];
    final isVideo = item['videoTimeMs'] is int;
    return [
      court.label(item['period']),
      isVideo
          ? '录像 ${videoTime(item['videoTimeMs'] as int)}'
          : item['time'].toString().substring(11, 19),
      if (item['suggestedTeam'] != null) '进攻方向 ${teams[item['suggestedTeam']]}',
      if (possibleDuplicate(item, events)) '附近已有得分，请核对重复',
      if (numbers.isNotEmpty) '可见号码 ${numbers.join('、')}',
    ].join(' · ');
  }

  void reviewCandidates() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: .67,
          builder: (context, controller) => ValueListenableBuilder<int>(
            valueListenable: _candidateUpdates,
            builder: (context, _, child) => ListView(
              controller: controller,
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  '待确认 · ${candidates.length}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (ignored.isNotEmpty)
                  ExpansionTile(
                    title: Text('已忽略 · ${ignored.length}'),
                    children: [
                      for (final item in ignored.reversed)
                        ListTile(
                          title: Text(item['message']),
                          subtitle: Text(candidateDetails(item)),
                          trailing: TextButton(
                            onPressed: () {
                              change(() {
                                ignored.remove(item);
                                candidates.add(item);
                              });
                              _candidateUpdates.value++;
                            },
                            child: const Text('恢复候选'),
                          ),
                        ),
                    ],
                  ),
                if (candidates.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text('暂无待确认事件'),
                  ),
                for (final item in candidates.reversed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item['message']),
                    subtitle: Text(candidateDetails(item)),
                    onTap: () async {
                      final result = await confirmCandidate(item);
                      if (!mounted ||
                          !sheetContext.mounted ||
                          finishing ||
                          result == null ||
                          !candidates.contains(item)) {
                        return;
                      }
                      if (court.school) {
                        if (!accepts(
                          result['team'],
                          result['player'],
                          result['action'],
                          result['period'],
                        )) {
                          return;
                        }
                        if (foulActions.contains(result['action'])) {
                          final e = makeEvent(
                            result['action'],
                            side: result['team'],
                            who: result['player'],
                            source: item['source'] ?? 'remote',
                          )..['candidateId'] = item['id'];
                          if (await schoolFoul(e) && mounted) {
                            change(() => candidates.remove(item));
                            _candidateUpdates.value++;
                          }
                          return;
                        }
                      }
                      final samePeriod = result['period'] == item['period'];
                      if (actions[result['action']]! > 0 &&
                          possibleDuplicate(item, events) &&
                          !await ask(
                            '可能重复记分',
                            '此时间附近已有得分记录，请核对是否为同一次进球。',
                            yes: '仍要入账',
                          )) {
                        return;
                      }
                      if (!mounted || !candidates.contains(item)) return;
                      change(() {
                        append({
                          'team': result['team'],
                          'player': result['player'],
                          'action': result['action'],
                          'points': actions[result['action']],
                          'period': result['period'],
                          'clockMs': samePeriod ? item['clockMs'] : null,
                          'source': item['source'] ?? 'remote',
                          'time': item['time'],
                          if (item['id'] != null) 'candidateId': item['id'],
                          if (item['basket'] != null) 'basket': item['basket'],
                          for (final k in [
                            'clipName',
                            'videoTimeMs',
                            'videoEventType',
                            'motion',
                            'visibleNumbers',
                          ])
                            if (item[k] != null) k: item[k],
                        });
                        candidates.remove(item);
                      });
                      afterRecord(events.last);
                      _candidateUpdates.value++;
                    },
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: '忽略',
                      onPressed: () {
                        change(() {
                          candidates.remove(item);
                          ignored.add(item);
                        });
                        _candidateUpdates.value++;
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<Map<String, dynamic>?> confirmCandidate(
    Map<String, dynamic> item,
  ) async {
    final fromVideo = item['source'] == 'video';
    final fromCamera = item['source'] == 'camera' || item['source'] == 'marker';
    final fromAi = fromVideo || fromCamera;
    int t = item['suggestedTeam'] ?? (player == null ? 0 : team);
    String? chosen = fromAi ? null : player;
    int eventPeriod = item['period'] as int;
    String? action = fromAi ? null : '两分命中';
    final otherVideoEvent =
        item['source'] == 'marker' ||
        fromVideo && item['videoEventType'] == 'review';
    final offeredActions = otherVideoEvent
        ? actions.keys.toList()
        : fromAi
        ? ['两分命中', '三分命中', '罚球命中', '两分未中', '三分未中', '罚球未中']
        : ['罚球命中', '两分命中', '三分命中'];
    final numbers = ((item['visibleNumbers'] as List?) ?? [])
        .whereType<String>()
        .toSet();
    final rosterHints = [
      for (var i = 0; i < players.length; i++)
        for (final name in players[i])
          if (numbers.contains(jerseyOnRoster(name))) (team: i, player: name),
    ];
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          scrollable: true,
          title: Text(fromAi ? item['message'] : '确认进球'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (fromVideo)
                Text(
                  '${item['clipName']} · ${videoTime(item['videoTimeMs'] as int)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (numbers.isNotEmpty)
                Text('画面读到 ${numbers.join('、')}。请核对实际出手或参与球员。'),
              if (rosterHints.isNotEmpty)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final entry in rosterHints)
                      ActionChip(
                        label: Text('${teams[entry.team]} · ${entry.player}'),
                        onPressed: () => update(() {
                          t = entry.team;
                          chosen = entry.player;
                        }),
                      ),
                  ],
                ),
              DropdownButton<int>(
                value: t,
                isExpanded: true,
                items: [
                  for (int i = 0; i < 2; i++)
                    DropdownMenuItem(value: i, child: Text(teams[i])),
                ],
                onChanged: (v) => update(() {
                  t = v!;
                  chosen = null;
                }),
              ),
              DropdownButton<String>(
                value: chosen,
                isExpanded: true,
                hint: const Text('选择球员'),
                items: [
                  for (final p in [...players[t], unassigned])
                    DropdownMenuItem(value: p, child: Text(p)),
                ],
                onChanged: (v) => update(() => chosen = v),
              ),
              DropdownButton<String>(
                value: action,
                isExpanded: true,
                hint: Text(otherVideoEvent ? '选择实际事件' : '选择实际投篮结果和分值'),
                items: [
                  for (final a in offeredActions)
                    DropdownMenuItem(value: a, child: Text(a)),
                ],
                onChanged: (v) => update(() => action = v),
              ),
              if (period > 1)
                DropdownButton<int>(
                  value: eventPeriod,
                  isExpanded: true,
                  items: [
                    for (var p = 1; p <= period; p++)
                      DropdownMenuItem(value: p, child: Text(court.label(p))),
                  ],
                  onChanged: (v) => update(() => eventPeriod = v!),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: chosen == null || action == null
                  ? null
                  : () => Navigator.pop(c, {
                      'team': t,
                      'player': chosen,
                      'action': action,
                      'period': eventPeriod,
                    }),
              child: const Text('确认入账'),
            ),
          ],
        ),
      ),
    );
  }

  List<String> teams = ['主队', '客队'];
  List<List<String>> players = [[], []];
  List<Map<String, dynamic>> events = [];
  List<Event> ignored = [];
  List<Map<String, dynamic>> candidates = [];
  Set<String> receivedShotIds = {};
  final voice = VoiceCapture();
  Court court = Court();
  MatchClock get clock => court.game;
  List<Map<String, dynamic>> history = [];
  bool finishing = false;
  bool voiceOpen = false;
  bool _saveWarning = false;
  bool get hasMatch =>
      league != null ||
      court.title.isNotEmpty ||
      ignored.isNotEmpty ||
      court.breakEnd != null ||
      court.playedBase > 0 ||
      events.isNotEmpty ||
      candidates.isNotEmpty ||
      players.any((roster) => roster.isNotEmpty) ||
      period > 1 ||
      clock.deadlineMs != null ||
      clock.remainingMs < clock.minutes * 60000 ||
      teams[0] != '主队' ||
      teams[1] != '客队';
  int period = 1, team = 0;
  String? player;
  bool ready = false;
  final actions = actionPoints;
  @override
  void initState() {
    super.initState();
    load();
    ticker = Timer.periodic(const Duration(milliseconds: 150), (_) => tick());
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('game');
    var recovered = false;
    if (raw != null || p.getString('previousGame') != null) {
      try {
        restore(jsonDecode(raw!));
        _lastGood = raw;
      } catch (_) {
        try {
          restore(jsonDecode(p.getString('previousGame')!));
          _lastGood = p.getString('previousGame');
          recovered = true;
        } catch (_) {
          damaged = true;
        }
      }
    }
    if (!mounted) return;
    for (final g in history.where((m) => m['league'] != null)) {
      final id = g['court']['id'];
      if (p.getBool('leagueFinal.$id') == true) _confirmedFinals.add(id);
    }
    setState(() => ready = true);
    if (recovered) hint('上次数据无法读取，已恢复前一次保存，请核对最近记录');
    awake(court.awake && hasMatch);
  }

  void restore(Event d) {
    final sides = List<String>.from(d['teams']);
    final roster = (d['players'] as List)
        .map((x) => List<String>.from(x))
        .toList();
    if (sides.length != 2 || roster.length != 2) throw const FormatException();
    final entries = (d['events'] as List).cast<Event>();
    for (final e in entries) {
      if (![0, 1].contains(e['team']) ||
          e['player'] is! String ||
          e['action'] is! String ||
          e['points'] is! int ||
          e['period'] is! int) {
        throw const FormatException();
      }
    }
    teams = sides;
    players = roster;
    events = entries.toList();
    period = d['period'];
    court = Court.fromMatch(d);
    league = d['league'];
    receivedShotIds = Set<String>.from(d['receivedShotIds'] ?? []);
    history = List<Event>.from(d['history'] ?? []);
    candidates = List<Event>.from(d['candidates'] ?? []);
    ignored = List<Event>.from(d['ignored'] ?? []);
    for (final c in candidates) {
      if (c['id'] != null) receivedShotIds.add(c['id']);
    }
    team = 0;
    player = null;
    redo.clear();
  }

  Map<String, dynamic> activeMatch() => {
    if (league != null) 'league': league,
    'teams': teams,
    'players': players,
    'events': events,
    'candidates': candidates,
    'ignored': ignored,
    'receivedShotIds': receivedShotIds.toList(),
    'period': period,
    'clock': clock.toJson(),
    'court': court.toJson(),
  };

  String? _lastGood;
  Future<void> _saveQueue = Future.value();

  Future<void> writeSnapshot(Map<String, dynamic> data) {
    final snapshot = jsonEncode(data);
    final write = _saveQueue.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final previous = _lastGood;
      if (previous != null && previous != snapshot) {
        await prefs.setString('previousGame', previous);
      }
      if (!await prefs.setString('game', snapshot)) {
        throw StateError('写入比赛失败');
      }
      _lastGood = snapshot;
    });
    _saveQueue = write.catchError((Object _) {});
    return write;
  }

  void change(VoidCallback mutation) {
    if (finishing) return;
    setState(mutation);
    if (league != null) league = advanceLeague(league!, nowMs);
    awake(hasMatch && court.awake);
    final update = league == null ? null : jsonEncode(activeMatch());
    writeSnapshot({...activeMatch(), 'history': history}).then(
      (_) {
        if (mounted && update != null) _leagueSync.enqueue(jsonDecode(update));
        if (mounted && _saveWarning) setState(() => _saveWarning = false);
      },
      onError: (Object _) {
        if (!mounted || _saveWarning) return;
        setState(() => _saveWarning = true);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('本场数据暂未保存，请保持应用打开并重试操作。')));
      },
    );
  }

  int score(int t) => events
      .where((e) => e['team'] == t)
      .fold(0, (n, e) => n + (e['points'] as int));
  Future<String?> input(
    String title, {
    String initial = '',
    int lines = 1,
  }) async {
    var value = initial;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: TextFormField(
          initialValue: initial,
          onChanged: (s) => value = s,
          maxLines: lines,
          autofocus: true,
          decoration: const InputDecoration(hintText: '请输入'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, value.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );

    return result;
  }

  void addPlayer() async {
    final name = await input('添加球员：号码 + 姓名');
    if (name != null && name.isNotEmpty && mounted) {
      if (clashes(name)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('该球员或号码已存在')));
        return;
      }
      change(() => players[team].add(name));
    }
  }

  Future<void> listen() async {
    if (voiceOpen || finishing) return;
    voiceOpen = true;
    try {
      final at = nowMs;
      final heard = await showDialog<String>(
        context: context,
        builder: (_) => VoiceDialog(capture: voice),
      );
      if (!mounted || heard == null) return;
      final ctl = voiceControl(heard);
      if (ctl != null) {
        if (!await ask('确认语音操作', ctl)) return;
        if (ctl == '主队暂停' || ctl == '客队暂停') {
          await timeout(ctl == '主队暂停' ? 0 : 1);
          return;
        }
        if (ctl == '停表' && clock.runningAt(nowMs) ||
            ctl == '开表' &&
                !clock.runningAt(nowMs) &&
                clock.remainingAt(nowMs) > 0 &&
                court.breakEnd == null) {
          toggle();
        } else if (ctl == '重置进攻' || ctl == '短重置') {
          if (court.shotEnabled) {
            change(
              () => court.resetShot(
                ctl == '短重置' ? court.shortSec : court.shotSec,
                nowMs,
              ),
            );
          } else {
            hint('请先在赛制中打开进攻计时');
          }
        } else {
          hint('当前计时状态无需此操作');
        }
        return;
      }
      final entry = resolveVoiceEntry(
        heard,
        teams,
        players,
        selectedTeam: team,
        selectedPlayer: player,
      );
      if (entry == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('听到「$heard」。请说清球队、球衣号和一个事件，再试一次。')),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('确认语音记录'),
          content: Text(
            '${teams[entry.team]} · ${entry.player} · ${entry.action}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('确认入账'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        record(entry.action, source: 'voice', entry: entry, time: at);
      }
    } finally {
      voiceOpen = false;
    }
  }

  Future<void> exportCsv({required bool summary}) async {
    try {
      final bytes = summary
          ? playerSummaryCsv(
              teams,
              players,
              events,
              elapsed: court.played(nowMs),
            )
          : eventCsv(teams, events);
      final fileName = summary ? '球员统计' : '比赛事件';
      final result = await FileSaver.instance.saveAs(
        name: fileName,
        bytes: bytes,
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result == null ? '已取消导出' : 'CSV 已导出')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导出失败，请检查存储权限后重试')));
      }
    }
  }

  void openHistory() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => MatchHistoryPage(matches: history, onReuse: reuse),
    ),
  );

  Future<bool> reuse(Event saved, bool resume) async {
    if (hasMatch || finishing || lan.pin != null) {
      hint('请先存档当前比赛并停止接收，再恢复或复用');
      return false;
    }
    final restored = Court.fromMatch(saved);
    final empty = restored.fresh();
    change(() {
      if (resume) {
        restore({
          ...Map<String, dynamic>.from(jsonDecode(jsonEncode(saved))),
          'history': history,
        });
        court.id = empty.id;
        league = null;
        court.endBreak();
      } else {
        teams = List<String>.from(saved['teams']);
        players = (saved['players'] as List)
            .map((r) => List<String>.from(r))
            .toList();
        court = empty;
      }
    });
    return true;
  }

  Future<void> finishMatch() async {
    if (finishing || !hasMatch) return;
    if (court.school &&
        (!court.checkedIn || !canClose || court.breakEnd != null)) {
      hint('第四节或加时结束且分出胜负才能完赛。清场中断请保留现场并报组委会。');
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('结束比赛并存档？'),
        content: Text(
          '${teams[0]}  ${score(0)} : ${score(1)}  ${teams[1]}\n'
          '${court.school ? "$reviewLines\n胜方 · ${teams[score(0) > score(1) ? 0 : 1]}\n请主裁与记录台核对重要事件、双方队长确认签字。\n" : ""}'
          '${court.school && School.pendingThrows(events, period) != null ? "还有待核对罚球，确认已处理再存档。\n" : ""}'
          '本场名单和记录将保存到比赛历史。'
          '${clock.runningAt(nowMs) ? "\n比赛仍在计时。" : ""}'
          '${score(0) == score(1) ? "\n当前平分，可返回比赛继续打加时。" : ""}'
          '${events.any((e) => e["player"] == unassigned && e["points"] > 0) ? "\n仍有得分未分配到球员。" : ""}'
          '${candidates.isEmpty ? '' : '\n还有 ${candidates.length} 条机位候选未入账。'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('继续比赛'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认存档'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || finishing) return;
    setState(() => finishing = true);
    final now = DateTime.now();
    final archive = {
      ...activeMatch(),
      if (league != null)
        'league': advanceLeague(league!, now.millisecondsSinceEpoch),
      'court':
          (Court.fromMatch(activeMatch())
                ..settle(now.millisecondsSinceEpoch)
                ..endBreak())
              .toJson(),
      'clock': MatchClock(
        minutes: clock.minutes,
        remainingMs: clock.remainingAt(now.millisecondsSinceEpoch),
      ).toJson(),
      'finishedAt': now.toIso8601String(),
      'scores': [score(0), score(1)],
    };
    final nextHistory = [archive, ...history];
    final nextCourt = court.school ? Court() : court.fresh();
    try {
      await writeSnapshot({
        'teams': ['主队', '客队'],
        'players': [[], []],
        'events': [],
        'candidates': [],
        'period': 1,
        'clock': nextCourt.game.toJson(),
        'court': nextCourt.toJson(),
        'history': nextHistory,
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => finishing = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('完赛存档失败，本场仍在，稍后可以重试。')));
      return;
    }
    if (!mounted) return;
    // Stop the old LAN session so late messages can't enter the next match.
    if (league != null) _leagueSync.enqueue(archive);
    await lan.stop();
    if (!mounted) return;
    setState(() {
      history = nextHistory;
      league = null;
      teams = ['主队', '客队'];
      players = [[], []];
      events = [];
      candidates = [];
      ignored = [];
      receivedShotIds = {};
      period = 1;
      court = nextCourt;
      redo.clear();
      awake(false);
      team = 0;
      player = null;
      finishing = false;
    });
    openHistory();
  }

  void stats() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: .8,
          builder: (_, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.all(20),
            children: [
              Text('球员数据', style: Theme.of(sheet).textTheme.headlineSmall),
              PlayerStatsSection(
                teams: teams,
                players: players,
                events: events,
                elapsed: court.played(nowMs),
                period: period,
                court: court,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (damaged) {
      return Scaffold(
        body: SafeArea(child: Center(child: Text('无法读取比赛与备份。已保留原始数据，请勿清除应用。'))),
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: InkWell(
          onTap: openLeague,
          borderRadius: BorderRadius.circular(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                court.school ? '联赛主裁' : '班赛记分',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
              ListenableBuilder(
                listenable: _leagueSync,
                builder: (_, _) {
                  final linked =
                      league != null ||
                      _unsentFinals.isNotEmpty ||
                      _leagueSync.base != null;
                  final label = linked
                      ? _leagueSync.status
                      : court.title.isEmpty
                      ? "连接联赛"
                      : court.title;
                  return Text(
                    '$label${battery == null ? "" : " · $battery%"}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          linked &&
                              (_leagueSync.base == null ||
                                  _leagueSync.error != null)
                          ? Theme.of(context).colorScheme.error
                          : courtMuted,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            onPressed: reviewCandidates,
            icon: Badge(
              isLabelVisible: candidates.isNotEmpty,
              label: Text('${candidates.length}'),
              child: const Icon(Icons.inbox_outlined),
            ),
            tooltip: '待确认',
          ),
          IconButton(
            onPressed: stats,
            icon: const Icon(Icons.bar_chart_rounded),
            tooltip: '球员数据',
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'rules') rules();
              if (v == 'log') logbook();
              if (v == 'floor') floorMenu();
              if (v == 'display') lockBoard();
              if (v == 'finish') {
                await finishMatch();
                return;
              }
              if (v == 'history') openHistory();
              if (v == 'league') openLeague();
              if (v == 'video_review') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        VideoReviewPage(onFinding: receiveVideoFinding),
                  ),
                );
              }
              if (v == 'pose_video') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PoseVideoPage()),
                );
              }
              if (v == 'csv_summary') exportCsv(summary: true);
              if (v == 'csv_events') exportCsv(summary: false);
              if (v == 'devices') {
                change(() {});
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => LanPage(
                      host: lan,
                      board: board,
                      onCandidate: receiveCandidate,
                      onShot: receiveShot,
                    ),
                  ),
                );
              }

              if (v == 'camera') {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CameraPage(
                      onShot: receiveShot,
                      review: reviewCandidates,
                    ),
                  ),
                );
              }

              if (v == 'export') await copyMatch();
              if (v == 'restore') await importMatch();
            },
            itemBuilder: (c) => [
              PopupMenuItem(
                value: 'rules',
                child: Text(court.school ? '比赛校时' : '赛制与校时'),
              ),
              const PopupMenuItem(value: 'log', child: Text('比赛记录与更正')),
              const PopupMenuItem(value: 'history', child: Text('比赛历史')),
              PopupMenuItem(
                value: 'finish',
                enabled:
                    hasMatch &&
                    !finishing &&
                    (!court.school || canClose && !court.between),
                child: const Text('完赛存档'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'floor', child: Text('暂停、球权与换边')),
              const PopupMenuItem(value: 'display', child: Text('锁屏记分牌')),
              const PopupMenuItem(
                value: 'video_review',
                child: Text('录像 AI 分析'),
              ),
              const PopupMenuItem(
                value: 'pose_video',
                child: Text('录像姿态分析（安卓实验）'),
              ),
              const PopupMenuItem(value: 'devices', child: Text('设备连接')),
              const PopupMenuItem(value: 'league', child: Text('剑高篮球联赛')),
              const PopupMenuItem(value: 'camera', child: Text('实时篮筐机位')),
              const PopupMenuItem(
                value: 'csv_summary',
                child: Text('导出球员统计 CSV'),
              ),
              const PopupMenuItem(
                value: 'csv_events',
                child: Text('导出比赛事件 CSV'),
              ),
              const PopupMenuItem(value: 'export', child: Text('复制本场备份 JSON')),
              const PopupMenuItem(value: 'restore', child: Text('粘贴备份接续比赛')),
            ],
          ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: courtLine)),
        ),
        child: court.school ? schoolBottom() : bottom(),
      ),
      body: AbsorbPointer(
        absorbing: finishing,
        child: court.school ? schoolPanel() : panel(),
      ),
    );
  }
}

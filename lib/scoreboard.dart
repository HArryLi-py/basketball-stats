import 'keep_screen.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'match_clock.dart';
import 'courtside.dart';

// Shared with the league masthead. Gold is reserved for the active controls.
const ink = Color(0xff102c4c),
    courtBlue = Color(0xff164e87),
    courtGold = Color(0xffffd361),
    courtLine = Color(0xffd4dee9),
    courtMuted = Color(0xff506178),
    homeTint = Color(0xffb2daff),
    amber = Color(0xffffc581);
const digits = TextStyle(
  color: Colors.white,
  fontWeight: FontWeight.w800,
  fontFeatures: [FontFeature.tabularFigures()],
);
Event boardSnapshot(
  Court court,
  int p,
  List<String> teams,
  List<Event> events,
  int now,
) {
  final totals = [
    for (int t = 0; t < 2; t++) Box(events.where((e) => e['team'] == t)),
  ];
  return {
    'id': court.id,
    'title': court.title,
    'period': court.label(p),
    'teams': [
      for (final team in teams) team.substring(0, team.length.clamp(0, 60)),
    ],
    'scores': [for (final team in totals) team.points],
    'timeouts': [
      for (int t = 0; t < 2; t++)
        court.school ? School.used(events, t, p) : totals[t].count('球队暂停'),
    ],
    'fouls': [
      for (int t = 0; t < 2; t++)
        Box(events.where((e) => e['team'] == t && e['period'] == p)).fouls,
    ],
    'limit': court.teamLimit,
    'possession': court.possession,
    'arrow': court.arrow,
    'time': court.game.remainingAt(now),
    'running': court.game.runningAt(now),
    'shot': court.showShot(now) ? court.shot(now) : null,
    'break': court.breakLabel,
    'rest': court.rest(now),
  };
}

class Scoreboard extends StatelessWidget {
  const Scoreboard({
    super.key,
    required this.data,
    this.onTeam,
    this.onNext,
    this.onTime,
    this.onToggle,
    this.onShot,
    this.onBreak,
    this.onFloor,
    this.onLock,
  });
  final Event data;
  final ValueChanged<int>? onTeam;
  final VoidCallback? onTime, onNext, onToggle, onBreak, onFloor, onLock;
  final ValueChanged<bool>? onShot;
  @override
  Widget build(BuildContext context) {
    final large = onToggle == null;
    final running = data['running'] == true;
    final resting = data['break'] != null;
    final int ms = data['time'];
    final int? shot = data['shot'];
    final label = resting
        ? '结束暂停'
        : ms == 0
        ? '本节时间到'
        : running
        ? '暂停'
        : data['full'] == true
        ? '开始计时'
        : '继续计时';
    final color = resting
        ? amber
        : running
        ? courtGold
        : Colors.white;
    final size = large ? MediaQuery.sizeOf(context).shortestSide * .235 : 46.0;
    Widget score(int t) {
      final f = data['fouls'][t];
      return Expanded(
        child: InkWell(
          onTap: large ? null : () => onTeam?.call(t),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${data["possession"] == t ? "● " : ""}${data["teams"][t]}${data["arrow"] == t ? " ◀" : ""}',
                  maxLines: 1,
                  style: digits.copyWith(
                    color: t == 0 ? homeTint : amber,
                    fontSize: large ? 23 : 15,
                  ),
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${data["scores"][t]}',
                  style: digits.copyWith(height: 1.06, fontSize: size),
                ),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '队犯 $f   暂停 ${data["timeouts"][t]}',
                  style: TextStyle(
                    fontSize: large ? 16 : 12,
                    color: f >= data['limit']
                        ? const Color(0xffff977e)
                        : Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: ink,
      borderRadius: BorderRadius.circular(large ? 0 : 8),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          large ? 6 : 12,
          large ? 8 : 12,
          large ? 6 : 12,
          large ? 8 : 4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                score(0),
                Expanded(
                  flex: 1,
                  child: InkWell(
                    onTap: onTime,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          data['period'],
                          style: const TextStyle(
                            color: Colors.white70,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatClock(ms),
                            style: digits.copyWith(
                              fontSize: large ? 54 : 30,
                              color: ms <= 10000 ? amber : color,
                            ),
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            shot != null
                                ? '进攻 ${(shot + 999) ~/ 1000} s'
                                : ms == 0
                                ? '本节结束'
                                : running
                                ? '计时中'
                                : '已停表',
                            style: digits.copyWith(
                              color: shot != null && shot <= 5000
                                  ? const Color(0xffff856e)
                                  : color,
                              fontSize: large ? 20 : 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                score(1),
              ],
            ),
            if (resting)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${data["break"]}   ${formatClock(data["rest"])}',
                  style: digits.copyWith(
                    color: amber,
                    fontSize: large ? 26 : 18,
                  ),
                ),
              ),
            if (!large) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        backgroundColor: running ? Colors.white : courtGold,
                        foregroundColor: ink,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(5)),
                        ),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: resting
                          ? onBreak
                          : ms == 0
                          ? onNext
                          : onToggle,
                      child: FittedBox(
                        child: Text(
                          ms == 0 && !resting ? '换节 / 加时' : label,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (onShot != null)
                    for (final short in [false, true])
                      Expanded(
                        flex: 2,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: () => onShot!(short),
                          child: Tooltip(
                            message: short ? '短重置' : '完整重置',
                            child: FittedBox(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.refresh_rounded, size: 15),
                                  Text(
                                    '${short ? data["shortSec"] : data["shotSec"]}',
                                    style: digits.copyWith(fontSize: 16),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  IconButton(
                    icon: const Icon(Icons.timer_outlined),
                    tooltip: '赛制与校时',
                    onPressed: onTime,
                    color: Colors.white70,
                  ),
                  IconButton(
                    icon: const Icon(Icons.lock_outline, size: 21),
                    tooltip: '锁屏记分牌',
                    onPressed: onLock,
                    color: Colors.white70,
                  ),
                ],
              ),
              const Divider(height: 1, thickness: 1, color: Colors.white24),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onFloor,
                      child: const FittedBox(child: Text('暂停 / 球权')),
                    ),
                  ),
                  Container(height: 16, width: 1, color: Colors.white24),
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onNext,
                      child: Text(data['extra'] == true ? '进入加时' : '进入下一节'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The viewer receives only public game information, never a roster or a video.
class DisplayPage extends StatefulWidget {
  const DisplayPage({super.key, required this.read, this.remote = false});
  final FutureOr<Event> Function() read;
  final bool remote;
  @override
  State<DisplayPage> createState() => _DisplayPageState();
}

class _DisplayPageState extends State<DisplayPage> {
  Timer? timer;
  Event? board;
  bool offline = false, busy = false;
  final age = Stopwatch();
  @override
  void initState() {
    super.initState();
    KeepScreen.set(this, true);
    refresh();
    timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!widget.remote || age.elapsedMilliseconds >= 1000 || board == null) {
        refresh();
      }
      if (mounted) setState(() {});
    });
  }

  Future<void> refresh() async {
    if (busy) return;
    busy = true;
    try {
      final next = await widget.read();
      if (!mounted) return;
      if (board != null && board!['id'] != next['id']) {
        throw StateError('场次已切换');
      }
      setState(() {
        board = next;
        offline = false;
        age
          ..reset()
          ..start();
      });
    } catch (_) {
      if (mounted) setState(() => offline = true);
    } finally {
      busy = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    KeepScreen.set(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = board == null ? null : Map<String, dynamic>.from(board!);
    final stale = offline || age.elapsedMilliseconds > 3000;
    if (d != null && stale) d['running'] = false;
    if (d != null && !stale) {
      for (final key in ['time', 'shot', 'rest']) {
        if (d[key] != null && (d['running'] == true || key == 'rest')) {
          d[key] = (d[key] - age.elapsedMilliseconds).clamp(0, 3600000);
        }
      }
    }
    return PopScope(
      canPop: widget.remote,
      child: Scaffold(
        backgroundColor: ink,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (stale)
                    const Text(
                      '连接中断 · 保留上次数据，正在重连',
                      style: TextStyle(color: amber),
                    ),
                  if (d != null) ...[
                    if (d['title'] != '')
                      Text(d['title'], style: digits.copyWith(fontSize: 18)),
                    Scoreboard(data: d),
                  ] else if (!stale)
                    const CircularProgressIndicator(color: courtGold),
                  if (widget.remote)
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        '退出同步',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: () {},
                      onLongPress: () => Navigator.pop(context),
                      child: const Text(
                        '长按解锁，返回裁判台',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

part of 'main.dart';

extension _MatchOperations on _GameState {
  int get nowMs => DateTime.now().millisecondsSinceEpoch;
  void hint(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(s), duration: const Duration(seconds: 3)),
      );
  }

  Future<bool> ask(String title, String message, {String yes = '确认'}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    return mounted && ok == true;
  }

  Box teamBox(int t, {int? p, String? name}) => Box(
    events.where(
      (e) =>
          e['team'] == t &&
          (p == null || p == e['period']) &&
          (name == null || name == e['player']),
    ),
  );
  Event board() {
    final now = nowMs;
    return boardSnapshot(court, period, teams, events, now)..addAll({
      'shortSec': court.shortSec,
      'shotSec': court.shotSec,
      'extra': period >= court.periods,
      'full': clock.remainingAt(now) == clock.minutes * 60000,
    });
  }

  Future<void> lockBoard() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DisplayPage(read: board)),
    );
  }

  Future<void> rules() async {
    if (court.school) return schoolTime();
    if (clock.runningAt(nowMs)) {
      hint('请先暂停计时，再校时或修改赛制');
      return;
    }
    final result = await Navigator.push<Court>(
      context,
      MaterialPageRoute(
        builder: (_) => RuleEditor(source: court, period: period),
      ),
    );
    if (!mounted || result == null) return;
    if (players.asMap().keys.any(
      (i) => lineup(events, i).length > result.lineupSize,
    )) {
      hint('当前场上人数超过新上限，请先调整阵容');
      return;
    }
    change(() => court = result);
  }

  Future<void> nextPeriod() async {
    if (court.school) return;
    final isExtra = period >= court.periods;
    final ok = await ask(
      isExtra ? '开始加时？' : '进入下一节？',
      '${court.label(period)} 还剩 ${formatClock(clock.remainingAt(nowMs))}。将进入${court.label(period + 1)}，计时 ${court.minutesFor(period + 1)} 分钟。'
      '${court.breakEnd != null ? "当前休息计时将结束。" : ""}'
      '${isExtra && score(0) != score(1) ? "当前比分没有打平，请核对是否需要加时。" : ""}',
      yes: isExtra ? '确认加时' : '确认换节',
    );
    if (ok) {
      change(() {
        court.next(++period, nowMs);
        player = null;
        redo.clear();
      });
    }
  }

  void toggle() {
    if (court.school) {
      schoolClock();
      return;
    }
    if (court.breakEnd != null) {
      change(court.endBreak);
      return;
    }
    if (clock.remainingAt(nowMs) == 0) {
      nextPeriod();
      return;
    }
    change(() => court.toggle(nowMs));
  }

  Future<void> floorMenu() async {
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('临场控制', style: Theme.of(ctx).textTheme.titleLarge),
              for (final group in ['申请暂停', '进攻球权', '交替拥有箭头']) ...[
                const SizedBox(height: 12),
                Text(group),
                Row(
                  children: [
                    for (int t = 0; t < 2; t++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: FilledButton.tonal(
                            onPressed: group == '申请暂停' && court.breakEnd != null
                                ? null
                                : () => Navigator.pop(ctx, '$group$t'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(0, 48),
                            ),
                            child: Text(
                              '${(group == "进攻球权"
                                          ? court.possession
                                          : group == "交替拥有箭头"
                                          ? court.arrow
                                          : null) == t ? "● " : ""}${teams[t]}${group == "申请暂停" ? " · ${court.school ? School.used(events, t, period) : teamBox(t).count('球队暂停')}/${court.timeoutLimit}" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const Divider(),
              if (court.breakEnd == null)
                for (final type in [
                  if (!court.school) ...['节间休息', '中场休息'],
                  '受伤停表',
                  '设备中断',
                ])
                  ListTile(
                    leading: const Icon(Icons.timer_outlined),
                    title: Text(type),
                    trailing: Text(
                      type == '中场休息'
                          ? '10 分钟'
                          : type == '节间休息'
                          ? '${court.intervalSec} 秒'
                          : '停止比赛表',
                    ),
                    onTap: () => Navigator.pop(ctx, type),
                  )
              else
                ListTile(
                  title: const Text('结束暂停或休息'),
                  onTap: () => Navigator.pop(ctx, '结束'),
                ),
              ListTile(
                title: Text('交换进攻篮筐 · ${teams[court.swapped ? 1 : 0]} 攻 A'),
                leading: const Icon(Icons.swap_horiz),
                onTap: () => Navigator.pop(ctx, '换边'),
              ),
              ListTile(
                title: const Text('清除球权与箭头'),
                onTap: () => Navigator.pop(ctx, '清除'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || what == null) return;
    if (court.school && what == '结束') {
      await schoolClock();
      return;
    }
    if (what.startsWith('申请暂停')) {
      await timeout(int.parse(what.substring(4)));
      return;
    }
    change(() {
      final now = nowMs;
      if (what == '换边') {
        court.swapped = !court.swapped;
        hint(
          '${teams[court.swapped ? 1 : 0]} 攻篮筐 A，${teams[court.swapped ? 0 : 1]} 攻篮筐 B',
        );
      } else if (what == '清除') {
        court.possession = null;
        court.arrow = null;
      } else if (what.startsWith('进攻球权')) {
        court.possession = int.parse(what[4]);
        court.resetShot(court.shotSec, now);
      } else if (what.startsWith('交替拥有箭头')) {
        court.arrow = int.parse(what[6]);
      } else if (what == '结束') {
        court.endBreak();
      } else if (what.endsWith('休息')) {
        court.startBreak(what, what == '中场休息' ? 600 : court.intervalSec, now);
      } else {
        court.settle(now);
        append(makeEvent('场地中断', note: what, who: unassigned));
      }
    });
  }

  Future<void> timeout(int t) async {
    if (court.school) return schoolTimeout(t);
    if (court.breakEnd != null) {
      hint('请先结束本次暂停或休息');
      return;
    }
    if (teamBox(t).count('球队暂停') >= court.timeoutLimit &&
        !await ask(
          '暂停次数已达提醒上限',
          '${teams[t]} 已用完 ${court.timeoutLimit} 次暂停，仍要记录吗？',
        )) {
      return;
    }
    if (!mounted) return;
    change(() {
      court.startBreak('${teams[t]} 暂停', court.timeoutSec, nowMs);
      final e = makeEvent('球队暂停', side: t, who: unassigned);
      e['breakEnd'] = court.breakEnd;
      append(e);
    });
  }

  Event makeEvent(
    String action, {
    int? side,
    String? who,
    String? note,
    String source = 'manual',
    int? time,
  }) {
    final now = time ?? nowMs;
    return {
      'team': side ?? team,
      'player': who ?? player ?? unassigned,
      'action': action,
      'points': actions[action] ?? 0,
      'period': period,
      'source': source,
      'time': DateTime.fromMillisecondsSinceEpoch(now).toIso8601String(),
      'clockMs': clock.remainingAt(now),
      'playedMs': court.played(now),
      if (court.shotEnabled) 'shotMs': court.shot(now),
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    };
  }

  void append(Event e) {
    events.add(e);
    redo.clear();
  }

  void afterRecord(Event e) {
    final t = e['team'] as int;
    final name = e['player'] as String;
    final a = e['action'];
    if (court.school) {
      HapticFeedback.selectionClick();
      return;
    }
    final warnings = <String>[];
    if (foulActions.contains(a)) {
      final box = teamBox(t, name: name);
      final fouls = teamBox(t, p: e['period']).fouls;
      if (name != unassigned) {
        warnings.add(
          '$name ${box.fouls} 犯${box.disqualified(court.foulLimit) ? " · 请核对离场资格" : ""}',
        );
      }
      if (fouls >= court.teamLimit) warnings.add('队犯 $fouls · 请核对罚球');
    }
    if (warnings.isNotEmpty) hint(warnings.join(' / '));
    HapticFeedback.selectionClick();
  }

  void record(
    String action, {
    String source = 'manual',
    VoiceEntry? entry,
    int? side,
    String? who,
    String? note,
    int? time,
  }) {
    if (!actions.containsKey(action) || finishing) return;
    final e = makeEvent(
      action,
      source: source,
      side: entry?.team ?? side,
      who: entry?.player ?? who,
      note: note,
      time: time,
    );
    if (court.school) {
      if (!accepts(e['team'], e['player'], action, period)) return;
      if (foulActions.contains(action)) {
        schoolFoul(e);
        return;
      }
    }
    change(() => append(e));
    afterRecord(e);
  }

  Future<void> lineupPicker() async {
    final t = team;
    if (players[t].isEmpty) {
      hint('请先添加球员或批量导入名单');
      return;
    }
    final old = lineup(events, t);
    final selected = old.toSet();
    final next = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: FractionallySizedBox(
            heightFactor: .78,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${teams[t]} · 场上 ${selected.length}/${court.lineupSize}',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  Text(
                    court.school
                        ? '死球获准后先下再上。伤退或罚下立即换人。记录台换岗请核对比分、犯规和余时。'
                        : '勾选上场，取消勾选下场。上场时间从确认时开始累计。',
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final name in players[t])
                          CheckboxListTile(
                            title: Text(name),
                            subtitle: Text(
                              (court.school
                                      ? out(t, name)
                                      : teamBox(
                                          t,
                                          name: name,
                                        ).disqualified(court.foulLimit))
                                  ? '请核对离场资格'
                                  : old.contains(name)
                                  ? '当前在场'
                                  : '替补',
                            ),
                            value: selected.contains(name),
                            onChanged:
                                court.school &&
                                    out(t, name) &&
                                    !selected.contains(name)
                                ? null
                                : (v) => update(() {
                                    if (v == true) {
                                      selected.add(name);
                                    } else {
                                      selected.remove(name);
                                    }
                                  }),
                          ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        court.school &&
                                (selected.length != 5 ||
                                    selected.any((name) => out(t, name))) ||
                            selected.length > court.lineupSize ||
                            setEquals(selected, old.toSet())
                        ? null
                        : () => Navigator.pop(ctx, selected.toList()),
                    child: Text(old.isEmpty ? '确认阵容' : '确认换人'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || next == null) return;
    final leave = old.where((n) => !next.contains(n)),
        enter = next.where((n) => !old.contains(n));
    final note = [
      if (leave.isNotEmpty) '下场 ${leave.join("、")}',
      if (enter.isNotEmpty) '上场 ${enter.join("、")}',
    ].join(' / ');
    change(() {
      append({
        ...makeEvent(old.isEmpty ? '阵容' : '换人', who: unassigned, note: note),
        'lineup': next,
      });
      if (!next.contains(player)) player = null;
    });
  }

  Future<void> bulk() async {
    final text = await input('批量录入 · 每行一位球员', lines: 6);
    if (!mounted || text == null) return;
    final names = text
        .split(RegExp(r'[\n,，、;；]'))
        .map((n) => n.trim())
        .where((n) => n != '');
    int skipped = 0, added = 0;
    change(() {
      for (final name in names) {
        if (clashes(name)) {
          skipped++;
          continue;
        }
        players[team].add(name);
        added++;
      }
    });
    hint('添加 $added 人，跳过 $skipped 个重名或重复号码');
  }

  bool clashes(String name, {String? ignore}) =>
      name == unassigned ||
      players[team].any(
        (n) =>
            n != ignore &&
            (n == name ||
                jerseyOnRoster(name) != null &&
                    jerseyOnRoster(name) == jerseyOnRoster(n)),
      );
  Future<void> editPlayer(String old) async {
    if (league?['rosters'][team].containsKey(old) == true) {
      hint('这位球员已绑定联赛 ID，请在网站维护名单。');
      return;
    }
    final name = await input('修改球员 · 清空可移除未出场球员', initial: old);
    if (!mounted || name == null || name == old) return;
    if (clashes(name, ignore: old)) {
      hint('本队已有该球员或号码');
      return;
    }
    final used = events
        .where(
          (e) =>
              e['team'] == team &&
              (e['player'] == old ||
                  (e['lineup'] as List?)?.contains(old) == true),
        )
        .toList();
    if (name.isEmpty && used.isNotEmpty) {
      hint('已出场球员保留在名单内，可使用换人功能');
      return;
    }
    change(() {
      redo.clear();
      if (name.isEmpty) {
        players[team].remove(old);
      } else {
        players[team][players[team].indexOf(old)] = name;
        for (final e in used) {
          if (e['player'] == old) e['player'] = name;
          final on = e['lineup'] as List?;
          if (on != null) {
            on[on.indexOf(old)] = name;
            e['note'] = '场上 ${on.join('、')}';
          }
        }
      }
      if (player == old) player = name.isEmpty ? null : name;
    });
  }
}

extension _PlayLog on _GameState {
  Future<void> moreActions() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${teams[team]} · ${player ?? unassigned}',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              for (final group in {
                '组合记录': ['连续罚球', '两分 + 助攻', '三分 + 助攻', '两分 + 加罚', '三分 + 加罚'],
                '篮板与犯规': ['前场篮板', '后场篮板', '被犯规', ...foulActions],
                '违例与争球': [...violations, '争球'],
                '比赛情况': ['受伤', '伤退', '裁判复核', '场地中断', '其他备注'],
              }.entries) ...[
                const SizedBox(height: 14),
                Text(group.key, style: Theme.of(ctx).textTheme.titleMedium),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final a in group.value)
                      ActionChip(
                        label: Text(a),
                        onPressed: () => Navigator.pop(ctx, a),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action.contains(' + ') || action == '连续罚球') {
      final assisted = action.endsWith('助攻');
      final series = action == '连续罚球';
      final scorer = player ?? unassigned;
      final picks = <String>[];
      final now = nowMs;
      if (assisted && players[team].where((n) => n != scorer).isEmpty) {
        hint('请先录入助攻球员');
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            scrollable: true,
            title: Text(action),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${teams[team]} · $scorer'),
                if (assisted)
                  for (final name in players[team].where((n) => n != scorer))
                    ChoiceChip(
                      label: Text(name),
                      selected: picks.contains(name),
                      onSelected: (_) => update(() {
                        picks
                          ..clear()
                          ..add(name);
                      }),
                    )
                else ...[
                  Text(picks.isEmpty ? '依次选择每罚结果' : picks.join(' / ')),
                  Wrap(
                    children: [
                      for (final s in ['罚球命中', '罚球未中'])
                        TextButton(
                          onPressed: picks.length >= (series ? 3 : 1)
                              ? null
                              : () => update(() => picks.add(s)),
                          child: Text(s),
                        ),
                      TextButton(
                        onPressed: picks.isEmpty
                            ? null
                            : () => update(picks.removeLast),
                        child: const Text('退一罚'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: picks.isEmpty
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('逐条入账'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;
      change(() {
        if (!series) {
          append(makeEvent('${action.substring(0, 2)}命中', time: now));
        }
        if (assisted) {
          append(makeEvent('助攻', who: picks.single, time: now));
        } else {
          for (final pick in picks) {
            append(makeEvent(pick, time: now));
          }
        }
      });
      hint('已逐条记录，可单独更正或撤销');
      return;
    }
    String? note;
    final at = nowMs;
    if (['受伤', '伤退', '裁判复核', '场地中断', '其他备注'].contains(action)) {
      if (action != '其他备注' && clock.runningAt(at)) {
        change(() => court.settle(at));
      }
      note = await input('$action · 备注', lines: 3);
      if (note == null || !mounted || action == '其他备注' && note.isEmpty) return;
    }
    record(action, note: note, time: at);
  }

  void undoLast() {
    if (events.isEmpty) return;
    final item = events.last;
    if (court.school &&
        (court.between ||
            item['period'] != period ||
            ['阵容', '裁判复核', '场地中断'].contains(item['action']))) {
      hint('请通过换人、校时或记录更正处理');
      return;
    }
    change(() {
      redo.add(events.removeLast());
      if (item['breakEnd'] != null && item['breakEnd'] == court.breakEnd) {
        court.endBreak();
      }
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已撤销 ${teams[item["team"]]} · ${item["action"]}'),
          action: SnackBarAction(
            label: '恢复',
            onPressed: () {
              if (redo.lastOrNull == item) redoLast();
            },
          ),
        ),
      );
  }

  void redoLast() {
    if (redo.isEmpty) return;
    change(() {
      final e = redo.removeLast();
      events.add(e);
      if (e['breakEnd'] != null &&
          e['breakEnd'] > nowMs &&
          court.breakEnd == null &&
          !clock.runningAt(nowMs)) {
        court.breakEnd = e['breakEnd'];
        court.breakLabel = '${teams[e['team']]} 暂停';
      }
    });
  }

  Future<void> logbook() async {
    int? p;
    String filter = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (c, update) {
          final shown = events.reversed
              .where(
                (e) =>
                    (p == null || p == e['period']) &&
                    ('${teams[e["team"]]} ${e["player"]} ${e["action"]} ${e["note"] ?? ""}')
                        .contains(filter),
              )
              .toList();
          return SafeArea(
            child: FractionallySizedBox(
              heightFactor: .88,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '比赛记录 · ${shown.length}',
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          onPressed: redo.isEmpty
                              ? null
                              : () {
                                  redoLast();
                                  update(() {});
                                },
                          tooltip: '恢复上一条',
                          icon: const Icon(Icons.redo),
                        ),
                        DropdownButton<int>(
                          hint: const Text('全部节次'),
                          value: p,
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('全部节次'),
                            ),
                            for (int i = 1; i <= period; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(court.label(i)),
                              ),
                          ],
                          onChanged: (v) => update(() => p = v),
                        ),
                      ],
                    ),
                    TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '搜球队、球员、事件或备注',
                      ),
                      onChanged: (s) => update(() => filter = s.trim()),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, i) => eventTile(shown[i], () async {
                          await editEvent(shown[i]);
                          if (ctx.mounted) update(() {});
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget eventTile(Event e, VoidCallback onTap) => ListTile(
    onTap: onTap,
    contentPadding: EdgeInsets.zero,
    leading: SizedBox(
      width: 38,
      child: Text(
        e['points'] > 0
            ? '+${e["points"]}'
            : e['team'] == 0
            ? '主'
            : '客',
        textAlign: TextAlign.center,
        style: digits.copyWith(
          fontSize: 19,
          color: e['team'] == 0 ? courtBlue : const Color(0xff8b5300),
        ),
      ),
    ),
    title: Text(
      '${teams[e["team"]]} · ${e["player"] == unassigned && e["points"] == 0 ? "" : '${e["player"]} · '}${e["action"]}',
    ),
    subtitle: Text(
      '${court.label(e["period"])} · ${e["clockMs"] is int ? "${formatClock(e["clockMs"])} · " : ""}${eventSource(e["source"])}${e["edited"] == true ? " · 已更正" : ""}${e["note"] != null ? "\n${e["note"]}" : ""}',
    ),
    trailing: const Icon(Icons.edit_outlined, size: 18),
  );

  Future<void> editEvent(Event e) async {
    if (court.school &&
        (court.between || e['lineup'] != null || e['action'] == '裁判复核')) {
      hint('休息期间或阵容、校时记录不可直接修改');
      return;
    }
    int t = e['team'], p = e['period'];
    String who = e['player'], action = e['action'], note = e['note'] ?? '';
    String time = e['clockMs'] is int ? formatClock(e['clockMs']) : '';
    final initial = time;
    String? error;
    final stat = actions.containsKey(action);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: const Text('更正记录'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (stat) ...[
                DropdownButton<int>(
                  isExpanded: true,
                  value: t,
                  items: [
                    for (int i = 0; i < 2; i++)
                      DropdownMenuItem(value: i, child: Text(teams[i])),
                  ],
                  onChanged: (v) => update(() {
                    t = v!;
                    who = unassigned;
                  }),
                ),
                DropdownButton<String>(
                  isExpanded: true,
                  value: who,
                  items: [
                    for (final n in {...players[t], unassigned, who})
                      DropdownMenuItem(value: n, child: Text(n)),
                  ],
                  onChanged: (v) => update(() => who = v!),
                ),
                DropdownButton<String>(
                  isExpanded: true,
                  value: action,
                  items: [
                    for (final a in actions.keys)
                      DropdownMenuItem(value: a, child: Text(a)),
                  ],
                  onChanged: (v) => update(() => action = v!),
                ),
                DropdownButton<int>(
                  isExpanded: true,
                  value: p,
                  items: [
                    for (int i = 1; i <= period; i++)
                      DropdownMenuItem(value: i, child: Text(court.label(i))),
                  ],
                  onChanged: (v) => update(() => p = v!),
                ),
                TextFormField(
                  initialValue: time,
                  decoration: InputDecoration(
                    labelText: '剩余时间（分:秒）',
                    errorText: error,
                  ),
                  onChanged: (v) => time = v.trim(),
                ),
              ] else
                Text('${teams[t]} · $action'),
              TextFormField(
                initialValue: note,
                decoration: const InputDecoration(labelText: '备注'),
                onChanged: (v) => note = v.trim(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('删除'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (court.school &&
                    (action == '进攻超时' ||
                        p > period ||
                        foulActions.contains(action) &&
                            (who == unassigned ||
                                (action != e['action'] ||
                                    who != e['player'] ||
                                    t != e['team'] ||
                                    p != e['period'])))) {
                  update(() => error = '犯规请删除后重新判罚，联赛无进攻超时');
                  return;
                }
                if (stat &&
                    time != '' &&
                    (time != initial || p != e['period']) &&
                    (parseTime(time) ?? 9999999) >
                        court.minutesFor(p) * 60000) {
                  update(() => error = '请核对分秒或本节时长');
                  return;
                }
                Navigator.pop(ctx, 'save');
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (result == 'delete' &&
        !await ask(
          '删除这条记录？',
          '${teams[e["team"]]} · ${e["player"]} · ${e["action"]}\n比分与统计将重新计算。',
          yes: '确认删除',
        )) {
      return;
    }
    if (!mounted) return;
    change(() {
      redo.clear();
      if (result == 'delete') {
        events.remove(e);
        if (e['breakEnd'] != null && e['breakEnd'] == court.breakEnd) {
          court.endBreak();
        }
      } else {
        e.addAll({
          'team': t,
          'player': who,
          'action': action,
          'points': actions[action] ?? 0,
          'period': p,
          'edited': true,
          if (time != initial) 'clockMs': parseTime(time),
        });
        if (note == '') {
          e.remove('note');
        } else {
          e['note'] = note;
        }
      }
    });
    if (result == 'save') afterRecord(e);
  }
}

extension _Transfer on _GameState {
  Future<void> copyMatch() async {
    if (clock.runningAt(nowMs) || court.breakEnd != null) {
      hint('请先停表并结束暂停或休息，再复制本场备份');
      return;
    }
    if (!await ask(
      '复制本场备份？',
      '备份包含名单、计时、记录和候选。请只交给接手的裁判。换机前确认各机位均已发送，换机后重新连接。',
      yes: '复制',
    )) {
      return;
    }
    try {
      final data = makeTransfer(activeMatch(), nowMs);
      if (utf8.encode(data).length > 800000) {
        hint('比赛过大，请使用本机存档');
        return;
      }
      await Clipboard.setData(ClipboardData(text: data));
      hint('本场备份已复制，请在接手机上粘贴并核对比分');
    } catch (_) {
      hint('复制失败，本场仍保留在手机内');
    }
  }

  Future<void> importMatch() async {
    if (hasMatch || finishing || lan.pin != null) {
      hint('请先存档当前比赛并停止接收，防止覆盖数据');
      return;
    }
    final text = await input('粘贴比赛备份 JSON', lines: 5);
    if (!mounted || text == null) return;
    late Event data;
    try {
      data = parseTransfer(text);
    } on FormatException {
      hint('备份无效或不完整，未修改比赛');
      return;
    }
    final c = Court.fromMatch(data);
    final b = boardSnapshot(
      c,
      data['period'],
      data['teams'],
      data['events'],
      nowMs,
    );
    final yes = await ask(
      '核对接续比赛',
      '${b["teams"][0]}  ${b["scores"][0]} : ${b["scores"][1]}  ${b["teams"][1]}\n${b["period"]} · ${formatClock(b["time"])} · ${data["events"].length} 条记录\n原裁判机请保持停表。接续后需重新启动热点接收。',
      yes: '接续比赛',
    );
    if (yes && !hasMatch && lan.pin == null) {
      change(() => restore({...data, 'history': history}));
      hint('已接续，请核对比赛表和场上阵容');
    }
  }
}

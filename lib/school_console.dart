part of 'main.dart';

extension _SchoolConsole on _GameState {
  bool get canClose =>
      School.finalScore(period, clock.remainingAt(nowMs), score(0), score(1));
  bool out(int t, String name) => School.excluded(teamBox(t, name: name));
  bool readyFive(int t) {
    final on = lineup(events, t);
    return on.toSet().length == 5 &&
        on.every((n) => players[t].contains(n) && !out(t, n));
  }

  String get reviewLines => [
    for (int p = 1; p <= period; p++)
      '${court.label(p)}　${teamBox(0, p: p).points} – ${teamBox(1, p: p).points}　队犯 ${teamBox(0, p: p).fouls}/${teamBox(1, p: p).fouls}　暂停 ${teamBox(0, p: p).count("球队暂停")}/${teamBox(1, p: p).count("球队暂停")}',
  ].join('\n');

  Future<void> schoolClock() async {
    if (finishing) return;
    if (!court.checkedIn) {
      if (!readyFive(0) || !readyFive(1) || players.any((r) => r.length < 6)) {
        hint('双方各选 5 名首发，至少留 1 名替补值记录台');
        return;
      }
      if (!await ask(
        '开赛前核对',
        '双方队长、首发、替补已到位。各队指定一名场下替补，分别记分、计时。\n\n已核对裁判中立、场地篮架、比赛用球及穿戴安全，老师已确认赛制。\n\n${teams[court.swapped ? 1 : 0]} 攻 A 篮，${teams[court.swapped ? 0 : 1]} 攻 B 篮。',
        yes: '确认并开表',
      )) {
        return;
      }
      change(() {
        court.checkedIn = true;
        court.toggle(nowMs);
      });
      return;
    }
    if (clock.runningAt(nowMs)) {
      change(() {
        court.settle(nowMs);
        append(makeEvent('场地中断', who: unassigned, note: '裁判特别停表'));
      });
      return;
    }
    if (court.breakEnd != null) {
      if (court.between) {
        if (court.rest(nowMs) > 0) {
          hint('请等休息倒计时结束');
          return;
        }
        change(() {
          court.next(++period, nowMs);
          player = null;
          redo.clear();
        });
        return;
      }
      if (court.rest(nowMs) > 0 &&
          !await ask('提前结束暂停？', '请确认主裁已示意恢复比赛。', yes: '结束暂停')) {
        return;
      }
    }
    if (clock.remainingAt(nowMs) == 0) {
      if (canClose) {
        await finishMatch();
        return;
      }
      final seconds = School.restSeconds(period);
      final pending = School.pendingThrows(events, period);
      if (!await ask(
        '${court.label(period)} 核对',
        '${teams[0]}  ${score(0)} – ${score(1)}  ${teams[1]}\n$reviewLines\n${pending == null ? "" : "还有待核对罚球，请先确认已处理。"}\n休息 ${seconds ~/ 60} 分钟后进入${court.label(period + 1)}（${court.minutesFor(period + 1)} 分钟）。${period == 1 || period == 3 ? "双方换边。" : ""}${period >= 4 ? "如须清场，请取消并报老师及组委会。" : ""}',
        yes: '核对并休息',
      )) {
        return;
      }
      change(() {
        court.between = true;
        court.startBreak(
          period == 2
              ? '中场休息'
              : period >= 4
              ? '加时前休息'
              : '节间休息',
          seconds,
          nowMs,
        );
        redo.clear();
      });
      return;
    }
    if (!readyFive(0) || !readyFive(1)) {
      hint('请先完成换人，双方各 5 名合资格球员');
      return;
    }
    change(() {
      court.endBreak();
      court.toggle(nowMs);
    });
  }

  Future<void> schoolTime() async {
    if (!court.checkedIn || clock.runningAt(nowMs) || court.breakEnd != null) {
      hint('请在比赛停表后校时，暂停和休息期间不可校时');
      return;
    }
    final before = formatClock(clock.remainingAt(nowMs));
    final s = await input('${court.label(period)} 校时 · 分:秒', initial: before);
    if (!mounted || s == null || s == before) return;
    final ms = parseTime(s);
    if (ms == null || ms > court.minutesFor(period) * 60000) {
      hint('时间超出本节范围');
      return;
    }
    if (!await ask('与计时员核对', '$before → ${formatClock(ms)}')) return;
    change(() {
      court.setTime(period, ms, nowMs);
      append(
        makeEvent(
          '裁判复核',
          who: unassigned,
          note: '校时 $before → ${formatClock(ms)}',
        ),
      );
    });
  }

  Future<void> schoolTimeout(int t) async {
    if (!court.checkedIn ||
        court.breakEnd != null ||
        clock.remainingAt(nowMs) == 0) {
      hint('当前不能申请暂停');
      return;
    }
    if (School.used(events, t, period) > 0) {
      hint('${School.phaseName(period)}暂停已用完');
      return;
    }
    if (!await ask(
      '${teams[t]} · 暂停 60 秒',
      '${School.phaseName(period)}仅一次。队长、教练或指定代表申请，死球后由主裁批准。',
      yes: '批准并停表',
    )) {
      return;
    }
    if (clock.remainingAt(nowMs) == 0 || court.breakEnd != null) return;
    change(() {
      court.startBreak('${teams[t]} 暂停', 60, nowMs);
      append(
        makeEvent('球队暂停', side: t, who: unassigned)
          ..['breakEnd'] = court.breakEnd,
      );
    });
  }

  bool accepts(int t, String name, String a, int p) {
    if (!court.checkedIn || court.between || p != period || a == '进攻超时') {
      hint('请核对节次与比赛状态，联赛不使用进攻钟');
      return false;
    }
    if (name != unassigned &&
        (out(t, name) ||
            (!lineup(events, t).contains(name) && !foulActions.contains(a)))) {
      hint('请核对球员资格与在场阵容');
      return false;
    }
    return true;
  }

  Future<bool> schoolFoul(Event e) async {
    final int t = e['team'];
    String? who = e['player'] == unassigned ? null : e['player'];
    String type = e['action'], shot = '';
    final n = teamBox(t, p: period).fouls + 1;
    final on = lineup(events, t);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${teams[t]} · 本节第 $n 犯',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final name in [
                      ...on,
                      ...players[t].where((s) => !on.contains(s)),
                    ])
                      ChoiceChip(
                        label: Text(
                          '${on.contains(name) ? "" : "替补 "}$name · ${teamBox(t, name: name).fouls}犯',
                        ),
                        selected: who == name,
                        onSelected: out(t, name)
                            ? null
                            : (_) => update(() => who = name),
                      ),
                  ],
                ),
                const Divider(),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final a in foulActions)
                      ChoiceChip(
                        label: Text(a == '犯规' ? '普通犯规' : a),
                        selected: a == type,
                        onSelected: (_) => update(() => type = a),
                      ),
                  ],
                ),
                if (type == '投篮犯规')
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final s in School.shots)
                        ChoiceChip(
                          label: Text(s),
                          selected: s == shot,
                          onSelected: (_) => update(() => shot = s),
                        ),
                    ],
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    School.penalty(type, n, shot),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                FilledButton(
                  onPressed: who == null || (type == '投篮犯规' && shot.isEmpty)
                      ? null
                      : () => Navigator.pop(ctx, true),
                  child: Text(
                    who == null
                        ? '请选择犯规球员'
                        : '确认 $who · 第 ${teamBox(t, name: who).fouls + 1} 犯',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (ok != true || !mounted || who == null) return false;
    final personal = teamBox(t, name: who).fouls + 1;
    final note = [
      if (personal >= 5 || type == '取消资格犯规')
        '立即换下'
      else if (personal == 4)
        '个人 4 犯，通知队长',
      if (n == 4) '队犯 4 次，提醒双方',
      if (type == '投篮犯规') shot,
      School.penalty(type, n, shot),
    ].join(' · ');
    e.addAll({
      if (type == '投篮犯规') 'shotResult': shot,
      'action': type,
      'player': who,
      'note': note,
    });
    change(() => append(e));
    HapticFeedback.mediumImpact();
    hint('$who $personal 犯 · $note');
    return true;
  }

  Future<void> schoolExtras(int t) async {
    final time = nowMs;
    String who = unassigned;
    final a = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${teams[t]} · 选人记账',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final name in [unassigned, ...lineup(events, t)])
                      ChoiceChip(
                        label: Text(name == unassigned ? '全队' : name),
                        selected: name == who,
                        onSelected: out(t, name)
                            ? null
                            : (_) => update(() => who = name),
                      ),
                  ],
                ),
                const Divider(),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in [
                      ...quickActions,
                      '前场篮板',
                      '后场篮板',
                      '被犯规',
                      '争球',
                    ])
                      OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, s),
                        child: Text(s),
                      ),
                  ],
                ),
                const Divider(),
                const Text('违例一般由对方掷球。干扰球由主裁核分，故意拖延先警告。'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in violations.where((s) => s != '进攻超时'))
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, s),
                        child: Text(s),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || a == null) return;
    record(a, side: t, who: who, time: time);
  }

  void pickSide(int t, VoidCallback action) {
    refresh(() {
      team = t;
      player = null;
    });
    action();
  }

  Widget schoolSetup() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('赛前准备', style: Theme.of(context).textTheme.headlineSmall),
      const Text('4 × 10 分钟连续计时　·　每半场 1 次暂停'),
      if (league == null && !hasMatch)
        TextButton.icon(
          onPressed: openLeague,
          icon: const Icon(Icons.link),
          label: const Text('从联赛官网导入赛程和名单'),
        ),
      for (int t = 0; t < 2; t++) ...[
        const Divider(height: 26),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(teams[t]),
          subtitle: Text(
            '名单 ${players[t].length} 人　首发 ${lineup(events, t).length}/5',
          ),
          trailing: league == null
              ? IconButton(
                  onPressed: () => renameTeam(t),
                  icon: const Icon(Icons.edit_outlined),
                )
              : null,
        ),
        if (lineup(events, t).isNotEmpty) Text(lineup(events, t).join('、')),
        Row(
          children: [
            if (league == null)
              Expanded(
                child: TextButton(
                  onPressed: () => pickSide(t, bulk),
                  child: const Text('添加名单'),
                ),
              ),
            Expanded(
              child: OutlinedButton(
                onPressed: () => pickSide(t, lineupPicker),
                child: const Text('选首发'),
              ),
            ),
          ],
        ),
        if (league == null && players[t].isNotEmpty)
          ExpansionTile(
            title: const Text('更正名单'),
            children: [
              for (final n in players[t])
                ListTile(
                  title: Text(n),
                  onTap: () => pickSide(t, () => editPlayer(n)),
                ),
            ],
          ),
      ],
      const Divider(height: 24),
      const Text('各队留一名替补在记录台，分别负责记分、计时。'),
      if (league == null)
        TextButton(
          onPressed: () async {
            if (hasMatch && !await ask('退出赛前准备？', '保留名单与首发，切换到普通记分模式。')) return;
            change(() {
              court = Court();
            });
          },
          child: const Text('返回普通记分'),
        ),
    ],
  );

  Widget schoolTeam(int t) {
    final n = teamBox(t, p: period).fouls,
        used = School.used(events, t, period);
    final color = t == 0 ? courtBlue : const Color(0xff903921);
    final active = !court.between;
    Widget add(String label, String a, {double height = 52}) => FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: Size(0, height),
        padding: EdgeInsets.zero,
        backgroundColor: color,
      ),
      onPressed: active ? () => record(a, side: t, who: unassigned) : null,
      child: Text(
        label,
        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
      ),
    );
    Widget key(String label, VoidCallback? f) => OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        minimumSize: const Size(0, 48),
      ),
      onPressed: f,
      child: Text(label, textAlign: TextAlign.center),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          teams[t],
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        Text(
          '${score(t)}',
          textAlign: TextAlign.center,
          style: digits.copyWith(fontSize: 50, color: ink, height: 1.17),
        ),
        Text(
          '攻 ${(t == 0) != court.swapped ? "A" : "B"}　队犯 $n${n >= 5
              ? " · 满"
              : n == 4
              ? " · 提醒"
              : ""}',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: n >= 4 ? const Color(0xffaf310e) : courtMuted,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        add('+2', '两分命中', height: 62),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: add('+3', '三分命中')),
            const SizedBox(width: 6),
            Expanded(child: add('+1', '罚球命中')),
          ],
        ),
        const SizedBox(height: 6),
        key('犯规', active ? () => record('犯规', side: t, who: unassigned) : null),
        const SizedBox(height: 5),
        key(
          used == 0 ? '暂停 · 余 1' : '暂停已用',
          used == 0 && court.breakEnd == null && clock.remainingAt(nowMs) > 0
              ? () => timeout(t)
              : null,
        ),
        Row(
          children: [
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: active ? () => schoolExtras(t) : null,
                child: const Text('选人记账'),
              ),
            ),
            TextButton(
              onPressed: () => pickSide(t, lineupPicker),
              child: const Text('换人'),
            ),
          ],
        ),
      ],
    );
  }

  Widget schoolPanel() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: !court.checkedIn
          ? schoolSetup()
          : ValueListenableBuilder(
              valueListenable: ticks,
              builder: (_, _, _) {
                final left = clock.remainingAt(nowMs);
                final breaking = court.breakEnd != null;
                final last = events.lastOrNull;
                final ft = court.between
                    ? null
                    : School.pendingThrows(events, period);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  children: [
                    if (_saveWarning)
                      TextButton(
                        onPressed: () => change(() {}),
                        child: const Text('保存失败 · 点此重试'),
                      ),
                    Material(
                      color: ink,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        onTap: rules,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 14,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      court.label(period),
                                      style: digits.copyWith(fontSize: 18),
                                    ),
                                    Text(
                                      breaking
                                          ? '比赛表 ${formatClock(left)}'
                                          : clock.runningAt(nowMs)
                                          ? '连续计时'
                                          : left == 0
                                          ? '本节结束'
                                          : '已停表',
                                      style: const TextStyle(color: homeTint),
                                    ),
                                  ],
                                ),
                              ),
                              Flexible(
                                flex: 2,
                                child: FittedBox(
                                  child: Column(
                                    children: [
                                      if (breaking)
                                        Text(
                                          court.breakLabel ?? '休息',
                                          style: const TextStyle(
                                            color: Colors.white,
                                          ),
                                        ),
                                      Text(
                                        formatClock(
                                          breaking ? court.rest(nowMs) : left,
                                        ),
                                        style: digits.copyWith(
                                          fontSize: 42,
                                          color: courtGold,
                                          height: 1.15,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    for (int t = 0; t < 2; t++)
                      if (!readyFive(t))
                        FilledButton(
                          onPressed: () => pickSide(t, lineupPicker),
                          child: Text(
                            '${teams[t]} · ${lineup(events, t).where((n) => out(t, n)).join("、")} 立即换下',
                          ),
                        ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: schoolTeam(0)),
                        const SizedBox(width: 14),
                        Expanded(child: schoolTeam(1)),
                      ],
                    ),
                    if (ft != null)
                      Material(
                        color: const Color(0xfffff5d7),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${teams[ft.team]} · 待罚 ${ft.left} 球',
                                ),
                              ),
                              TextButton(
                                onPressed: () => record(
                                  '罚球命中',
                                  side: ft.team,
                                  who: unassigned,
                                ),
                                child: const Text('罚进'),
                              ),
                              TextButton(
                                onPressed: () => record(
                                  '罚球未中',
                                  side: ft.team,
                                  who: unassigned,
                                ),
                                child: const Text('罚失'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (last != null)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                        ),
                        dense: true,
                        title: Text(
                          '${teams[last["team"]]} · ${last["player"] == unassigned ? "" : '${last["player"]} · '}${last["action"]}',
                        ),
                        subtitle: last["note"] == null
                            ? null
                            : Text(last["note"]),
                        trailing: const Icon(Icons.history),
                        onTap: logbook,
                      ),
                    Wrap(
                      alignment: WrapAlignment.spaceEvenly,
                      children: [
                        TextButton(
                          onPressed: floorMenu,
                          child: const Text('球权与换边'),
                        ),
                        TextButton(
                          onPressed: schoolGuide,
                          child: const Text('判罚速查'),
                        ),
                        TextButton(
                          onPressed: incident,
                          child: const Text('事件记录'),
                        ),
                        TextButton(
                          onPressed: logbook,
                          child: const Text('核对与更正'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
    ),
  );

  Future<void> incident() async {
    final note = await input('重要事件 · 受伤、冲突、清场或交接', lines: 3);
    if (note == null || note.isEmpty || !mounted) return;
    change(() => append(makeEvent('其他备注', who: unassigned, note: note)));
  }

  void schoolGuide() => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('临场速查'),
      content: const Text(
        '踩线或无法确认三分时按两分。罚球命中得一分。\n\n普通犯规、出界、罚球、发球不停表。不设进攻钟，故意拖延先警告。\n\n队犯第 4 次通知双方，第 5 次起普通防守犯规罚两球。个人 4 犯提醒，5 犯或取消资格立即换下。\n\n除批准暂停外，伤情、安全、冲突、设备或特殊情况用特别停表。记录台交接须核对比分、犯规和时间。\n\n若学校要求 17:40 清场，届时停赛并报老师和组委会。保留现场记录，不自行定胜负。\n\n赛后申诉由队长 24 小时内书面提出，组委会 48 小时内回复。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('返回'),
        ),
      ],
    ),
  );

  Widget schoolBottom() => SafeArea(
    minimum: const EdgeInsets.fromLTRB(10, 6, 10, 8),
    child: ValueListenableBuilder(
      valueListenable: ticks,
      builder: (_, _, _) {
        final running = clock.runningAt(nowMs);
        final label = !court.checkedIn
            ? '核对并开赛'
            : court.between
            ? (court.rest(nowMs) > 0 ? '休息中' : '进入${court.label(period + 1)}')
            : court.breakEnd != null
            ? '恢复比赛'
            : running
            ? '特别停表'
            : clock.remainingAt(nowMs) > 0
            ? '开表'
            : canClose
            ? '核对完赛'
            : '节末核对';
        return Row(
          children: [
            if (court.checkedIn)
              IconButton(
                tooltip: '撤销上一条',
                onPressed: events.isEmpty || finishing ? null : undoLast,
                icon: const Icon(Icons.undo),
              ),
            Expanded(
              child: FilledButton(
                onPressed: finishing || court.between && court.rest(nowMs) > 0
                    ? null
                    : schoolClock,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 54),
                  backgroundColor: running ? courtGold : ink,
                  foregroundColor: running ? ink : Colors.white,
                ),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            if (court.checkedIn)
              IconButton(
                tooltip: '语音录入',
                onPressed: finishing || court.between ? null : listen,
                icon: const Icon(Icons.mic_outlined),
              ),
          ],
        );
      },
    ),
  );
}

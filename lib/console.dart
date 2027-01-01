part of 'main.dart';

extension _Console on _GameState {
  Widget panel() {
    final on = lineup(events, team);
    final roster = [...on, ...players[team].where((n) => !on.contains(n))];
    final selected = player == null ? null : teamBox(team, name: player);
    final pending = events
        .where((e) => e['player'] == unassigned && e['points'] > 0)
        .length;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 28),
          children: [
            if (!hasMatch)
              FilledButton.icon(
                onPressed: () => change(() {
                  court = Court.league();
                }),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                icon: const Icon(Icons.sports_basketball_outlined),
                label: const Text('联赛主裁模式'),
              ),
            if (_saveWarning)
              TextButton.icon(
                onPressed: () => change(() {}),
                icon: const Icon(Icons.warning_amber),
                label: const Text('保存失败 · 保持应用打开并点此重试'),
              ),
            ValueListenableBuilder(
              valueListenable: ticks,
              builder: (_, _, _) => Scoreboard(
                data: board(),
                onTeam: renameTeam,
                onTime: rules,
                onNext: nextPeriod,
                onFloor: floorMenu,
                onToggle: toggle,
                onLock: lockBoard,
                onBreak: toggle,
                onShot: court.shotEnabled
                    ? (short) => change(
                        () => court.resetShot(
                          short ? court.shortSec : court.shotSec,
                          nowMs,
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      for (int i = 0; i < 2; i++)
                        ButtonSegment(
                          value: i,
                          label: Text(
                            teams[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    selected: {team},
                    onSelectionChanged: (set) => refresh(() {
                      team = set.first;
                      player = null;
                    }),
                    style: ButtonStyle(
                      shape: const WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(6)),
                        ),
                      ),
                      side: const WidgetStatePropertyAll(
                        BorderSide(color: courtLine),
                      ),
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 4),
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? ink
                            : Colors.white,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? Colors.white
                            : ink,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: lineupPicker,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('换人'),
                ),
                PopupMenuButton<Object>(
                  tooltip: '名单管理',
                  icon: const Icon(Icons.groups_outlined),
                  onSelected: (v) {
                    if (v == 'add') addPlayer();
                    if (v == 'bulk') bulk();
                    if (v == 'team') renameTeam(team);
                    if (v == 'line') lineupPicker();
                    if (v == 'edit') editPlayer(player!);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'add', child: Text('添加球员')),
                    const PopupMenuItem(value: 'bulk', child: Text('批量录入名单')),
                    const PopupMenuItem(value: 'team', child: Text('修改队名')),
                    const PopupMenuItem(
                      value: 'line',
                      child: Text('设置首发 / 换人'),
                    ),
                    PopupMenuItem(
                      value: 'edit',
                      enabled: player != null,
                      child: const Text('编辑所选球员'),
                    ),
                  ],
                ),
              ],
            ),
            if (roster.isEmpty)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: addPlayer,
                      icon: const Icon(Icons.person_add_alt, size: 18),
                      label: const Text('添加球员'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: bulk,
                      child: const Text('批量录入'),
                    ),
                  ),
                ],
              )
            else
              SizedBox(
                height: 54,
                child: LayoutBuilder(
                  builder: (_, bounds) => ListView.separated(
                    key: ValueKey(team),
                    scrollDirection: Axis.horizontal,
                    itemCount: roster.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      if (i == roster.length) {
                        return IconButton(
                          onPressed: addPlayer,
                          tooltip: '添加球员',
                          icon: const Icon(Icons.person_add_alt),
                        );
                      }
                      final name = roster[i], box = teamBox(team, name: name);
                      final number = jerseyOnRoster(name);
                      if (roster.length >= 4 && number != null) {
                        final selected = player == name;
                        final out = box.disqualified(court.foulLimit);
                        return SizedBox(
                          width: ((bounds.maxWidth - 24) / 5).clamp(48, 92),
                          child: Semantics(
                            label: name,
                            selected: selected,
                            button: true,
                            child: Material(
                              color: selected
                                  ? courtGold
                                  : on.isNotEmpty && !on.contains(name)
                                  ? const Color(0xfff2f5f8)
                                  : Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                                side: BorderSide(
                                  color: selected ? ink : courtLine,
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () => refresh(
                                  () => player = selected ? null : name,
                                ),
                                onLongPress: () => editPlayer(name),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          number,
                                          style: digits.copyWith(
                                            color: out
                                                ? Colors.red.shade900
                                                : ink,
                                            fontSize: 21,
                                            height: 1.12,
                                          ),
                                        ),
                                        Text(
                                          out
                                              ? '请核对'
                                              : box.fouls > 0
                                              ? '${box.fouls} 犯'
                                              : on.contains(name)
                                              ? '在场'
                                              : on.isEmpty
                                              ? '球员'
                                              : '替补',
                                          style: TextStyle(
                                            color: out || box.fouls > 0
                                                ? Colors.red.shade900
                                                : ink,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      return GestureDetector(
                        onLongPress: () => editPlayer(name),
                        child: ChoiceChip(
                          showCheckmark: false,
                          selectedColor: courtGold,
                          selected: player == name,
                          label: Text(
                            '${on.contains(name) ? "● " : ""}$name${box.fouls > 0 ? " · ${box.fouls}犯" : ""}',
                            style: TextStyle(
                              color: box.disqualified(court.foulLimit)
                                  ? Colors.red.shade900
                                  : ink,
                            ),
                          ),
                          onSelected: (v) =>
                              refresh(() => player = v ? name : null),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    selected == null
                        ? '未选球员，先记到球队'
                        : '$player · ${selected.points} 分  ${selected.fouls} 犯${selected.disqualified(court.foulLimit)
                              ? " · 核对离场"
                              : on.isNotEmpty && !on.contains(player)
                              ? " · 替补"
                              : ""}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ink,
                    ),
                  ),
                ),
                TextButton(onPressed: moreActions, child: const Text('更多事件 ›')),
              ],
            ),
            // Keep the familiar shooting and stat keys in the same positions.
            for (var row = 0; row < quickActions.length; row += 3) ...[
              if (row > 0) SizedBox(height: row == 6 ? 10 : 3),
              Row(
                children: [
                  for (final a in quickActions.skip(row).take(3)) ...[
                    if (a != quickActions[row]) const SizedBox(width: 3),
                    Expanded(child: _statKey(a)),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '最近记录',
                    style: TextStyle(
                      fontSize: 17,
                      color: ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (redo.isNotEmpty)
                  IconButton(
                    tooltip: '恢复上一条',
                    onPressed: redoLast,
                    icon: const Icon(Icons.redo),
                  ),
                TextButton(
                  onPressed: logbook,
                  child: Text('全部 ${events.length} 条 ›'),
                ),
              ],
            ),
            if (pending > 0) Text('有 $pending 次得分待补球员，点击记录可更正'),
            if (events.isEmpty) const Text('暂无本场记录'),
            for (final e in events.reversed.take(6))
              eventTile(e, () => editEvent(e)),
          ],
        ),
      ),
    );
  }

  Widget _statKey(String action) {
    final points = actions[action]!;
    final made = points > 0;
    final missed = action.contains('未中');
    final foul = action == '犯规';
    final background = made
        ? courtBlue
        : missed
        ? const Color(0xffe4edf7)
        : const Color(0xfff2f4f7);
    final foreground = made
        ? Colors.white
        : foul
        ? const Color(0xff9c321c)
        : ink;
    return FilledButton(
      onPressed: () => record(action),
      style: FilledButton.styleFrom(
        minimumSize: Size(0, made ? 54 : 48),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        backgroundColor: background,
        foregroundColor: foreground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (made) ...[
              ExcludeSemantics(
                child: Text(
                  '+$points',
                  style: digits.copyWith(fontSize: 20, color: courtGold),
                ),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              action,
              maxLines: 1,
              style: TextStyle(
                fontSize: made ? 14 : 15,
                fontWeight: made || foul ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> renameTeam(int t) async {
    final name = await input('修改队名', initial: teams[t]);
    if (!mounted || name == null || name.isEmpty) return;
    if (name == teams[1 - t]) {
      hint('请设置不同的球队名称');
      return;
    }
    change(() => teams[t] = name);
  }

  Widget bottom() => SafeArea(
    minimum: const EdgeInsets.fromLTRB(12, 6, 12, 8),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: events.isEmpty || finishing ? null : undoLast,
            icon: const Icon(Icons.undo, size: 18),
            label: Text(
              events.isEmpty ? '撤销' : '撤销上一条',
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder(
          valueListenable: ticks,
          builder: (_, _, _) => IconButton.filled(
            tooltip: court.breakEnd != null
                ? '结束暂停'
                : clock.runningAt(nowMs)
                ? '暂停比赛表'
                : '启停比赛表',
            onPressed: finishing ? null : toggle,
            style: IconButton.styleFrom(
              backgroundColor: courtGold,
              foregroundColor: ink,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
              minimumSize: const Size(52, 48),
            ),
            icon: Icon(
              court.breakEnd != null
                  ? Icons.stop
                  : clock.runningAt(nowMs)
                  ? Icons.pause
                  : Icons.play_arrow,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: FilledButton.icon(
            onPressed: finishing ? null : listen,
            icon: const Icon(Icons.mic_none_rounded, size: 18),
            label: const FittedBox(child: Text('一句话录入', maxLines: 1)),
            style: FilledButton.styleFrom(
              backgroundColor: ink,
              minimumSize: const Size.fromHeight(48),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
        ),
      ],
    ),
  );
}

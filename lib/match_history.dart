import 'package:flutter/material.dart';

import 'match_clock.dart';
import 'courtside.dart';
import 'csv_export.dart';

import 'package:file_saver/file_saver.dart';

import 'video_evidence.dart';

String eventSource(Object? source) => switch (source) {
  'voice' => '语音',
  'remote' || 'marker' => '机位人工标记',
  'camera' => '机位 AI · 人工确认',
  'video' => '录像复核',
  _ => '手动',
};

class PlayerStatsSection extends StatelessWidget {
  const PlayerStatsSection({
    super.key,
    required this.teams,
    required this.players,
    required this.events,
    required this.elapsed,
    required this.period,
    required this.court,
  });
  final List<String> teams;
  final List<List<String>> players;
  final List<Event> events;
  final int elapsed, period;
  final Court court;

  @override
  Widget build(BuildContext context) {
    final time = [
      for (int t = 0; t < 2; t++) minutesPlayed(events, t, elapsed),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 34,
            dataRowMinHeight: 30,
            dataRowMaxHeight: 34,
            horizontalMargin: 4,
            columnSpacing: 20,
            columns: [
              for (final col in [
                '比分',
                for (int i = 1; i <= period; i++) court.label(i),
                '总分',
              ])
                DataColumn(label: Text(col)),
            ],
            rows: [
              for (int t = 0; t < 2; t++)
                DataRow(
                  cells: [
                    DataCell(Text(teams[t])),
                    for (int p = 1; p <= period; p++)
                      DataCell(
                        Text(
                          '${Box(events.where((e) => e["team"] == t && e["period"] == p)).points}',
                        ),
                      ),
                    DataCell(
                      Text(
                        '${Box(events.where((e) => e["team"] == t)).points}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        for (int t = 0; t < 2; t++) ...[
          const Divider(),
          Text(teams[t], style: Theme.of(context).textTheme.titleMedium),
          _summary(t, null, null),
          for (final name in [
            ...players[t],
            if (events.any(
              (e) =>
                  e['team'] == t &&
                  e['player'] == unassigned &&
                  actionPoints.containsKey(e['action']),
            ))
              unassigned,
          ])
            _summary(t, name, time[t][name]),
        ],
      ],
    );
  }

  Widget _summary(int team, String? who, int? ms) {
    final box = Box(
      events.where(
        (e) => e['team'] == team && (who == null || e['player'] == who),
      ),
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      title: Text(
        '${who ?? "全队"}   ${box.points} 分${ms == null ? "" : " · ${playingTime(ms)}"}',
      ),
      subtitle: Text(
        '${box.rebounds} 篮板　${box.count("助攻")} 助攻　${box.fouls} 犯规',
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '${box.shots("两分")}　${box.shots("三分")}　${box.shots("罚球")}\n'
            '前板 ${box.count("前场篮板")}　后板 ${box.count("后场篮板")}　抢断 ${box.count("抢断")}　盖帽 ${box.count("盖帽")}　失误 ${box.turnovers}\n'
            '技术犯规 ${box.count("技术犯规")}　违体 ${box.count("违体犯规")}　被犯规 ${box.count("被犯规")}',
          ),
        ),
      ],
    );
  }
}

String _finishedLabel(Map<String, dynamic> match) {
  final date = DateTime.tryParse(match['finishedAt'] as String? ?? '')
      ?.toLocal();
  if (date == null) return '已完赛';
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
}

class MatchHistoryPage extends StatelessWidget {
  const MatchHistoryPage({
    super.key,
    required this.matches,
    required this.onReuse,
  });
  final Future<bool> Function(Event, bool) onReuse;

  final List<Map<String, dynamic>> matches;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('比赛历史')),
    body: matches.isEmpty
        ? const Center(child: Text('完赛存档后，比赛会出现在这里。'))
        : ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: matches.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) {
              final match = matches[index];
              final teams = List<String>.from(match['teams'] as List);
              final scores = List<int>.from(match['scores'] as List);
              return ListTile(
                title: Text(
                  '${teams[0]}  ${scores[0]} : ${scores[1]}  ${teams[1]}',
                ),
                subtitle: Text(
                  '${Court.fromMatch(match).title} ${_finishedLabel(match)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        _ArchivedMatchPage(match: match, onReuse: onReuse),
                  ),
                ),
              );
            },
          ),
  );
}

class _ArchivedMatchPage extends StatelessWidget {
  const _ArchivedMatchPage({required this.match, required this.onReuse});
  final Future<bool> Function(Event, bool) onReuse;

  final Map<String, dynamic> match;

  @override
  Widget build(BuildContext context) {
    final teams = List<String>.from(match['teams'] as List);
    final scores = List<int>.from(match['scores'] as List);
    final players = (match['players'] as List)
        .map((row) => List<String>.from(row))
        .toList();
    final events = (match['events'] as List).cast<Map<String, dynamic>>();
    final court = Court.fromMatch(match);
    final pending = (match['candidates'] as List?)?.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('比赛详情'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'resume' || value == 'reuse') {
                final resume = value == 'resume';
                final yes = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: Text(resume ? '从副本继续比赛？' : '用相同名单开新场？'),
                    content: Text(
                      resume ? '保留原存档。可以继续比赛、更正记录及核对候选。' : '复用队名、球员和赛制，比分清零。',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('确认'),
                      ),
                    ],
                  ),
                );
                if (yes == true &&
                    context.mounted &&
                    await onReuse(match, resume) &&
                    context.mounted) {
                  Navigator.popUntil(context, (r) => r.isFirst);
                }
                return;
              }
              try {
                final summary = value == 'players';
                await FileSaver.instance.saveAs(
                  name: summary ? '完赛球员统计' : '完赛事件',
                  fileExtension: 'csv',
                  mimeType: MimeType.csv,
                  bytes: summary
                      ? playerSummaryCsv(
                          teams,
                          players,
                          events,
                          elapsed: court.playedBase,
                        )
                      : eventCsv(teams, events),
                );
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('导出失败，请重试')));
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'reuse', child: Text('复用名单开新场')),
              PopupMenuItem(value: 'resume', child: Text('从副本继续比赛')),
              PopupMenuItem(value: 'players', child: Text('导出球员统计 CSV')),
              PopupMenuItem(value: 'events', child: Text('导出比赛事件 CSV')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            '${teams[0]}  ${scores[0]} : ${scores[1]}  ${teams[1]}',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            '${court.title} ${_finishedLabel(match)} · ${court.label(match["period"])}',
          ),
          if (pending > 0) Text('存档时有 $pending 条候选未入账'),
          const SizedBox(height: 20),
          Text('球员数据', style: Theme.of(context).textTheme.titleLarge),
          PlayerStatsSection(
            teams: teams,
            players: players,
            events: events,
            elapsed: court.playedBase,
            period: match["period"],
            court: court,
          ),
          const Divider(height: 32),
          Text('比赛事件', style: Theme.of(context).textTheme.titleLarge),
          if (events.isEmpty) const Text('暂无事件'),
          for (final event in events.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${teams[event['team'] as int]} · ${event['player']} · ${event['action']}',
              ),
              subtitle: Text(
                '${court.label(event["period"])}'
                '${event['clockMs'] is int ? ' · ${formatClock(event['clockMs'] as int)}' : ''}'
                ' · ${eventSource(event['source'])}'
                '${event["edited"] == true ? " · 已更正" : ""}${event["note"] == null ? "" : " · ${event["note"]}"}'
                '${event['videoTimeMs'] is int ? ' · 录像 ${videoTime(event['videoTimeMs'] as int)}' : ''}',
              ),
            ),
        ],
      ),
    );
  }
}

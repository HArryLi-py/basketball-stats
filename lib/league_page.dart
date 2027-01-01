import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'courtside.dart';
import 'league.dart';
import 'scoreboard.dart' show courtBlue, courtMuted, ink;

class LeaguePage extends StatefulWidget {
  const LeaguePage({
    super.key,
    required this.sync,
    required this.active,
    required this.blocked,
    required this.pending,
    required this.onImport,
    required this.onConnect,
  });
  final LeagueSync sync;
  final Event? active;
  final bool blocked;
  final List<Event> Function() pending;
  final bool Function(LeagueFixture) onImport;
  final void Function(LeagueApi) onConnect;
  @override
  State<LeaguePage> createState() => _LeaguePageState();
}

class _LeaguePageState extends State<LeaguePage> {
  late final address = TextEditingController(
    text:
        widget.active?['base'] ??
        widget.sync.base?.toString() ??
        widget.pending().firstOrNull?['league']['base'] ??
        leagueEndpoint,
  );
  final token = TextEditingController();
  bool busy = false;
  bool reveal = false;
  String? error;

  @override
  void dispose() {
    address.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (widget.sync.base != null) {
        await widget.sync.reloadSchedule();
        return;
      }
      final api = LeagueApi(address.text, token.text.trim());
      if (widget.active != null &&
          widget.active!['base'] != api.base.toString()) {
        throw const FormatException('本场只能连接导入时的网站');
      }
      final items = await api.schedule();
      if (!mounted) return;
      token.clear();
      reveal = false;
      address.text = api.base.toString();
      widget.onConnect(api);
      widget.sync.schedule = items;
    } catch (e) {
      if (mounted) {
        error = e is FormatException ? e.message : '无法读取赛程，请确认接口地址和网络。';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(LeagueFixture f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('核对两队名单'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(f.title),
            const SizedBox(height: 12),
            for (int i = 0; i < 2; i++) ...[
              Text(
                (i == 0 ? '主队 · ' : '客队 · ') + f.teams[i],
                style: Theme.of(c).textTheme.titleSmall,
              ),
              Text(f.players[i].keys.join('、')),
              const SizedBox(height: 12),
            ],
            const Text('导入后会同步本场比分、节次和计时。完赛存档时上传球员统计。请另行确认首发阵容与赛制。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('导入并同步'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      if (widget.onImport(f)) {
        Navigator.pop(context);
      } else {
        setState(() => error = '当前已有比赛、正在接收机位或本场已存档，无法重复导入。');
      }
    }
  }

  Widget _fixtureRow(LeagueFixture f) {
    final local = DateTime.parse(f.start).toLocal();
    final stamp = local.toString();
    return Column(
      children: [
        const Divider(height: 1),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  stamp.substring(5, 10).replaceAll('-', '.'),
                  style: const TextStyle(
                    fontSize: 16,
                    color: ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  stamp.substring(11, 16),
                  style: const TextStyle(color: courtMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          title: Text(
            f.teams.join('  vs  '),
            style: const TextStyle(color: ink, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(f.title.replaceFirst('剑高篮球联赛 · ', '')),
          trailing: const Icon(Icons.chevron_right, size: 20, color: courtBlue),
          onTap: busy ? null : () => confirm(f),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('剑高篮球联赛')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: widget.sync,
        builder: (c, _) {
          final online = widget.sync.base != null;
          final pending = widget.pending();
          final theme = Theme.of(context);
          final sync = widget.sync;
          final receipt = sync.lastReceipt;
          final warning = sync.error != null || error != null;
          return ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(18),
            children: [
              Row(
                children: [
                  Icon(
                    warning
                        ? Icons.sync_problem_rounded
                        : online
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_outlined,
                    color: warning
                        ? theme.colorScheme.error
                        : online
                        ? const Color(0xff116451)
                        : courtMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      busy
                          ? '正在读取赛程…'
                          : error != null
                          ? '赛程读取失败'
                          : sync.status,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (online)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () {
                              sync.disconnect();
                              setState(() => error = null);
                            },
                      child: const Text('断开同步'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                online
                    ? sync.base.toString()
                    : '请核对联赛地址。断开连接或退出后需重新输入令牌。',
                style: const TextStyle(color: courtMuted, height: 1.5),
              ),
              if (widget.active != null || receipt != null)
                Wrap(
                  spacing: 18,
                  children: [
                    if (widget.active != null)
                      Text('本场  ${widget.active!['fixtureId']}'),
                    if (receipt != null)
                      Text('最近回执  ${receipt.toString().substring(11, 19)}'),
                  ],
                ),
              if (sync.waiting > 0)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '待上传 ${sync.waiting} 场${sync.retryScheduled ? "，将自动重试" : ""}',
                      ),
                    ),
                    TextButton(
                      onPressed: sync.retry,
                      child: const Text('立即重试'),
                    ),
                  ],
                ),
              if (pending.isNotEmpty)
                Text('还有 ${pending.length} 场完赛数据等待确认。'),
              const Divider(height: 32),
              if (busy) const LinearProgressIndicator(),
              if (!online) ...[
                TextField(
                  controller: address,
                  readOnly: widget.active != null || busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => token.clear(),
                  decoration: InputDecoration(
                    labelText: '联赛接口地址',
                    hintText: 'https://…/api/',
                    border: const OutlineInputBorder(),
                    suffixIcon: widget.active != null ? null : IconButton(
                      tooltip: '恢复剑高官网地址',
                      icon: const Icon(Icons.restore),
                      onPressed: busy ? null : () {
                        address.text = leagueEndpoint;
                        token.clear();
                        setState(() => error = null);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: token,
                  obscureText: !reveal,
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => load(),
                  decoration: InputDecoration(
                    labelText: '裁判令牌',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: reveal ? '隐藏令牌' : '查看令牌',
                      icon: Icon(reveal ? Icons.visibility_off : Icons.visibility),
                      onPressed: () => setState(() => reveal = !reveal),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '只同步已确认的记录，重连后自动补传。',
                  style: TextStyle(color: courtMuted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: busy ? null : load,
                  child: Text(busy ? '正在连接…' : '连接并同步'),
                ),
              ],
              if (error != null)
                Text(error!, style: TextStyle(color: theme.colorScheme.error)),
              if (widget.active != null) ...[
                const Text('本场已绑定。可回到裁判台继续记分。断开后比赛仍保存在本机。'),
              ] else if (widget.blocked)
                const Text('已有本地比赛或已启动机位接收。请先存档并停止接收，导入不会覆盖当前比赛。')
              else if (online) ...[
                Row(
                  children: [
                    Expanded(child: Text('可导入赛程', style: theme.textTheme.titleMedium)),
                    TextButton.icon(
                      onPressed: busy ? null : load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('刷新赛程'),
                    ),
                  ],
                ),
                if (sync.needsNumbers) ...[
                  const Text('请先在官网登记四队球衣号码，再回到这里刷新赛程。'),
                  if (sync.base.toString() == leagueEndpoint)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('复制号码登记网址'),
                      onPressed: () async {
                        await Clipboard.setData(const ClipboardData(
                          text: 'https://hfls.harryli.top/#/referee',
                        ));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制，请在浏览器打开')),
                        );
                      },
                    ),
                ] else if (widget.sync.schedule.isEmpty)
                  const Text('暂无可导入的比赛。已开始的比赛请从原裁判手机继续。')
                else
                  for (final f in widget.sync.schedule)
                    _fixtureRow(f),
              ],
              if (pending.isNotEmpty) ...[
                const Divider(height: 32),
                for (final g in pending)
                  Text(
                    '${g['teams'].join(' · ')}   ${g['scores'].join(' : ')}\n${g['league']['base']}',
                  ),
              ],
            ],
          );
        },
      ),
    ),
  );
}

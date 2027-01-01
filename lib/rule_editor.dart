import 'package:flutter/material.dart';

import 'courtside.dart';
import 'match_clock.dart';

class RuleEditor extends StatefulWidget {
  const RuleEditor({super.key, required this.source, required this.period});
  final Court source;
  final int period;
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final Court rules = Court.fromMatch({
    'clock': widget.source.game.toJson(),
    'court': widget.source.toJson(),
  });
  final _form = GlobalKey<FormState>();
  late final time = TextEditingController(
    text: formatClock(
      rules.game.remainingAt(DateTime.now().millisecondsSinceEpoch),
    ),
  );
  late final shot = TextEditingController(
    text:
        '${(rules.shot(DateTime.now().millisecondsSinceEpoch) + 999) ~/ 1000}',
  );
  @override
  void dispose() {
    time.dispose();
    shot.dispose();
    super.dispose();
  }

  Widget number(String label, int value, int max, ValueChanged<int> change) =>
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: TextFormField(
            initialValue: '$value',
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
            ),
            onChanged: (s) {
              final v = int.tryParse(s);
              if (v != null) change(v);
            },
            validator: (s) {
              final v = int.tryParse(s ?? '');
              return v == null || v < 1 || v > max ? '范围 1–$max' : null;
            },
          ),
        ),
      );
  void save() {
    if (!_form.currentState!.validate()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final old = widget.source;
    final ms = parseTime(time.text)!;
    final before = old.game.remainingAt(now);
    final full = rules.minutesFor(widget.period) * 60000;
    // Preserve fractions on a settings-only change.
    final untouched = time.text == formatClock(before);
    final next = untouched
        ? (before == old.game.minutes * 60000 ? full : before)
        : ms;
    final left = int.tryParse(shot.text);
    if (next > full ||
        rules.shortSec > rules.shotSec ||
        rules.shotEnabled && (left == null || left < 0 || left > 60)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请检查剩余时间、进攻秒数和短重置秒数')));
      return;
    }
    rules.setTime(widget.period, next, now);
    if (rules.shotEnabled) {
      if (left != (old.shot(now) + 999) ~/ 1000) {
        rules.resetShot(left!, now);
      } else if (!old.shotEnabled || old.shotSec != rules.shotSec) {
        rules.resetShot(rules.shotSec, now);
      }
    }
    Navigator.pop(context, rules);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('赛制与校时'),
      actions: [TextButton(onPressed: save, child: const Text('保存'))],
    ),
    body: Form(
      key: _form,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              initialValue: rules.title,
              maxLength: 40,
              onChanged: (s) => rules.title = s.trim(),
              decoration: const InputDecoration(
                labelText: '比赛名称（选填）',
                hintText: '如 八年级半决赛',
                border: OutlineInputBorder(),
              ),
            ),
            Text(
              '${rules.label(widget.period)} · 比赛已停表',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: time,
                    decoration: const InputDecoration(
                      labelText: '剩余 分:秒',
                      border: OutlineInputBorder(),
                    ),
                    validator: (s) =>
                        parseTime(s ?? '') == null ? '例如 08:35' : null,
                  ),
                ),
                for (final delta in [-1, 1])
                  IconButton.filledTonal(
                    tooltip: delta < 0 ? '减一秒' : '加一秒',
                    icon: Icon(delta < 0 ? Icons.remove : Icons.add),
                    onPressed: () {
                      final ms = parseTime(time.text) ?? 0;
                      time.text = formatClock(
                        (ms + delta * 1000).clamp(
                          0,
                          rules.minutesFor(widget.period) * 60000,
                        ),
                      );
                    },
                  ),
                TextButton(
                  onPressed: () => time.text = formatClock(
                    rules.minutesFor(widget.period) * 60000,
                  ),
                  child: const Text('满表'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                number('常规节数', rules.periods, 12, (n) => rules.periods = n),
                number(
                  '每节分钟',
                  rules.regulation,
                  60,
                  (n) => rules.regulation = n,
                ),
                number('加时分钟', rules.overtime, 60, (n) => rules.overtime = n),
              ],
            ),
            Row(
              children: [
                number(
                  '暂停秒数',
                  rules.timeoutSec,
                  600,
                  (n) => rules.timeoutSec = n,
                ),
                number(
                  '休息秒数',
                  rules.intervalSec,
                  3600,
                  (n) => rules.intervalSec = n,
                ),
                number(
                  '场上人数',
                  rules.lineupSize,
                  10,
                  (n) => rules.lineupSize = n,
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('提醒阈值 · 由裁判决定是否罚球、离场或准予暂停'),
            Row(
              children: [
                number('个人犯规', rules.foulLimit, 20, (n) => rules.foulLimit = n),
                number('单节队犯', rules.teamLimit, 20, (n) => rules.teamLimit = n),
                number(
                  '全场暂停',
                  rules.timeoutLimit,
                  20,
                  (n) => rules.timeoutLimit = n,
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('进攻计时'),
              subtitle: const Text('随比赛表启停，换球权时重置。到时提醒，由裁判停表。'),
              value: rules.shotEnabled,
              onChanged: (v) => setState(() => rules.shotEnabled = v),
            ),
            if (rules.shotEnabled)
              Row(
                children: [
                  number('完整秒数', rules.shotSec, 60, (n) => rules.shotSec = n),
                  number('短重置', rules.shortSec, 60, (n) => rules.shortSec = n),
                  Expanded(
                    child: TextFormField(
                      controller: shot,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '剩余秒数',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('到时提示音与振动'),
              value: rules.sound,
              onChanged: (v) => setState(() => rules.sound = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('比赛期间保持亮屏（安卓）'),
              value: rules.awake,
              onChanged: (v) => setState(() => rules.awake = v),
            ),
            FilledButton(onPressed: save, child: const Text('保存设置')),
            const SizedBox(height: 32),
          ],
        ),
      ),
    ),
  );
}

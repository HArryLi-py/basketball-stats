import 'keep_screen.dart';

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'jersey_consensus.dart';
import 'shot_tracker.dart';
import 'video_evidence.dart';

class VideoReviewPage extends StatefulWidget {
  const VideoReviewPage({super.key, required this.onFinding});

  final Future<bool> Function(VideoFinding finding) onFinding;

  @override
  State<VideoReviewPage> createState() => _VideoReviewPageState();
}

class _VideoReviewPageState extends State<VideoReviewPage> {
  static const _channel = MethodChannel('basketball/video_review');
  int _windowMs = 20000;
  int _cursor = 0;
  int _scannedEnd = 0;
  int _limit = 30;
  String? _filter;
  bool _pause = false;
  ShotTracker? _tracker;
  ShotTracker? _lastScan;
  final _sightings = <int>[];
  static const _chunkMs = 1200;
  final _queued = <String>{};
  final _scroll = ScrollController();
  final _observations = <({int time, List<String> numbers})>[];
  final _shots = <({int time, ShotOutcome outcome, bool motion})>[];
  bool _motion = true;
  final _consensus = JerseyConsensus();

  Uint8List? _image;
  String? _name;
  String? _clipId;
  int _durationMs = 0;
  int _positionMs = 0;
  int _shownFrameMs = 0;
  int _processed = 0;
  int _batch = 0;
  double? _progress;
  String? _error;
  bool _loading = false;
  bool _calibrating = false;
  Offset? _first;
  Offset? _second;

  int get _endMs =>
      _windowMs == 0 ? _durationMs : min(_durationMs, _positionMs + _windowMs);
  void _discardResume() {
    _scannedEnd = 0;
    _tracker = null;
  }

  bool get _canResume => _scannedEnd > 0 && _cursor < _scannedEnd && !_busy;
  bool get _busy => _loading || _progress != null;
  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void dispose() {
    _batch++;
    _scroll.dispose();
    KeepScreen.set(this, false);
    if (_supported) {
      unawaited(
        _channel.invokeMethod<void>('release').catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _channel.invokeMapMethod<String, dynamic>('pick');
      if (data == null || !mounted) return;
      setState(() {
        _name = data['name'] as String;
        _clipId = data['id'] as String;
        _durationMs = data['durationMs'] as int;
        _image = data['thumbnail'] as Uint8List;
        _positionMs = 0;
        _shownFrameMs = 0;
        _first = null;
        _second = null;
        _calibrating = false;
        _processed = 0;
        _lastScan = null;
        _sightings.clear();
        _filter = null;
        _limit = 30;
        _discardResume();
        _observations.clear();
        _shots.clear();
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message ?? '无法打开录像。';
          _image = null;
          _clipId = null;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _preview(int timestamp, {bool moveRange = false}) async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final image = await _channel.invokeMethod<Uint8List>('preview', {
        'timeMs': timestamp,
      });
      if (image != null && mounted) {
        setState(() {
          _image = image;
          _shownFrameMs = timestamp;
          if (moveRange) _positionMs = timestamp;
        });
        if (!moveRange && _scroll.hasClients) {
          unawaited(
            _scroll.animateTo(
              0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            ),
          );
        }
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? '无法预览这帧。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _mark(Offset tap, Size size) {
    if (_busy || !_calibrating) return;
    _discardResume();
    final point = Offset(tap.dx / size.width, tap.dy / size.height);
    if (point.dy < .07 || point.dy > .93) return;
    setState(() {
      if (_first == null || _second != null) {
        _first = point;
        _second = null;
      } else if ((point.dx - _first!.dx).abs() >= .025 &&
          (point.dx - _first!.dx).abs() <= .9 &&
          (point.dy - _first!.dy).abs() <= .11) {
        _second = point;
        _calibrating = false;
      } else {
        _error = '请在相近的高度，点出篮圈左右两个边沿。';
      }
    });
  }

  Future<void> _analyze({bool resume = false}) async {
    if (_busy || _clipId == null) return;
    final batch = ++_batch;
    final start = _positionMs;
    final end = _endMs;
    if (start >= end) return;
    if (!resume) {
      final a = _first;
      final b = _second;
      _tracker = a == null || b == null
          ? null
          : ShotTracker(
              left: min(a.dx, b.dx),
              right: max(a.dx, b.dx),
              rimY: (a.dy + b.dy) / 2,
            );
      _consensus.reset();
      _cursor = start;
      _lastScan = _tracker;
      _sightings.clear();
      _scannedEnd = end;
      _processed = 0;
      _observations.clear();
      _shots.clear();
      _limit = 30;
      _filter = null;
    }
    KeepScreen.set(this, true);
    final tracker = _tracker;
    setState(() {
      _pause = false;
      _progress = (_cursor - start) / (end - start);
      _error = null;
    });
    try {
      var frames = _processed;
      for (var cursor = _cursor; cursor < end; cursor += _chunkMs) {
        final next = min(cursor + _chunkMs, end);
        final samples = await _channel.invokeListMethod<Map<Object?, Object?>>(
          'scan',
          {
            'startMs': cursor,
            'endMs': next,
            if (tracker != null) ...{
              'motion': _motion,
              'rimX': (tracker.left + tracker.right) / 2,
              'rimY': tracker.rimY,
              'rimWidth': tracker.right - tracker.left,
            },
          },
        );
        if (!mounted || batch != _batch) return;
        for (final frame in samples ?? []) {
          final time = frame['timeMs'] as int;
          final ocr = frame['jerseys'] as List?;
          if (ocr != null) {
            final numbers = _consensus.observe(
              time,
              ocr.map(JerseyReading.parse).whereType<JerseyReading>(),
            );
            if (numbers.isNotEmpty) _appendObservation(time, numbers);
          }
          final balls = frame['balls'] as List?;
          if (tracker != null && balls != null) {
            final (:ball, :outcome, :motion) = tracker.scan(
              [
                for (final item in balls)
                  BallObservation(
                    item['x'] as double,
                    item['y'] as double,
                    Duration(milliseconds: time),
                    score: item['score'] as double,
                  ),
              ],
              time: Duration(milliseconds: time),
              patch: frame['patch'] as Uint8List?,
            );
            if (ball != null &&
                (_sightings.isEmpty || time - _sightings.last >= 1000)) {
              _sightings.add(time);
            }
            if (outcome != null) {
              _shots.add((time: time, outcome: outcome, motion: motion));
            }
          }
          frames++;
        }
        setState(() {
          _cursor = next;
          _processed = frames;
          _progress = (next - start) / (end - start);
        });
        if (_pause) break;
      }
      if (mounted && batch == _batch && frames == 0 && !_pause) {
        setState(() => _error = '这一段没有可读取的画面。');
      }
    } on PlatformException catch (error) {
      if (mounted && batch == _batch) {
        setState(() => _error = error.message ?? '分析失败，请重试。');
      }
    } finally {
      KeepScreen.set(this, false);
      if (mounted && batch == _batch) setState(() => _progress = null);
    }
  }

  void _appendObservation(int time, List<String> numbers) {
    final recent = _observations.lastOrNull;
    if (recent == null ||
        time - recent.time >= 1800 ||
        !listEquals(recent.numbers, numbers)) {
      _observations.add((time: time, numbers: numbers));
    }
  }

  List<String> _numbersNear(int time) =>
      _observations
          .where((entry) => (entry.time - time).abs() <= 1600)
          .expand((entry) => entry.numbers)
          .toSet()
          .toList()
        ..sort();

  Future<void> _submit(
    int time, {
    ShotOutcome? outcome,
    bool motion = false,
  }) async {
    final clipId = _clipId;
    final clipName = _name;
    if (_busy || clipId == null || clipName == null) return;
    final finding = VideoFinding(
      clipId: clipId,
      clipName: clipName,
      timeMs: time,
      numbers: _numbersNear(time),
      outcome: outcome,
      motion: motion,
    );
    if (_queued.contains(finding.id)) return;
    setState(() => _queued.add(finding.id));
    try {
      final isNew = await widget.onFinding(finding);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(isNew ? '已加入比赛待确认' : '这个时间点已提交过')),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _queued.remove(finding.id));
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能保存这条候选，请重试。')));
      }
    }
  }

  Widget _result(
    int time,
    String label,
    List<String> numbers, {
    ShotOutcome? outcome,
    bool motion = false,
  }) {
    final id = 'video:$_clipId:$time:${outcome == null ? 'review' : 'shot'}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${videoTime(time)} · ${motion ? "运动辅助 · " : ""}$label'),
      subtitle: numbers.isEmpty ? null : Text('画面球衣号 ${numbers.join('、')}'),
      onTap: _busy ? null : () => _preview(time),
      trailing: IconButton(
        tooltip: _queued.contains(id) ? '已提交' : '加入比赛待确认',
        onPressed: _busy || _queued.contains(id)
            ? null
            : () => _submit(time, outcome: outcome, motion: motion),
        icon: Icon(_queued.contains(id) ? Icons.check : Icons.playlist_add),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final progress = _progress;
    final numbers = progress == null
        ? _observations.expand((o) => o.numbers).toSet().toList()
        : <String>[];
    final observations = progress == null
        ? _observations
              .where((o) => _filter == null || o.numbers.contains(_filter))
              .toList()
        : <({int time, List<String> numbers})>[];
    final shots = progress == null
        ? _shots
              .where(
                (s) =>
                    _filter == null || _numbersNear(s.time).contains(_filter),
              )
              .toList()
        : <({int time, ShotOutcome outcome, bool motion})>[];
    return Scaffold(
      appBar: AppBar(title: const Text('录像 AI 分析')),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.video_file_outlined),
            label: const Text('选择本地录像'),
            onPressed: _supported && !_busy ? _pick : null,
          ),
          if (!_supported) const Text('此功能目前仅支持安卓。'),
          if (image == null && _supported)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('选择一段球衣清晰的比赛录像。固定机位还能标定篮圈，寻找进球候选。'),
            ),
          if (image != null) ...[
            const SizedBox(height: 12),
            Text(_name!, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            _VideoPreview(
              image: image,
              first: _first,
              second: _second,
              onMark: _mark,
            ),
            Row(
              children: [
                IconButton(
                  tooltip: '后退 0.1 秒',
                  onPressed: _busy || _shownFrameMs == 0
                      ? null
                      : () => _preview(max(0, _shownFrameMs - 100)),
                  icon: const Icon(Icons.fast_rewind),
                ),
                Expanded(
                  child: Center(child: Text('预览 ${videoTime(_shownFrameMs)}')),
                ),
                IconButton(
                  tooltip: '前进 0.1 秒',
                  onPressed: _busy || _shownFrameMs >= _durationMs - 1
                      ? null
                      : () =>
                            _preview(min(_durationMs - 1, _shownFrameMs + 100)),
                  icon: const Icon(Icons.fast_forward),
                ),
              ],
            ),
            Slider(
              value: _positionMs.toDouble(),
              max: max(1, _durationMs - 1).toDouble(),
              label: videoTime(_positionMs),
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      _discardResume();
                      _positionMs = (value.round() ~/ 100) * 100;
                    }),
              onChangeEnd: _busy
                  ? null
                  : (value) =>
                        _preview((value.round() ~/ 100) * 100, moveRange: true),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final opt in const {
                  20000: '20 秒',
                  60000: '1 分钟',
                  300000: '5 分钟',
                  0: '直到片尾',
                }.entries)
                  ChoiceChip(
                    label: Text(opt.value),
                    selected: _windowMs == opt.key,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                            _discardResume();
                            _windowMs = opt.key;
                          }),
                  ),
              ],
            ),
            if (_windowMs == 0 || _windowMs > 60000)
              const Text('长片处理可能慢于播放速度。请保持此页打开，可暂停并在本页继续。'),
            Text('分析范围 ${videoTime(_positionMs)} – ${videoTime(_endMs)}'),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _discardResume();
                          _first = null;
                          _second = null;
                          _calibrating = !_calibrating;
                          _error = null;
                        }),
                  child: Text(
                    _calibrating
                        ? '取消标定'
                        : _second == null
                        ? '标定篮圈'
                        : '重标篮圈',
                  ),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _submit(_shownFrameMs),
                  child: const Text('标记此处事件'),
                ),
              ],
            ),
            if (_calibrating) const Text('在预览中依次点篮圈左右两端。'),
            if (_second != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('固定机位运动辅助（实验）'),
                subtitle: const Text('用篮圈周围的画面变化补充检测。移动镜头时请关闭。'),
                value: _motion,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _discardResume();
                        _motion = v;
                      }),
              ),
            if (_canResume)
              FilledButton(
                onPressed: () => _analyze(resume: true),
                child: Text('从 ${videoTime(_cursor)} 继续分析'),
              ),
            FilledButton.tonal(
              onPressed: _busy || _calibrating ? null : () => _analyze(),
              child: Text(_second == null ? '分析球衣号码' : '分析球衣号码和进球候选'),
            ),
          ],
          if (_loading) const LinearProgressIndicator(),
          if (progress != null) ...[
            LinearProgressIndicator(value: progress),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    '${(progress * 100).floor()}% · $_processed 帧 · ${videoTime(_cursor)}',
                  ),
                ),
                TextButton(
                  onPressed: _pause
                      ? null
                      : () => setState(() => _pause = true),
                  child: Text(_pause ? '正在暂停…' : '暂停分析'),
                ),
              ],
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_processed > 0 && progress == null) ...[
            if (numbers.isNotEmpty)
              DropdownButton<String>(
                isExpanded: true,
                value: _filter ?? '',
                items: [
                  const DropdownMenuItem(value: '', child: Text('全部可见球衣号')),
                  for (final number in numbers)
                    DropdownMenuItem(
                      value: number,
                      child: Text('仅看附近出现 $number 号的事件'),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _filter = v == '' ? null : v;
                        _limit = 30;
                      }),
              ),
            const SizedBox(height: 12),
            if (_lastScan case final scan?) ...[
              Text(
                '疑似投篮结果 · ${shots.length}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(scan.summary),
              if (scan.guidance case final help?)
                Text(help)
              else if (shots.isEmpty)
                const Text('当前筛选条件下没有投篮候选。'),
              if (_sightings.isNotEmpty &&
                  scan.candidates == 0 &&
                  _filter == null)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final t in _sightings.take(_limit))
                      ActionChip(
                        label: Text('回看球点 ${videoTime(t)}'),
                        onPressed: _busy ? null : () => _preview(t),
                      ),
                  ],
                ),
            ] else
              const Text('本次只分析了球衣号。标定篮圈后可检测投篮。'),
            for (final shot in shots.take(_limit))
              _result(
                shot.time,
                switch (shot.outcome) {
                  ShotOutcome.possibleMake => '疑似进球',
                  ShotOutcome.possibleMiss => '疑似未中',
                },
                _numbersNear(shot.time),
                outcome: shot.outcome,
                motion: shot.motion,
              ),
            const Divider(height: 28),
            Text(
              '球衣号码时间点 · ${observations.length}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_observations.isEmpty) const Text('这段画面中未读到可重复核对的号码。'),
            for (final item in observations.take(_limit))
              _result(item.time, '读到球衣号', item.numbers),
            if (shots.length > _limit ||
                observations.length > _limit ||
                (_filter == null &&
                    _shots.isEmpty &&
                    _sightings.length > _limit))
              OutlinedButton(
                onPressed: () => setState(() => _limit += 30),
                child: const Text('显示更多结果'),
              ),
          ],
        ],
      ),
    );
  }
}

class _VideoPreview extends StatelessWidget {
  const _VideoPreview({
    required this.image,
    required this.first,
    required this.second,
    required this.onMark,
  });
  final Uint8List image;
  final Offset? first, second;
  final void Function(Offset, Size) onMark;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (detail) {
          final renderBox = context.findRenderObject();
          if (renderBox is RenderBox) {
            onMark(detail.localPosition, renderBox.size);
          }
        },
        child: CustomPaint(
          foregroundPainter: _RimMarks(first, second),
          child: Image.memory(
            image,
            width: constraints.maxWidth,
            fit: BoxFit.fitWidth,
            gaplessPlayback: true,
          ),
        ),
      ),
    ),
  );
}

class _RimMarks extends CustomPainter {
  const _RimMarks(this.first, this.second);
  final Offset? first, second;

  @override
  void paint(Canvas canvas, Size size) {
    Offset pixel(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
    final paint = Paint()
      ..color = const Color(0xffffc5ae)
      ..strokeWidth = 3;
    if (first case final a?) canvas.drawCircle(pixel(a), 5, paint);
    if (first case final a?) {
      if (second case final b?) {
        canvas.drawCircle(pixel(b), 5, paint);
        canvas.drawLine(pixel(a), pixel(b), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_RimMarks old) =>
      old.first != first || old.second != second;
}

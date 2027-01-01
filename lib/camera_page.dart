import 'keep_screen.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'shot_notice.dart';
import 'jersey_consensus.dart';
import 'shot_tracker.dart';

class CameraPage extends StatefulWidget {
  const CameraPage({
    super.key,
    this.onShot,
    this.remote = false,
    this.matchId,
    this.review,
  });

  final Future<void> Function(ShotNotice notice)? onShot;
  final bool remote;
  final String? matchId;
  final VoidCallback? review;

  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> with WidgetsBindingObserver {
  static const _channel = MethodChannel('basketball/live_ball');
  final _watch = Stopwatch()..start();
  final _outbox = ListQueue<ShotNotice>();
  final _instanceId = Random.secure().nextInt(1 << 32).toRadixString(16);
  int _sequence = 0;
  int _generation = 0;
  int _lastFrame = -1000;
  bool _ready = false;
  bool _startingDetection = false;
  bool _detecting = false;
  bool _inferenceBusy = false;
  bool _sending = false;
  bool _sendFailed = false;
  int _sent = 0;
  int _lastJerseyFrame = -3000;
  bool _readNumbers = false;
  bool _motion = false;
  bool _ocrBusy = false;
  String? _ocrWarning;
  final _jerseys = JerseyConsensus();
  Timer? _retry;
  CameraController? _controller;
  String? _error;
  String _basket = '篮筐 A';
  Offset? _first;
  Offset? _second;
  Offset? _ball;
  ShotTracker? _tracker;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isCalibrated => _first != null && _second != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isAndroid) {
      unawaited(
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
      );
      _setAwake(true);
    }
    unawaited(_restoreAndStart());
  }

  SharedPreferences? prefs;
  String get queueKey => 'camera.pending.${widget.matchId}';
  Future<void> _restoreAndStart() async {
    if (widget.remote && widget.matchId != null) {
      try {
        prefs = await SharedPreferences.getInstance();
        if (!mounted) return;
        final list = prefs!.getStringList(queueKey) ?? [];
        _outbox.addAll(
          list
              .map((e) => ShotNotice.fromJson(jsonDecode(e)))
              .whereType<ShotNotice>(),
        );
        unawaited(_send());
      } catch (_) {
        if (mounted) {
          setState(() {
            _ready = true;
            _error = '读取待发候选失败，请重开机位。';
          });
        }
        return;
      }
    }
    if (mounted) await _openCamera();
  }

  Future<void> _persist() {
    if (prefs == null) return Future.value();
    return prefs!
        .setStringList(queueKey, [
          for (final e in _outbox) jsonEncode(e.toJson()),
        ])
        .then((ok) {
          if (!ok) throw StateError('未能保存候选');
        });
  }

  void _setAwake(bool awake) => KeepScreen.set(this, awake);

  Future<void> _openCamera() async {
    final generation = ++_generation;
    CameraController? next;
    try {
      final cameras = await availableCameras();
      if (!mounted || generation != _generation) return;
      final rear = cameras
          .where((c) => c.lensDirection == CameraLensDirection.back)
          .firstOrNull;
      if (rear == null) throw StateError('没有找到后置摄像头');
      next = CameraController(
        rear,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: _isAndroid ? ImageFormatGroup.nv21 : null,
      );
      await next.initialize();
      if (_isAndroid) {
        await next.lockCaptureOrientation(DeviceOrientation.portraitUp);
      }
      if (!mounted || generation != _generation) {
        await next.dispose();
        return;
      }
      setState(() {
        _controller = next;
        _ready = true;
        _error = null;
      });
    } catch (_) {
      await next?.dispose();
      if (mounted && generation == _generation) {
        setState(() {
          _ready = true;
          _error = '无法打开后置摄像头，请检查相机权限。';
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _stopCamera();
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      setState(() => _ready = false);
      unawaited(_openCamera());
    }
  }

  void _stopCamera() {
    _generation++;
    final previous = _controller;
    _controller = null;
    _detecting = false;
    _startingDetection = false;
    _tracker = null;
    _jerseys.reset();
    _ball = null;
    _first = null;
    _second = null;
    if (previous != null) unawaited(previous.dispose());
    if (_isAndroid) {
      unawaited(
        _channel.invokeMethod<void>('release').catchError((Object _) {}),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    _stopCamera();
    _setAwake(false);
    if (_isAndroid) unawaited(SystemChrome.setPreferredOrientations([]));
    super.dispose();
  }

  void _markRim(Offset tap, Size size) {
    if (_detecting ||
        _startingDetection ||
        !_isAndroid ||
        widget.onShot == null) {
      return;
    }
    final point = Offset(tap.dx / size.width, tap.dy / size.height);
    if (point.dy <= .09 || point.dy >= .91) {
      setState(() => _error = '请对准篮筐，在画面里留出篮圈上方和下方的空间。');
      return;
    }
    setState(() {
      _error = null;
      if (_first == null || _second != null) {
        _first = point;
        _second = null;
      } else if ((point.dx - _first!.dx).abs() < .025 ||
          (point.dx - _first!.dx).abs() > .8 ||
          (point.dy - _first!.dy).abs() > .11) {
        _error = '请依次点篮圈左右两端，两点应接近同一高度。';
      } else {
        _second = point;
      }
    });
  }

  Future<void> _toggleDetection() async {
    final camera = _controller;
    if (camera == null || !_isCalibrated || _startingDetection) return;
    if (_detecting) {
      setState(() {
        _detecting = false;
        _startingDetection = true;
        _tracker = null;
        _ball = null;
      });
      await _channel.invokeMethod<void>('release').catchError((Object _) {});
      if (identical(camera, _controller) && camera.value.isStreamingImages) {
        try {
          await camera.stopImageStream();
        } on CameraException {
          if (mounted) setState(() => _error = '无法停止画面分析，请重新打开机位。');
        }
      }
      if (mounted && identical(camera, _controller)) {
        setState(() => _startingDetection = false);
      }
      return;
    }
    final left = min(_first!.dx, _second!.dx);
    final right = max(_first!.dx, _second!.dx);
    final tracker = ShotTracker(
      left: left,
      right: right,
      rimY: (_first!.dy + _second!.dy) / 2,
    );
    setState(() {
      _startingDetection = true;
      _jerseys.reset();
      _lastJerseyFrame = -3000;
      _ocrWarning = null;
      _error = null;
    });
    try {
      await _channel.invokeMethod<void>('prepare');
      if (!mounted || !identical(camera, _controller)) return;
      _tracker = tracker;
      await camera.startImageStream(_frame);
      if (mounted && identical(camera, _controller)) {
        setState(() => _detecting = true);
      }
    } catch (error) {
      debugPrint('BasketballVision start: $error');
      _tracker = null;
      if (mounted && identical(camera, _controller)) {
        setState(() => _error = '无法启动实时检测，请重新打开机位后重试。');
      }
    } finally {
      if (mounted && identical(camera, _controller)) {
        setState(() => _startingDetection = false);
      }
    }
  }

  Future<void> _frame(CameraImage image) async {
    final tracker = _tracker;
    final camera = _controller;
    final sampleTime = _watch.elapsed;
    final capturedAt = DateTime.now();
    if (!_detecting ||
        tracker == null ||
        camera == null ||
        _inferenceBusy ||
        sampleTime.inMilliseconds - _lastFrame < 55) {
      return;
    }
    _lastFrame = sampleTime.inMilliseconds;
    _inferenceBusy = true;
    try {
      if (image.planes.length != 1) throw StateError('不支持的相机帧格式');
      final frame = <String, Object>{
        'bytes': image.planes.single.bytes,
        'width': image.width,
        'height': image.height,
        'rotation': camera.description.sensorOrientation,
      };
      if (_readNumbers &&
          !_ocrBusy &&
          _ocrWarning == null &&
          sampleTime.inMilliseconds - _lastJerseyFrame >= 850) {
        unawaited(_readJerseys(tracker, frame, sampleTime.inMilliseconds));
      }
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'detect',
        {
          ...frame,
          'motion': _motion,
          'rimX': (tracker.left + tracker.right) / 2,
          'rimY': tracker.rimY,
          'rimWidth': tracker.right - tracker.left,
        },
      );
      if (!mounted || !identical(tracker, _tracker)) return;
      final (:ball, :outcome, :motion) = tracker.scan(
        [
          for (final e in result?['balls'] as List? ?? [])
            BallObservation(
              e['x'] as double,
              e['y'] as double,
              sampleTime,
              score: e['score'] as double,
            ),
        ],
        time: sampleTime,
        patch: result?['patch'] as Uint8List?,
      );
      if (ball != null ||
          _ball != null ||
          tracker.frames % 10 == 1 ||
          outcome != null) {
        setState(() => _ball = ball == null ? null : Offset(ball.x, ball.y));
      }
      if (outcome != null && _outbox.length >= 500) {
        setState(() => _error = "待发队列已满，检测已停止，请恢复网络。");
        await _toggleDetection();
        return;
      }
      if (outcome != null) {
        await _queueNotice(
          capturedAt,
          outcome,
          sampleTime.inMilliseconds,
          motion: motion,
        );
      }
    } catch (error) {
      debugPrint('BasketballVision frame: $error');
      if (mounted && identical(tracker, _tracker)) {
        await _toggleDetection();
        if (mounted) setState(() => _error = '相机帧分析失败，机位已停止。');
      }
    } finally {
      _inferenceBusy = false;
    }
  }

  Future<void> _queueNotice(
    DateTime capturedAt,
    ShotOutcome? outcome,
    int atMs, {
    bool motion = false,
  }) async {
    if (_outbox.length >= 500 || widget.onShot == null) return;
    setState(() {
      _outbox.add(
        ShotNotice(
          id: '${capturedAt.microsecondsSinceEpoch}-$_instanceId-${_sequence++}',
          basket: _basket,
          outcome: outcome,
          capturedAt: capturedAt,
          visibleNumbers: _jerseys.near(atMs).take(10).toList(),
          motion: motion,
        ),
      );
    });
    try {
      await _persist();
    } catch (_) {
      if (mounted) setState(() => _error = '待发送数据暂未落盘，请保持此页面打开。');
    }
    unawaited(_send());
  }

  Future<void> _readJerseys(
    ShotTracker tracker,
    Map<String, Object> frame,
    int timeMs,
  ) async {
    _ocrBusy = true;
    _lastJerseyFrame = timeMs;
    try {
      final result = await _channel.invokeListMethod<Object?>(
        'readJerseys',
        frame,
      );
      if (!mounted || !identical(tracker, _tracker) || !_readNumbers) return;
      _jerseys.observe(
        timeMs,
        (result ?? []).map(JerseyReading.parse).whereType<JerseyReading>(),
      );
    } catch (error) {
      debugPrint('BasketballVision jersey OCR: $error');
      if (mounted && identical(tracker, _tracker)) {
        setState(() => _ocrWarning = '球衣号读取暂不可用，进球检测继续运行。');
      }
    } finally {
      _ocrBusy = false;
    }
  }

  Future<void> _send() async {
    if (_sending || _outbox.isEmpty || !mounted) return;
    _retry?.cancel();
    setState(() => _sending = true);
    try {
      while (mounted && _outbox.isNotEmpty) {
        await widget.onShot!(_outbox.first);
        if (!mounted) return;
        setState(() {
          _outbox.removeFirst();
          _sent++;
          _sendFailed = false;
        });
        await _persist();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _sendFailed = true);
        _retry = Timer(const Duration(seconds: 4), () => unawaited(_send()));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('实时篮筐机位'),
        actions: [
          if (_isAndroid && camera != null && widget.onShot != null)
            IconButton(
              tooltip: '标记此刻事件',
              onPressed: () {
                _queueNotice(DateTime.now(), null, _watch.elapsedMilliseconds);
                HapticFeedback.selectionClick();
              },
              icon: const Icon(Icons.bookmark_add_outlined),
            ),
          if (widget.review != null)
            IconButton(
              tooltip: '待确认',
              onPressed: widget.review,
              icon: const Icon(Icons.inbox_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: switch (camera) {
                final CameraController c => Center(
                  child: ClipRect(
                    child: CameraPreview(
                      c,
                      child: LayoutBuilder(
                        builder: (context, constraints) => GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) =>
                              _markRim(d.localPosition, constraints.biggest),
                          child: CustomPaint(
                            painter: _RimOverlay(_first, _second, _ball),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                null when !_ready => const Center(
                  child: CircularProgressIndicator(),
                ),
                _ => Center(
                  child: TextButton(
                    onPressed: _openCamera,
                    child: const Text('重新打开相机'),
                  ),
                ),
              },
            ),
            Flexible(
              flex: 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isAndroid && widget.onShot != null) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: '篮筐 A', label: Text('篮筐 A')),
                              ButtonSegment(value: '篮筐 B', label: Text('篮筐 B')),
                            ],
                            selected: {_basket},
                            onSelectionChanged: _detecting
                                ? null
                                : (v) => setState(() => _basket = v.single),
                          ),
                          Text('已${widget.remote ? '发送' : '提交'} $_sent'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _detecting && _tracker != null
                            ? '${_tracker!.summary} · 候选 ${_tracker!.candidates} 次'
                            : '固定后置相机，依次点篮圈左右两端，再启动检测。',
                      ),
                      if (_detecting &&
                          (_tracker?.frames ?? 0) >= 60 &&
                          _tracker?.guidance != null)
                        Text(
                          _tracker!.guidance!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      Row(
                        children: [
                          Switch(
                            value: _readNumbers,
                            onChanged: _startingDetection
                                ? null
                                : (enabled) {
                                    setState(() {
                                      _readNumbers = enabled;
                                      _jerseys.reset();
                                      _ocrWarning = null;
                                    });
                                  },
                          ),
                          Expanded(
                            child: Text(
                              _jerseys.near(_watch.elapsedMilliseconds).isEmpty
                                  ? '同时读取球衣号'
                                  : '画面球衣号 · ${_jerseys.near(_watch.elapsedMilliseconds).join('、')}',
                            ),
                          ),
                        ],
                      ),
                      if (_isCalibrated)
                        Row(
                          children: [
                            Switch(
                              value: _motion,
                              onChanged: _detecting || _startingDetection
                                  ? null
                                  : (enabled) =>
                                        setState(() => _motion = enabled),
                            ),
                            const Expanded(child: Text('固定机位运动辅助（实验）')),
                          ],
                        ),
                      if (_ocrWarning != null) Text(_ocrWarning!),
                      FilledButton(
                        onPressed:
                            camera == null ||
                                !_isCalibrated ||
                                _startingDetection
                            ? null
                            : _toggleDetection,
                        child: Text(
                          _startingDetection
                              ? '正在加载模型…'
                              : _detecting
                              ? '停止检测'
                              : '开始实时检测',
                        ),
                      ),
                      if (_outbox.isNotEmpty)
                        Text(
                          _sendFailed
                              ? '${_outbox.length} 条待发送，恢复连接后自动重试。'
                              : '${_outbox.length} 条正在发送',
                        ),
                    ] else
                      const Text('此设备可预览机位。实时检测实验目前仅支持安卓。'),
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RimOverlay extends CustomPainter {
  const _RimOverlay(this.first, this.second, this.ball);
  final Offset? first, second, ball;

  @override
  void paint(Canvas canvas, Size size) {
    Offset px(Offset position) =>
        Offset(position.dx * size.width, position.dy * size.height);
    final rim = Paint()
      ..color = const Color(0xffffc5ae)
      ..strokeWidth = 3;
    if (first case final a?) {
      canvas.drawCircle(px(a), 5, rim);
      if (second case final b?) {
        canvas.drawCircle(px(b), 5, rim);
        canvas.drawLine(px(a), px(b), rim);
      }
    }
    if (ball case final c?) {
      canvas.drawCircle(
        px(c),
        11,
        Paint()
          ..color = Colors.lightGreenAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_RimOverlay old) =>
      old.first != first || old.second != second || old.ball != ball;
}

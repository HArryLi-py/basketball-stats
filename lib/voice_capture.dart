import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

class VoiceCapture {
  final SpeechToText _voice = SpeechToText();
  _VoiceDialogState? _active;

  Future<bool> _initialize(_VoiceDialogState owner) {
    _active = owner;
    return _voice.initialize(onError: (_) => _active?._showRecognitionError());
  }

  void dispose() => unawaited(_voice.cancel());
}

class VoiceDialog extends StatefulWidget {
  const VoiceDialog({super.key, required this.capture});
  final VoiceCapture capture;

  @override
  State<VoiceDialog> createState() => _VoiceDialogState();
}

class _VoiceDialogState extends State<VoiceDialog> {
  String _heard = '';
  String? _error;
  bool _closed = false;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    try {
      final available = await widget.capture._initialize(this);
      if (!mounted || _closed) return;
      if (!available) {
        setState(() => _error = '语音识别不可用，请检查麦克风权限和系统识别服务。');
        return;
      }
      _timeout = Timer(const Duration(seconds: 13), _showRecognitionError);
      await widget.capture._voice.listen(
        listenOptions: SpeechListenOptions(
          localeId: 'zh_CN',
          listenFor: const Duration(seconds: 10),
          pauseFor: const Duration(seconds: 2),
          partialResults: true,
          cancelOnError: true,
        ),
        onResult: (result) {
          if (!mounted || _closed) return;
          setState(() => _heard = result.recognizedWords.trim());
          if (result.finalResult && _heard.isNotEmpty) _complete(_heard);
        },
      );
    } catch (_) {
      _showRecognitionError();
    }
  }

  void _showRecognitionError() {
    if (!mounted || _closed) return;
    setState(
      () => _error = _heard.isEmpty ? '未听清，请关闭后重试或手动记分。' : '识别已结束，可以核对这段文字。',
    );
  }

  void _complete(String? transcript) {
    if (_closed) return;
    _closed = true;
    Navigator.pop(context, transcript);
  }

  @override
  void dispose() {
    _closed = true;
    _timeout?.cancel();
    if (widget.capture._active == this) {
      widget.capture._active = null;
      unawaited(widget.capture._voice.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('一句话录入'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('可以说「主队 7 号三分命中」「客队 12 号盖帽」「主队暂停」或「停表」。'),
        const SizedBox(height: 12),
        Text(
          _heard.isNotEmpty
              ? _heard
              : _error == null
              ? '正在听…'
              : '',
        ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(onPressed: () => _complete(null), child: const Text('取消')),
      if (_heard.isNotEmpty && _error != null)
        FilledButton(
          onPressed: () => _complete(_heard),
          child: const Text('核对记录'),
        ),
    ],
  );
}

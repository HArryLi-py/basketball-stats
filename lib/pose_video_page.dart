import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PoseVideoPage extends StatefulWidget {
  const PoseVideoPage({super.key});
  @override
  State<PoseVideoPage> createState() => _PoseVideoPageState();
}

class _PoseVideoPageState extends State<PoseVideoPage> {
  static const channel = MethodChannel('basketball/pose_video');
  bool busy = false;
  String? error;
  Map? result;
  Future<void> analyze() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = await channel.invokeMapMethod<String, dynamic>('analyze');
      if (mounted && value != null) setState(() => result = value);
    } on PlatformException catch (e) {
      if (mounted) setState(() => error = e.message ?? '分析失败，请重试');
    } catch (_) {
      if (mounted) setState(() => error = '无法启动分析，请确认使用安卓安装包');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final supported =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final events = result?['events'] as List? ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('录像姿态分析')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('从录像中查找疑似动作', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          const Text('选择不超过 3 分钟的视频，手机会在本地分析肩、肘、腕的位置。请尽量让投篮者清晰完整地出现在画面中。'),
          const SizedBox(height: 12),
          const Text(
            '实验功能：主要分析画面中最显著的一人。举手和传球可能误报；无法判断球是否进筐、球员身份或分值，结果不会自动记分。',
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: !supported || busy ? null : analyze,
            icon: const Icon(Icons.video_file_outlined),
            label: Text(busy ? '正在分析，请保持页面打开' : '选择录像并分析'),
          ),
          if (!supported)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('此功能目前仅支持安卓。'),
            ),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (result != null) ...[
            const SizedBox(height: 24),
            Text(
              '疑似动作 · ${events.length}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text('已分析 ${result!['frames']} 帧，结果需要人工回看确认。'),
            if (events.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('未发现候选，不代表视频里没有投篮。'),
              ),
            for (final item in events)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.play_circle_outline),
                title: Text(
                  '${((item['timeMs'] as int) / 1000).toStringAsFixed(1)} 秒 · ${item['arm']}',
                ),
                subtitle: const Text('疑似动作，请回看录像确认'),
              ),
          ],
        ],
      ),
    );
  }
}

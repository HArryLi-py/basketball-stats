import 'dart:math';

import 'package:flutter/material.dart';

import 'lan.dart';
import 'scoreboard.dart';
import 'camera_page.dart';

class LanPage extends StatefulWidget {
  const LanPage({
    super.key,
    required this.host,
    required this.board,
    required this.onCandidate,
    required this.onShot,
  });
  final LanHost host;
  final Map<String, dynamic> Function() board;
  final CandidateHandler onCandidate;
  final ShotHandler onShot;
  @override
  State<LanPage> createState() => _LanPageState();
}

class _LanPageState extends State<LanPage> {
  final ip = TextEditingController();
  final pinInput = TextEditingController();
  String? hostPin;
  List<String> addresses = [];
  bool busy = false;
  @override
  void initState() {
    super.initState();
    hostPin = widget.host.pin;
    addresses = widget.host.addresses;
  }

  @override
  void dispose() {
    ip.dispose();
    pinInput.dispose();
    super.dispose();
  }

  Future<void> start() async {
    setState(() => busy = true);
    final pin = (Random.secure().nextInt(900000) + 100000).toString();
    try {
      final a = await widget.host.start(
        pin,
        widget.onCandidate,
        onShot: widget.onShot,
        board: widget.board,
      );
      if (mounted) {
        setState(() {
          addresses = a;
          hostPin = pin;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('启动失败，请检查网络或端口是否被占用')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> send() async {
    setState(() => busy = true);
    try {
      await sendCandidate(ip.text.trim(), pinInput.text.trim(), '篮筐机提交了一次进球候选');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已发送，等待裁判确认')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('发送失败，请检查热点、地址与连接码')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openCamera({bool viewer = false}) async {
    final address = ip.text.trim();
    final code = pinInput.text.trim();
    final octets = address.split('.');
    if (octets.length != 4 ||
        octets.any(
          (o) => !RegExp(r'^[0-9]{1,3}$').hasMatch(o) || int.parse(o) > 255,
        ) ||
        !RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入裁判机显示的 IPv4 地址和 6 位连接码。')),
      );
      return;
    }
    setState(() => busy = true);
    late String id;
    try {
      id = (await readBoard(address, code))['id'];
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法读取比赛，请核对地址、连接码及两机版本')));
      }
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => viewer
            ? DisplayPage(remote: true, read: () => readBoard(address, code))
            : CameraPage(
                matchId: id,
                remote: true,
                onShot: (notice) => sendShotNotice(address, code, notice, id),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设备连接')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('裁判机', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('裁判机启动接收后，让其他手机连接同一热点。'),
        const SizedBox(height: 12),
        if (hostPin == null)
          FilledButton(
            onPressed: busy ? null : start,
            child: const Text('启动裁判机'),
          )
        else ...[
          Text('地址：${addresses.isEmpty ? '未找到网络地址' : addresses.join('、')}'),
          Text('连接码：$hostPin'),
          TextButton(
            onPressed: () async {
              await widget.host.stop();
              if (mounted) {
                setState(() {
                  hostPin = null;
                  addresses = [];
                });
              }
            },
            child: const Text('停止接收'),
          ),
        ],
        const Divider(height: 40),
        Text('篮筐机 / 场边大屏', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('输入裁判机的地址和连接码，可打开篮筐机位或手动报进球。'),
        const SizedBox(height: 12),
        TextField(
          controller: ip,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: '裁判机 IPv4 地址',
            hintText: '例如 192.168.43.1',
          ),
        ),
        TextField(
          controller: pinInput,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '连接码'),
        ),
        const SizedBox(height: 16),
        FilledButton.tonal(
          onPressed: busy ? null : openCamera,
          child: const Text('打开篮筐机位'),
        ),
        OutlinedButton(
          onPressed: busy ? null : () => openCamera(viewer: true),
          child: const Text('同步只读记分牌'),
        ),
        const Text('请使用可信热点。只读记分牌共享比分和计时，网络延迟时以裁判机为准。'),
        TextButton(
          onPressed: busy ? null : send,
          child: const Text('手动发送进球候选'),
        ),
      ],
    ),
  );
}

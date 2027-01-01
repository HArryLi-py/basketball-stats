import 'dart:async';

import 'shot_notice.dart';

import 'dart:convert';
import 'dart:io';

typedef CandidateHandler = void Function(String message);
typedef ShotHandler = FutureOr<void> Function(ShotNotice notice);

class LanHost {
  HttpServer? _server;
  String? pin;
  List<String> addresses = [];
  Future<List<String>> start(
    String pin,
    CandidateHandler onCandidate, {
    ShotHandler? onShot,
    Map<String, dynamic> Function()? board,
  }) async {
    await stop();
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 43871);
    _server = server;
    this.pin = pin;
    server.listen((request) async {
      try {
        if (request.method != 'POST' ||
            request.uri.path != '/candidate' ||
            request.contentLength > 2048) {
          request.response.statusCode = 400;
          return;
        }
        final body = <int>[];
        await for (final bytes in request.timeout(const Duration(seconds: 4))) {
          if (body.length + bytes.length > 2048) {
            request.response.statusCode = 413;
            return;
          }
          body.addAll(bytes);
        }
        final text = utf8.decode(body);
        final data = jsonDecode(text);
        if (data is! Map || data['pin'] != pin) {
          request.response.statusCode = 403;
          return;
        }
        if (!identical(_server, server)) {
          request.response.statusCode = 409;
          return;
        }
        if (data['readBoard'] == true && board != null) {
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(board()));
          return;
        }
        if (data['matchId'] != null && data['matchId'] != board?.call()['id']) {
          request.response.statusCode = 409;
          return;
        }
        if (data.containsKey('shot')) {
          final notice = ShotNotice.fromJson(data['shot']);
          if (notice == null || onShot == null) {
            request.response.statusCode = 400;
            return;
          }
          await onShot(notice);
          request.response.statusCode = 202;
          return;
        }
        final message = data['message'];
        if (message is! String || message.isEmpty || message.length > 80) {
          request.response.statusCode = 400;
          return;
        }
        onCandidate(message);
        request.response.statusCode = 202;
      } catch (_) {
        request.response.statusCode = 400;
      } finally {
        try {
          await request.response.close();
        } catch (_) {}
      }
    });
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    addresses = interfaces
        .expand((i) => i.addresses)
        .map((a) => a.address)
        .toList();
    return addresses;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    pin = null;
    addresses = [];
    await s?.close(force: true);
  }
}

Future<void> sendCandidate(String address, String pin, String message) =>
    _send(address, pin, {'message': message});

Future<void> sendShotNotice(
  String address,
  String pin,
  ShotNotice notice, [
  String? matchId,
]) => _send(address, pin, {'shot': notice.toJson(), 'matchId': ?matchId});

Future<Map<String, dynamic>> readBoard(String address, String pin) async {
  final raw = await _send(address, pin, {'readBoard': true});
  final d = jsonDecode(raw);
  if (d is! Map<String, dynamic> ||
      d['id'] is! String ||
      d['title'] is! String ||
      d['period'] is! String ||
      d['limit'] is! int ||
      d['time'] is! int ||
      d['rest'] is! int ||
      d['shot'] != null && d['shot'] is! int ||
      d['teams'] is! List ||
      d['teams'].length != 2 ||
      (d['teams'] as List).any((s) => s is! String) ||
      ['scores', 'fouls', 'timeouts'].any(
        (k) =>
            d[k] is! List ||
            (d[k] as List).length != 2 ||
            (d[k] as List).any((v) => v is! int),
      )) {
    throw const FormatException('无效记分牌');
  }
  return d;
}

Future<String> _send(
  String address,
  String pin,
  Map<String, Object> data,
) async {
  final ip = InternetAddress.tryParse(address);
  if (ip == null || ip.type != InternetAddressType.IPv4) {
    throw const FormatException('请输入 IPv4 地址');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    final req = await client
        .postUrl(Uri.http('$address:43871', '/candidate'))
        .timeout(const Duration(seconds: 5));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'pin': pin, ...data}));
    final response = await req.close().timeout(const Duration(seconds: 5));
    if (data['readBoard'] == true && response.statusCode == 200) {
      final bytes = <int>[];
      await for (final part in response.timeout(const Duration(seconds: 4))) {
        if (bytes.length + part.length > 4096) {
          throw const FormatException('记分牌数据过大');
        }
        bytes.addAll(part);
      }
      return utf8.decode(bytes);
    }
    if (response.statusCode != 202) {
      throw HttpException('连接失败，状态码 ${response.statusCode}');
    }
    return '';
  } finally {
    client.close(force: true);
  }
}

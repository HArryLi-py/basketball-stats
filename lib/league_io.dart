import 'dart:convert';
import 'dart:io';

class LeagueRejected extends FormatException {
  const LeagueRejected(super.message);
}

Future<Object?> requestLeague(Uri url, String token, String? payload) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<Object?> send() async {
    final request = await client.openUrl(payload == null ? 'GET' : 'PUT', url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (payload != null) {
      final bytes = utf8.encode(payload);
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const LeagueRejected('令牌无效或没有本场权限，请重新连接');
    }
    if (response.statusCode == 409) {
      throw const LeagueRejected('场次或版本冲突，请核对网站记录');
    }
    if (response.statusCode == 422) {
      throw const LeagueRejected('网站未通过数据校验，请核对本场记分');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw FormatException('网站未接收（HTTP ${response.statusCode}）');
    }
    final bytes = <int>[];
    await for (final c in response) {
      if (bytes.length + c.length > 1024 * 1024) {
        throw const FormatException('赛程数据过大');
      }
      bytes.addAll(c);
    }
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException('网站未返回有效的 JSON 数据');
    }
  }

  try {
    return await send().timeout(const Duration(seconds: 10));
  } finally {
    client.close(force: true);
  }
}

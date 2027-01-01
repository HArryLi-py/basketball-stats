import 'dart:async';

import 'shot_notice.dart';

typedef CandidateHandler = void Function(String message);
typedef ShotHandler = FutureOr<void> Function(ShotNotice notice);

class LanHost {
  String? pin;
  List<String> addresses = [];
  Future<List<String>> start(
    String pin,
    CandidateHandler onCandidate, {
    ShotHandler? onShot,
    Map<String, dynamic> Function()? board,
  }) async => throw UnsupportedError('浏览器不支持作为裁判机，请使用手机应用');
  Future<void> stop() async {}
}

Future<void> sendCandidate(String address, String pin, String message) async =>
    throw UnsupportedError('浏览器暂不支持此连接方式');

Future<void> sendShotNotice(
  String address,
  String pin,
  ShotNotice notice, [
  String? matchId,
]) async => throw UnsupportedError('浏览器暂不支持此连接方式');

Future<Map<String, dynamic>> readBoard(String address, String pin) async =>
    throw UnsupportedError('需手机应用');

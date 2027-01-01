import 'package:flutter/services.dart';

/// The camera, reviewer and scoreboard may be stacked above a running game.
class KeepScreen {
  static final _owners = <Object>{};
  static void set(Object owner, bool enabled) {
    final before = _owners.isNotEmpty;
    if (enabled) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    if (before != _owners.isNotEmpty) {
      const MethodChannel('basketball/live_ball')
          .invokeMethod<void>('keepAwake', _owners.isNotEmpty)
          .catchError((Object _) {});
    }
  }
}

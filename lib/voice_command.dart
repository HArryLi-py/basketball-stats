import 'courtside.dart';

/// 将常用中文口令转换为单一事件；不明确或包含多个事件时返回 null。
String? parseVoiceCommand(String text) {
  final s = text
      .replaceAll(RegExp(r'[\s，。,.！!、]'), '')
      .replaceAll('封盖', '盖帽')
      .replaceAll('进攻篮板', '前场篮板')
      .replaceAll('防守篮板', '后场篮板')
      .replaceAll('二分', '两分')
      .replaceAll('2分', '两分')
      .replaceAll('3分', '三分');
  final misses = RegExp(
    r'没(?:有)?(?:投)?(?:命中|进球?|中)|未(?:能)?(?:投)?(?:命中|进球?|中)|不(?:进|中)|投丢|投失|打铁|投偏|罚丢',
  );
  final clean = s.replaceAll(misses, '');
  final missed = clean != s;
  if (RegExp(r'没|未|并非|不是|不算|不记|不加|取消(?!资格犯规)|撤销|无效|别记|不要|更正|改成|改判|不对|算错')
      .hasMatch(clean)) {
    return null;
  }
  final matches = <String>{};
  final shotTypes = {'两分': '两分', '三分': '三分', '罚球': '罚球'};
  for (final entry in shotTypes.entries) {
    if (!s.contains(entry.key)) continue;
    final made = RegExp(r'命中|投进|进了|得分|进球|进$').hasMatch(clean);
    if (missed && made) return null;
    if (missed) {
      matches.add('${entry.value}未中');
    } else if (made) {
      matches.add('${entry.value}命中');
    } else {
      return null;
    }
  }
  var words = s;
  for (final action in [
    ...foulActions.skip(1),
    '被犯规',
    '前场篮板',
    '后场篮板',
    ...violations,
    '犯规',
    '篮板',
    '助攻',
    '抢断',
    '失误',
    '盖帽',
    '争球',
    '受伤',
    '伤退',
  ]) {
    if (words.contains(action)) {
      if (missed) return null;
      matches.add(action);
      words = words.replaceAll(action, '');
    }
  }
  return matches.length == 1 ? matches.single : null;
}

typedef VoiceEntry = ({int team, String player, String action});

String _compact(String text) =>
    text.replaceAll(RegExp(r'[\s，。,.！!、：:；;·]'), '');

final _number = RegExp(r'([0-9零〇一二两三四五六七八九十]{1,3})号');
final _rosterNumber = RegExp(r'^#?([0-9]{1,3})号?');

String? _jersey(String digits) {
  final numeric = int.tryParse(digits);
  if (numeric != null) {
    // 0 and 00 can be different jersey numbers.
    return digits == '00' ? '00' : numeric.toString();
  }
  const chineseDigits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (digits.contains('十')) {
    final parts = digits.split('十');
    if (parts.length != 2 || parts.any((p) => p.length > 1)) return null;
    final tens = parts[0].isEmpty ? 1 : chineseDigits[parts[0]];
    final ones = parts[1].isEmpty ? 0 : chineseDigits[parts[1]];
    return tens == null || ones == null ? null : (10 * tens + ones).toString();
  }
  final converted = digits.split('').map((d) => chineseDigits[d]).toList();
  if (converted.any((d) => d == null)) return null;
  return _jersey(converted.join());
}

String? jerseyOnRoster(String player) {
  final digits = _rosterNumber.firstMatch(_compact(player))?.group(1);
  return digits == null ? null : _jersey(digits);
}

/// Resolves a single action and an unambiguous roster entry.
VoiceEntry? resolveVoiceEntry(
  String transcript,
  List<String> teams,
  List<List<String>> rosters, {
  int? selectedTeam,
  String? selectedPlayer,
}) {
  final action = parseVoiceCommand(transcript);
  if (action == null) return null;
  final text = _compact(transcript);
  final namedTeams = <int>{
    if (text.contains('主队')) 0,
    if (text.contains('客队')) 1,
    for (var i = 0; i < teams.length; i++)
      if (_compact(teams[i]).isNotEmpty && text.contains(_compact(teams[i]))) i,
  };
  if (namedTeams.length > 1) return null;

  final numberTokens = _number.allMatches(text).toList();
  final requestedNumbers = numberTokens
      .map((m) => _jersey(m.group(1)!))
      .toSet();
  if (requestedNumbers.length > 1 || requestedNumbers.contains(null)) {
    return null;
  }

  final matches = <VoiceEntry>[];
  var matchedName = false;
  for (var i = 0; i < rosters.length; i++) {
    for (final player in rosters[i]) {
      final label = _compact(player);
      final rosterMatch = _rosterNumber.firstMatch(label);
      final name = rosterMatch == null
          ? label
          : label.substring(rosterMatch.end);
      final named = name.isNotEmpty && text.contains(name);
      matchedName |= named;
      if (namedTeams.isNotEmpty && !namedTeams.contains(i)) continue;
      final number = rosterMatch == null
          ? null
          : _jersey(rosterMatch.group(1)!);
      if (requestedNumbers.isNotEmpty && !requestedNumbers.contains(number)) {
        continue;
      }
      if (named || requestedNumbers.isNotEmpty) {
        matches.add((team: i, player: player, action: action));
      }
    }
  }
  // A spoken name narrows candidates when two rosters share a jersey number.
  if (matchedName) {
    matches.removeWhere((entry) {
      final name = _compact(entry.player).replaceFirst(_rosterNumber, '');
      return name.isEmpty || !text.contains(name);
    });
  }
  if (matches.length == 1) return matches.single;
  if (matches.isNotEmpty ||
      namedTeams.isNotEmpty ||
      requestedNumbers.isNotEmpty ||
      matchedName) {
    return null;
  }
  final isActionOnly = RegExp(
    r'^(?:给他|给她|帮我|记|加|一个|一次|他|她)*(?:(?:两分|二分|2分|三分|3分|罚球)球?(?:命中|投进了?|没(?:有)?(?:投)?(?:命中|进球?|中)|未(?:能)?(?:投)?(?:命中|进球?|中)|不中|不进|投丢|投失|打铁|投偏|罚丢|进了?|得分)|犯规|篮板|助攻|抢断|失误|封盖|盖帽|前场篮板|后场篮板|技术犯规|投篮犯规|进攻犯规|违体犯规|走步|二次运球|争球)$',
  ).hasMatch(text);
  return isActionOnly && selectedTeam != null && selectedPlayer != null
      ? (team: selectedTeam, player: selectedPlayer, action: action)
      : null;
}

String? voiceControl(String text) => switch (_compact(text)) {
  '暂停计时' || '停表' || '暂停比赛' => '停表',
  '继续计时' || '开表' || '开始计时' => '开表',
  '主队暂停' || '主队请求暂停' => '主队暂停',
  '客队暂停' || '客队请求暂停' => '客队暂停',
  '重置进攻' || '重置进攻时间' => '重置进攻',
  '短重置' => '短重置',
  _ => null,
};

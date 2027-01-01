class LeagueRejected extends FormatException {
  const LeagueRejected(super.message);
}

Future<Object?> requestLeague(Uri url, String token, String? payload) async =>
    throw const FormatException('请在手机应用中连接联赛网站');

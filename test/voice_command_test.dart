import 'package:flutter_test/flutter_test.dart';
import 'package:basketball_stats/voice_command.dart';

void main() {
  test('否定和复合口令不能把未命中误算成得分', () {
    for (final phrase in [
      '三分未命中',
      '三分球未能命中',
      '三分没投进',
      '三分没有进',
      '三分打铁',
      '三分没中',
      '三分投失',
    ]) {
      expect(parseVoiceCommand(phrase), '三分未中', reason: phrase);
    }
    expect(parseVoiceCommand('客队七号罚球没有命中'), '罚球未中');
    expect(parseVoiceCommand('主队八号两分命中'), '两分命中');
    expect(parseVoiceCommand('三分进了不算'), isNull);
    expect(parseVoiceCommand('两分未命中但三分命中'), isNull);
    expect(parseVoiceCommand('三分未命中还有篮板'), isNull);
    expect(parseVoiceCommand('三分不是命中'), isNull);
    expect(
      resolveVoiceEntry(
        '三分未命中',
        ['主队', '客队'],
        [
          ['7'],
          [],
        ],
        selectedTeam: 0,
        selectedPlayer: '7',
      )?.action,
      '三分未中',
    );
  });
  test('中文语音口令和歧义处理', () {
    expect(parseVoiceCommand('两分投进了'), '两分命中');
    expect(parseVoiceCommand('三分没进'), '三分未中');
    expect(parseVoiceCommand('给他记一个犯规'), '犯规');
    expect(parseVoiceCommand('两分'), isNull);
    expect(parseVoiceCommand('两分进了，还有犯规'), isNull);
  });
  test('一句话找球队、号码、事件，拒绝重号和否定', () {
    final teams = ['一班', '二班'];
    final players = [
      ['7 小明', '12 阿刚'],
      ['7 张华', '22 赵新'],
    ];
    const shot = (team: 0, player: '7 小明', action: '三分命中');
    expect(resolveVoiceEntry('一班七号三分命中', teams, players), shot);
    expect(resolveVoiceEntry('主队7号投进三分', teams, players), shot);
    expect(resolveVoiceEntry('张华犯规', teams, players), (
      team: 1,
      player: '7 张华',
      action: '犯规',
    ));
    expect(resolveVoiceEntry('客队二十二号犯规', teams, players), (
      team: 1,
      player: '22 赵新',
      action: '犯规',
    ));
    expect(resolveVoiceEntry('7号三分命中', teams, players), isNull);
    expect(resolveVoiceEntry('主队十二号没有犯规', teams, players), isNull);
    expect(resolveVoiceEntry('主队7号张华犯规', teams, players), isNull);
    expect(
      resolveVoiceEntry(
        '犯规',
        teams,
        players,
        selectedTeam: 0,
        selectedPlayer: '7 小明',
      ),
      (team: 0, player: '7 小明', action: '犯规'),
    );
  });
}

import 'package:basketball_stats/jersey_consensus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a jersey needs two frames at a similar position before it is shown',
    () {
      final votes = JerseyConsensus();
      const first = JerseyReading('23', .40, .50, .30);
      const nearby = JerseyReading('23', .45, .51, .30);
      const distant = JerseyReading('23', .86, .50, .30);
      expect(votes.observe(0, [first, nearby]), isEmpty);
      expect(votes.observe(0, [first]), isEmpty);
      expect(votes.observe(600, [distant]), isEmpty);
      expect(votes.near(600), isEmpty);
      expect(votes.observe(1200, [nearby]), isNotEmpty);
      expect(votes.near(1200), ['23']);
      expect(votes.near(3100), isEmpty);
    },
  );

  test('digits keep a leading zero and invalid readings are rejected', () {
    final reading = JerseyReading.parse({
      'number': '00',
      'x': .4,
      'y': .5,
      'height': .3,
    });
    expect(reading?.number, '00');
    expect(
      JerseyReading.parse({'number': '10:24', 'x': .4, 'y': .5, 'height': .3}),
      isNull,
    );
    expect(
      JerseyReading.parse({'number': '23', 'x': -1, 'y': .5, 'height': .3}),
      isNull,
    );
  });
}

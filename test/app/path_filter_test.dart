import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/path_filter.dart';

void main() {
  test('drop rules', () {
    expect(
      pathFilterCommand(width: PathWidth.any, traffic: PathTraffic.radioFloods),
      'set fr any pb=* d',
    );
    expect(
      pathFilterCommand(width: PathWidth.one, traffic: PathTraffic.bridge),
      'set fr any pb=1 m=b d',
    );
    expect(
      pathFilterCommand(width: PathWidth.two, traffic: PathTraffic.crossover),
      'set fr any pb=2 m=c d',
    );
    expect(
      pathFilterCommand(
        width: PathWidth.three,
        traffic: PathTraffic.bridgeAndCrossover,
      ),
      'set fr any pb=3 m=bc d',
    );
  });

  test('limit rules end in the packets a minute', () {
    expect(
      pathFilterCommand(
        width: PathWidth.twoAndUp,
        traffic: PathTraffic.radioFloods,
        perMinute: 10,
      ),
      'set fr any pb=2+ q=10',
    );
    expect(
      pathFilterCommand(
        width: PathWidth.one,
        traffic: PathTraffic.bridgeAndCrossover,
        perMinute: 65534,
      ),
      'set fr any pb=1 m=bc q=65534',
    );
  });

  test('limits from 1 to 65534', () {
    expect(parsePathLimit('1'), 1);
    expect(parsePathLimit(' 10 '), 10);
    expect(parsePathLimit('65534'), 65534);
    expect(parsePathLimit('0'), isNull);
    expect(parsePathLimit('65535'), isNull);
    expect(parsePathLimit('1.5'), isNull);
    expect(parsePathLimit(''), isNull);
    expect(pathLimitSuggested, 10);
  });
}

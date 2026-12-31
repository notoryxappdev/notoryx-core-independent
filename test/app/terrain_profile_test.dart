import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/terrain_profile.dart';

void main() {
  group('fresnelRadius', () {
    test('10 km at 915 MHz is about 28.6 m at the middle', () {
      final r = fresnelRadius(d1: 5000, d2: 5000, mhz: 915);
      expect(r, closeTo(28.6, 0.1));
    });

    test('is zero at the ends', () {
      expect(fresnelRadius(d1: 0, d2: 10000, mhz: 915), 0);
      expect(fresnelRadius(d1: 10000, d2: 0, mhz: 915), 0);
    });

    test('is narrower at a higher frequency', () {
      final low = fresnelRadius(d1: 5000, d2: 5000, mhz: 433);
      final mid = fresnelRadius(d1: 5000, d2: 5000, mhz: 915);
      final high = fresnelRadius(d1: 5000, d2: 5000, mhz: 2400);
      expect(low, greaterThan(mid));
      expect(mid, greaterThan(high));
    });
  });

  group('analyseProfile', () {
    List<double> flat([double height = 0]) =>
        List.filled(terrainSamples, height);

    test('high antennas over flat ground are Fresnel-clear', () {
      final p = analyseProfile(
        elevations: flat(),
        totalMetres: 10000,
        startHeight: 60,
        endHeight: 60,
        mhz: 915,
      );
      expect(p.lineOfSightClear, isTrue);
      expect(p.verdict, FresnelVerdict.clear);
      expect(p.worstPercent, greaterThanOrEqualTo(60));
    });

    test('a ridge can leave line of sight but not the Fresnel zone', () {
      final ground = flat();
      ground[terrainSamples ~/ 2] = 20;
      final p = analyseProfile(
        elevations: ground,
        totalMetres: 10000,
        startHeight: 30,
        endHeight: 30,
        mhz: 915,
      );
      expect(p.lineOfSightClear, isTrue);
      expect(p.verdict, FresnelVerdict.partial);
      expect(p.worstPercent, inInclusiveRange(0, 59));
    });

    test('a hill above the line blocks it', () {
      final ground = flat();
      ground[terrainSamples ~/ 2] = 80;
      final p = analyseProfile(
        elevations: ground,
        totalMetres: 10000,
        startHeight: 30,
        endHeight: 30,
        mhz: 915,
      );
      expect(p.lineOfSightClear, isFalse);
      expect(p.verdict, FresnelVerdict.blocked);
      expect(p.worstRatio, lessThan(0));
    });

    test('the beam runs from antenna top to antenna top', () {
      final ground = flat(100);
      final p = analyseProfile(
        elevations: ground,
        totalMetres: 2000,
        startHeight: 5,
        endHeight: 15,
        mhz: 915,
      );
      expect(p.samples.first.beam, 105);
      expect(p.samples.last.beam, 115);
      expect(p.samples.first.fresnel, 0);
      expect(p.samples.last.fresnel, 0);
    });

    test('too few heights gives an empty profile', () {
      final p = analyseProfile(
        elevations: const [1],
        totalMetres: 100,
        startHeight: 1,
        endHeight: 1,
        mhz: 915,
      );
      expect(p.samples, isEmpty);
      expect(p.worstRatio, isNull);
    });
  });

  test('pathPoints spaces points evenly with both ends', () {
    final pts = pathPoints(const LatLng(0, 0), const LatLng(1, 2), 3);
    expect(pts, hasLength(3));
    expect(pts[1].latitude, closeTo(0.5, 1e-9));
    expect(pts[1].longitude, closeTo(1, 1e-9));
    expect(pts.last, const LatLng(1, 2));
  });

  // One metre long waves keep the sums easy to do by hand.
  const oneMetreWave = 299.792458;

  test('worked by hand: Fresnel radius', () {
    // √(1 × 1000 × 1000 ÷ 2000) = √500
    expect(
      fresnelRadius(d1: 1000, d2: 1000, mhz: oneMetreWave),
      closeTo(22.3607, 1e-4),
    );
  });

  test('worked by hand: the curve of the earth', () {
    // 5000 × 5000 ÷ (2 × 4/3 × 6371000) = 1.4715 m, and ÷ (2 × 6371000)
    // = 1.9620 m without any bending.
    expect(earthBulge(5000, 5000), closeTo(1.4715, 1e-4));
    expect(earthBulge(5000, 5000, factor: 1), closeTo(1.9620, 1e-4));
  });

  group('what the ground does to a path', () {
    PathProfile path(List<double?> ground, {double height = 10}) =>
        analyseProfile(
          elevations: ground,
          totalMetres: 1000,
          startHeight: height,
          endHeight: height,
          mhz: 915,
        );

    test('the ends don’t count toward the smallest clearance', () {
      // A valley: 60 m down between two hilltops.
      final p = path([100, 40, 40, 40, 100]);
      expect(p.smallestClearance, closeTo(70, 0.1));
    });

    test('each blocked stretch has its worst point', () {
      final p = path([0, 12, 30, 11, 0, 20, 0]);
      expect(p.lineOfSightClear, isFalse);
      expect(p.blockedStretches, [
        (first: 1, last: 3, worst: 2),
        (first: 5, last: 5, worst: 5),
      ]);
      expect(p.smallestClearance, closeTo(-20, 0.1));
    });

    test('missing ground is neither clear nor blocked', () {
      final gap = path([0, 0, null, 0, 0]);
      expect(gap.missing, 1);
      expect(gap.samples[2].ground, isNull);
      expect(gap.verdict, FresnelVerdict.unknown);
      // A hill that is known still blocks.
      expect(path([0, 50, null, 0, 0]).verdict, FresnelVerdict.blocked);
      // Without the ground under an antenna there's no line to draw.
      final noEnd = path([null, 0, 0]);
      expect(noEnd.samples, isEmpty);
      expect(noEnd.verdict, FresnelVerdict.unknown);
    });

    test('bending less brings the ground closer', () {
      PathProfile far(double factor) => analyseProfile(
        elevations: List.filled(5, 0),
        totalMetres: 20000,
        startHeight: 30,
        endHeight: 30,
        mhz: 915,
        earthFactor: factor,
      );
      expect(
        far(1).smallestClearance,
        lessThan(far(standardEarthFactor).smallestClearance!),
      );
    });
  });
}

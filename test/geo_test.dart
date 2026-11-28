import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:nexus/services/geo.dart';

void main() {
  const cp = LatLng(28.6315, 77.2167); // Connaught Place
  const aiims = LatLng(28.5672, 77.2100);

  test('meters is zero for the same point and symmetric', () {
    expect(meters(cp, cp), 0);
    expect(meters(cp, aiims), closeTo(meters(aiims, cp), 0.001));
  });

  test('Connaught Place to AIIMS is about 7 km', () {
    final d = meters(cp, aiims);
    expect(d, inInclusiveRange(7000, 7500));
  });

  test('ETA scales distance by the road factor at the ambulance speed', () {
    final d = meters(cp, aiims);
    expect(etaSeconds(cp, aiims), closeTo(d * roadFactor / ambulanceSpeedMps, 0.001));
    expect(etaSeconds(cp, cp), 0);
  });

  test('formatEta handles unknown, now, seconds and minutes', () {
    expect(formatEta(null), '-');
    expect(formatEta(0.2), 'now');
    expect(formatEta(45), '45 s');
    expect(formatEta(61), '2 min');
    expect(formatEta(600), '10 min');
  });

  test('formatKm switches precision at 10 km', () {
    expect(formatKm(3.14159), '3.1 km');
    expect(formatKm(12.6), '13 km');
  });
}

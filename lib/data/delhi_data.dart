import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../models/models.dart';

/// Simulated hospitals around Delhi NCR.
///
/// Names and approximate locations are real; bed counts and specialties are
/// invented for the demo. In production these come from live hospital feeds.
List<Hospital> seedHospitals(Random rng) {
  Hospital h(String id, String name, String area, double lat, double lng, Set<Condition> s, int cap) {
    final free = 3 + rng.nextInt((cap * 0.45).round());
    return Hospital(
      id: id,
      name: name,
      area: area,
      location: LatLng(lat, lng),
      specialties: s,
      capacity: cap,
      freeBeds: free.clamp(0, cap),
    );
  }

  const c = Condition.cardiac;
  const st = Condition.stroke;
  const t = Condition.trauma;
  const bu = Condition.burns;
  const br = Condition.breathing;
  const m = Condition.maternity;

  return [
    h('aiims', 'AIIMS Delhi', 'Ansari Nagar', 28.5672, 77.2100, {c, st, t, bu, br, m}, 40),
    h('safdarjung', 'Safdarjung Hospital', 'Ansari Nagar West', 28.5686, 77.2067, {c, t, bu, br, m}, 36),
    h('gangaram', 'Sir Ganga Ram Hospital', 'Rajinder Nagar', 28.6384, 77.1888, {c, st, t, br, m}, 30),
    h('lnjp', 'Lok Nayak Hospital', 'Delhi Gate', 28.6366, 77.2394, {t, bu, br, m}, 34),
    h('rml', 'Dr RML Hospital', 'Baba Kharak Singh Marg', 28.6258, 77.2007, {c, st, t, m}, 28),
    h('maxsaket', 'Max Super Speciality Hospital', 'Saket', 28.5276, 77.2119, {c, st, t, br}, 26),
    h('escorts', 'Fortis Escorts Heart Institute', 'Okhla', 28.5603, 77.2740, {c, st}, 20),
    h('apollo', 'Indraprastha Apollo Hospital', 'Sarita Vihar', 28.5411, 77.2837, {c, st, t, br, m}, 30),
    h('blk', 'BLK-Max Super Speciality Hospital', 'Pusa Road', 28.6439, 77.1795, {c, st, br, m}, 24),
    h('gtb', 'GTB Hospital', 'Dilshad Garden', 28.6838, 77.3068, {t, bu, br}, 28),
    h('medanta', 'Medanta - The Medicity', 'Gurugram', 28.4396, 77.0427, {c, st, t}, 26),
  ];
}

const double _latMin = 28.50, _latMax = 28.70, _lngMin = 77.10, _lngMax = 77.30;

/// A random point inside the Delhi demo area.
LatLng randomDelhiPoint(Random rng) => LatLng(
      _latMin + rng.nextDouble() * (_latMax - _latMin),
      _lngMin + rng.nextDouble() * (_lngMax - _lngMin),
    );

/// Simulated ambulance fleet, spread over the demo area.
List<Ambulance> seedAmbulances(Random rng, {int count = 15}) {
  return List.generate(count, (i) {
    final n = (i + 1).toString().padLeft(2, '0');
    final amb = Ambulance(
      id: 'amb$n',
      callsign: 'DL-AMB-$n',
      position: randomDelhiPoint(rng),
    );
    // A few units start on other calls, as a live feed would show.
    if (i % 5 == 4) {
      amb.state = AmbulanceState.busy;
      amb.busyRemaining = 60 + rng.nextInt(240).toDouble();
    }
    return amb;
  });
}

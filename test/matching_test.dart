import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/data/delhi_data.dart';
import 'package:nexus/models/models.dart';
import 'package:nexus/services/geo.dart';
import 'package:nexus/services/matching.dart';

EmergencyRequest request(Condition c) => EmergencyRequest(
      id: 'T-1',
      patientName: 'Test',
      age: 40,
      condition: c,
      severity: Severity.critical,
      notes: '',
      location: demoPatientLocation,
    );

void main() {
  late List<Hospital> hospitals;

  setUp(() => hospitals = seedHospitals(Random(1)));

  test('weights add up to one', () {
    expect(weightEta + weightSpecialty + weightBeds, closeTo(1.0, 1e-9));
  });

  test('every score stays between 0 and 1', () {
    for (final c in Condition.values) {
      for (final m in rankHospitals(hospitals, request(c))) {
        expect(m.score, inInclusiveRange(0.0, 1.0));
      }
    }
  });

  test('hospitals without the specialty are unsuitable and rank below suitable ones', () {
    final ranked = rankHospitals(hospitals, request(Condition.burns));
    final firstUnsuitable = ranked.indexWhere((m) => !m.suitable);
    expect(firstUnsuitable, greaterThan(0));
    expect(ranked.skip(firstUnsuitable).every((m) => !m.suitable), isTrue);
    expect(ranked.first.hospital.supports(Condition.burns), isTrue);
    // Fortis Escorts is a heart institute with no burns unit.
    final escorts = ranked.firstWhere((m) => m.hospital.id == 'escorts');
    expect(escorts.suitable, isFalse);
    expect(escorts.specialtyScore, 0);
  });

  test('a hospital with no free beds is unsuitable and scores zero for beds', () {
    final req = request(Condition.cardiac);
    final best = rankHospitals(hospitals, req).first.hospital;
    best.freeBeds = 0;
    final after = rankHospitals(hospitals, req);
    expect(after.first.hospital.id, isNot(best.id));
    final full = after.firstWhere((m) => m.hospital.id == best.id);
    expect(full.suitable, isFalse);
    expect(full.bedScore, 0);
  });

  test('closer hospitals score higher on ETA', () {
    final req = request(Condition.other);
    final ranked = rankHospitals(hospitals, req);
    final nearest = ranked.reduce((a, b) => a.etaSeconds < b.etaSeconds ? a : b);
    final farthest = ranked.reduce((a, b) => a.etaSeconds > b.etaSeconds ? a : b);
    expect(nearest.etaScore, greaterThan(farthest.etaScore));
  });

  test('more free beds raise the bed score until the cap', () {
    final req = request(Condition.cardiac);
    final h = hospitals.first;
    h.freeBeds = 2;
    final low = scoreHospital(h, req).bedScore;
    h.freeBeds = 6;
    final mid = scoreHospital(h, req).bedScore;
    h.freeBeds = 30;
    final high = scoreHospital(h, req).bedScore;
    expect(mid, greaterThan(low));
    expect(high, 1.0);
  });

  test('"other" emergencies match every hospital on specialty', () {
    for (final m in rankHospitals(hospitals, request(Condition.other))) {
      expect(m.specialtyScore, 1.0);
    }
  });
}

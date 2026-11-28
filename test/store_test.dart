import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/models/models.dart';
import 'package:nexus/services/geo.dart';
import 'package:nexus/state/nexus_store.dart';

NexusStore newStore() => NexusStore(useMapTiles: false, autoStart: false);

EmergencyRequest newRequest(NexusStore s, {Severity severity = Severity.critical, Condition c = Condition.cardiac}) =>
    s.createRequest(
      patientName: 'Asha',
      age: 52,
      condition: c,
      severity: severity,
      notes: 'Chest pain',
      location: demoPatientLocation,
    );

/// Makes every unit busy "forever" so nothing is available.
void blockFleet(NexusStore s) {
  for (final a in s.ambulances) {
    a.state = AmbulanceState.busy;
    a.busyRemaining = 1e9;
  }
}

/// Ticks until [done] holds, failing if it never does.
void runUntil(NexusStore s, bool Function() done, {double dt = 5, int maxTicks = 2000}) {
  for (var i = 0; i < maxTicks; i++) {
    if (done()) return;
    s.tick(dt);
  }
  fail('simulation did not reach the expected state');
}

void main() {
  test('a new request starts as Requested with no hospital or unit', () {
    final s = newStore();
    final r = newRequest(s);
    expect(r.status, RequestStatus.requested);
    expect(r.hospitalId, isNull);
    expect(r.ambulanceId, isNull);
    expect(s.activeRequest, same(r));
    expect(r.id, startsWith('NX-'));
  });

  test('blank patient name becomes "Unknown patient"', () {
    final s = newStore();
    final r = s.createRequest(
      patientName: '   ',
      age: null,
      condition: Condition.other,
      severity: Severity.stable,
      notes: '',
      location: demoPatientLocation,
    );
    expect(r.patientName, 'Unknown patient');
  });

  test('dispatch assigns the nearest available ambulance and reserves a bed', () {
    final s = newStore();
    final r = newRequest(s);
    final hospital = s.matchesFor(r).first.hospital;
    final bedsBefore = hospital.freeBeds;

    final available = s.ambulances.where((a) => a.state == AmbulanceState.available).toList();
    available.sort((a, b) => meters(a.position, r.location).compareTo(meters(b.position, r.location)));
    final nearest = available.first;

    s.dispatch(r, hospital.id);

    expect(r.status, RequestStatus.dispatched);
    expect(r.hospitalId, hospital.id);
    expect(r.ambulanceId, nearest.id);
    expect(nearest.state, AmbulanceState.toScene);
    expect(hospital.freeBeds, bedsBefore - 1);
    expect(r.waitingForUnit, isFalse);
  });

  test('with no free ambulance the request queues, then gets a unit when one frees up', () {
    final s = newStore();
    blockFleet(s);
    final r = newRequest(s);
    s.dispatch(r, s.hospitals.first.id);

    expect(r.status, RequestStatus.requested);
    expect(r.waitingForUnit, isTrue);
    expect(r.ambulanceId, isNull);

    final freed = s.ambulances.first..state = AmbulanceState.available;
    s.tick(0.01);

    expect(r.waitingForUnit, isFalse);
    expect(r.status, RequestStatus.dispatched);
    expect(r.ambulanceId, freed.id);
  });

  test('queued critical requests are served before stable ones', () {
    final s = newStore();
    blockFleet(s);
    final stable = newRequest(s, severity: Severity.stable);
    s.dispatch(stable, s.hospitals.first.id);
    final critical = newRequest(s, severity: Severity.critical);
    s.dispatch(critical, s.hospitals.first.id);

    s.ambulances.first.state = AmbulanceState.available;
    s.tick(0.01);

    expect(critical.status, RequestStatus.dispatched);
    expect(stable.waitingForUnit, isTrue);
  });

  test('the ambulance drives Requested -> Dispatched -> En route -> Arrived in order', () {
    final s = newStore();
    final r = newRequest(s);
    s.dispatch(r, s.matchesFor(r).first.hospital.id);

    final seen = <RequestStatus>[r.status];
    runUntil(s, () {
      if (seen.last != r.status) seen.add(r.status);
      return r.status == RequestStatus.arrived;
    });

    expect(seen, [RequestStatus.dispatched, RequestStatus.enRoute, RequestStatus.arrived]);
    for (final step in [
      RequestStatus.requested,
      RequestStatus.dispatched,
      RequestStatus.enRoute,
      RequestStatus.arrived,
    ]) {
      expect(r.timeline.containsKey(step), isTrue, reason: '${step.label} should be timestamped');
    }
    final amb = s.ambulanceById(r.ambulanceId)!;
    expect(amb.state, AmbulanceState.atHospital);
    expect(amb.position, s.hospitalById(r.hospitalId)!.location);
  });

  test('handover needs arrival, then frees the ambulance', () {
    final s = newStore();
    final r = newRequest(s);
    s.dispatch(r, s.matchesFor(r).first.hospital.id);

    s.handOver(r); // too early: ignored
    expect(r.status, RequestStatus.dispatched);

    runUntil(s, () => r.status == RequestStatus.arrived);
    final amb = s.ambulanceById(r.ambulanceId)!;
    s.handOver(r);

    expect(r.status, RequestStatus.handedOver);
    expect(r.isOpen, isFalse);
    expect(amb.state, AmbulanceState.available);
    expect(amb.requestId, isNull);
    expect(s.handedOverCount(r.hospitalId!), 1);
    expect(s.incomingFor(r.hospitalId!), isEmpty);
  });

  test('the crew can confirm pickup early, but only once at the patient', () {
    final s = newStore();
    final r = newRequest(s);
    s.dispatch(r, s.matchesFor(r).first.hospital.id);

    s.confirmPickup(r); // still driving: ignored
    expect(r.status, RequestStatus.dispatched);

    runUntil(s, () => s.ambulanceById(r.ambulanceId)!.state == AmbulanceState.atScene, dt: 2);
    s.confirmPickup(r);
    expect(r.status, RequestStatus.enRoute);
  });

  test('ETA to the patient shrinks as the ambulance drives', () {
    final s = newStore();
    final r = newRequest(s);
    s.dispatch(r, s.matchesFor(r).first.hospital.id);
    final before = s.etaToPatient(r)!;
    s.tick(5);
    final after = s.etaToPatient(r)!;
    expect(after, lessThan(before));
    // Total ETA to the hospital includes the leg to the patient.
    expect(s.etaToHospital(r)!, greaterThan(after));
  });

  test('vitals added by the crew appear on the shared request', () {
    final s = newStore();
    final r = newRequest(s);
    s.addVitals(r, Vitals(heartRate: 110, systolic: 90, diastolic: 60, spo2: 94, note: 'Sweating'));
    expect(r.vitals, hasLength(1));
    expect(r.vitals.last.summary, 'HR 110  ·  BP 90/60  ·  SpO2 94%');
  });

  test('bed adjustments stay between zero and capacity', () {
    final s = newStore();
    final h = s.hospitals.first;
    s.adjustBeds(h.id, -1000);
    expect(h.freeBeds, 0);
    s.adjustBeds(h.id, 1000);
    expect(h.freeBeds, h.capacity);
  });

  test('discarding a request before dispatch removes it', () {
    final s = newStore();
    final r = newRequest(s);
    s.discardRequest(r);
    expect(s.requests, isEmpty);
    expect(s.activeRequest, isNull);
  });

  test('a dispatched request cannot be discarded', () {
    final s = newStore();
    final r = newRequest(s);
    s.dispatch(r, s.matchesFor(r).first.hospital.id);
    s.discardRequest(r);
    expect(s.requests, contains(r));
  });

  test('speed cycles 1x -> 5x -> 20x -> 1x', () {
    final s = newStore();
    s.setSpeed(1);
    s.cycleSpeed();
    expect(s.speed, 5);
    s.cycleSpeed();
    expect(s.speed, 20);
    s.cycleSpeed();
    expect(s.speed, 1);
  });

  test('the same seed gives the same simulated world', () {
    final a = NexusStore(seed: 3, useMapTiles: false, autoStart: false);
    final b = NexusStore(seed: 3, useMapTiles: false, autoStart: false);
    expect(a.hospitals.map((h) => h.freeBeds).toList(), b.hospitals.map((h) => h.freeBeds).toList());
    expect(a.ambulances.first.position, b.ambulances.first.position);
  });
}

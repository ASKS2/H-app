import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';

import '../data/delhi_data.dart';
import '../models/models.dart';
import '../services/geo.dart';
import '../services/matching.dart';

/// Simulated seconds an ambulance waits at the patient before auto-confirming
/// pickup (the crew can confirm earlier from the crew view).
const double autoPickupAfterSeconds = 15;

/// One shared in-memory world: hospitals, ambulances and requests.
///
/// Every screen (citizen, crew, hospital) reads and writes this store, which is
/// what makes the three roles see the same patient brief. A live deployment
/// would replace the seeded data and the tick loop with real feeds.
class NexusStore extends ChangeNotifier {
  NexusStore({int seed = 7, this.useMapTiles = true, bool autoStart = true}) : _rng = Random(seed) {
    hospitals = seedHospitals(_rng);
    ambulances = seedAmbulances(_rng);
    if (autoStart) start();
  }

  /// False in tests so no network tile requests are made.
  final bool useMapTiles;

  final Random _rng;
  late final List<Hospital> hospitals;
  late final List<Ambulance> ambulances;
  final List<EmergencyRequest> requests = [];

  Role? role;
  String? activeRequestId;
  String? crewUnitId;
  String? hospitalViewId;

  /// Simulation speed multiplier: 1, 5 or 20.
  double speed = 5;
  static const speedOptions = [1.0, 5.0, 20.0];

  Timer? _timer;
  double _bedClock = 0;
  int _nextId = 1001;
  static const _tickMs = 250;

  // ---------------------------------------------------------------- lifecycle

  void start() {
    _timer ??= Timer.periodic(const Duration(milliseconds: _tickMs), (_) => tick(_tickMs / 1000 * speed));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  // ------------------------------------------------------------------ lookups

  Hospital? hospitalById(String? id) => id == null ? null : hospitals.where((h) => h.id == id).firstOrNull;
  Ambulance? ambulanceById(String? id) => id == null ? null : ambulances.where((a) => a.id == id).firstOrNull;
  EmergencyRequest? requestById(String? id) => id == null ? null : requests.where((r) => r.id == id).firstOrNull;

  EmergencyRequest? get activeRequest => requestById(activeRequestId);

  /// Patients a hospital should expect, soonest-first by status.
  List<EmergencyRequest> incomingFor(String hospitalId) =>
      requests.where((r) => r.hospitalId == hospitalId && r.isOpen).toList();

  int handedOverCount(String hospitalId) =>
      requests.where((r) => r.hospitalId == hospitalId && r.status == RequestStatus.handedOver).length;

  EmergencyRequest? requestForUnit(String? unitId) => requestById(ambulanceById(unitId)?.requestId);

  List<HospitalMatch> matchesFor(EmergencyRequest r) => rankHospitals(hospitals, r);

  // --------------------------------------------------------------------- ETAs

  /// Seconds until the ambulance reaches the patient (0 once there).
  double? etaToPatient(EmergencyRequest r) {
    final amb = ambulanceById(r.ambulanceId);
    if (amb == null) return null;
    if (amb.state == AmbulanceState.toScene) return etaSeconds(amb.position, r.location);
    return 0;
  }

  /// Seconds until the patient reaches the chosen hospital (estimate if no unit yet).
  double? etaToHospital(EmergencyRequest r) {
    final h = hospitalById(r.hospitalId);
    if (h == null) return null;
    if (r.status == RequestStatus.arrived || r.status == RequestStatus.handedOver) return 0;
    final amb = ambulanceById(r.ambulanceId);
    if (amb == null) return etaSeconds(r.location, h.location);
    if (amb.state == AmbulanceState.toHospital) return etaSeconds(amb.position, h.location);
    return (etaToPatient(r) ?? 0) + etaSeconds(r.location, h.location);
  }

  // ------------------------------------------------------------------ actions

  void setRole(Role? value) {
    role = value;
    if (value == Role.crew && crewUnitId == null) {
      crewUnitId = activeRequest?.ambulanceId ??
          ambulances.where((a) => a.requestId != null).firstOrNull?.id ??
          ambulances.first.id;
    }
    if (value == Role.hospital && hospitalViewId == null) {
      hospitalViewId = activeRequest?.hospitalId ?? hospitals.first.id;
    }
    notifyListeners();
  }

  void setSpeed(double value) {
    speed = value;
    notifyListeners();
  }

  void cycleSpeed() {
    final i = speedOptions.indexOf(speed);
    setSpeed(speedOptions[(i + 1) % speedOptions.length]);
  }

  void selectCrewUnit(String id) {
    crewUnitId = id;
    notifyListeners();
  }

  void selectHospitalView(String id) {
    hospitalViewId = id;
    notifyListeners();
  }

  /// Step 1: the citizen reports an emergency.
  EmergencyRequest createRequest({
    required String patientName,
    required int? age,
    required Condition condition,
    required Severity severity,
    required String notes,
    required LatLng location,
  }) {
    final r = EmergencyRequest(
      id: 'NX-${_nextId++}',
      patientName: patientName.trim().isEmpty ? 'Unknown patient' : patientName.trim(),
      age: age,
      condition: condition,
      severity: severity,
      notes: notes.trim(),
      location: location,
    );
    requests.add(r);
    activeRequestId = r.id;
    notifyListeners();
    return r;
  }

  /// Drops a request that has not been dispatched yet.
  void discardRequest(EmergencyRequest r) {
    if (r.hospitalId != null) return;
    requests.remove(r);
    if (activeRequestId == r.id) activeRequestId = null;
    notifyListeners();
  }

  /// Leaves a finished request and returns the citizen to the form.
  void clearActiveRequest() {
    activeRequestId = null;
    notifyListeners();
  }

  /// Steps 2-3: the hospital is chosen, a bed is reserved and the nearest
  /// available ambulance is assigned (or the request is queued).
  void dispatch(EmergencyRequest r, String hospitalId) {
    final h = hospitalById(hospitalId);
    if (h == null || r.hospitalId != null) return;
    r.hospitalId = hospitalId;
    h.freeBeds = max(0, h.freeBeds - 1);
    _assign(r);
    notifyListeners();
  }

  /// Crew confirms the patient is on board.
  void confirmPickup(EmergencyRequest r) {
    final amb = ambulanceById(r.ambulanceId);
    if (amb == null || amb.state != AmbulanceState.atScene) return;
    amb.state = AmbulanceState.toHospital;
    r.status = RequestStatus.enRoute;
    r.timeline[RequestStatus.enRoute] = DateTime.now();
    notifyListeners();
  }

  /// Step 4: crew adds vitals; the hospital sees them on the same brief.
  void addVitals(EmergencyRequest r, Vitals v) {
    r.vitals.add(v);
    notifyListeners();
  }

  /// Step 5: the hospital takes the patient. Frees the ambulance.
  void handOver(EmergencyRequest r) {
    if (r.status != RequestStatus.arrived) return;
    r.status = RequestStatus.handedOver;
    r.timeline[RequestStatus.handedOver] = DateTime.now();
    final amb = ambulanceById(r.ambulanceId);
    if (amb != null) {
      amb.state = AmbulanceState.available;
      amb.requestId = null;
      amb.wanderTarget = null;
    }
    notifyListeners();
  }

  void adjustBeds(String hospitalId, int delta) {
    final h = hospitalById(hospitalId);
    if (h == null) return;
    h.freeBeds = (h.freeBeds + delta).clamp(0, h.capacity);
    notifyListeners();
  }

  // --------------------------------------------------------------- simulation

  /// Advances the world by [dt] simulated seconds.
  void tick(double dt) {
    _moveFleet(dt);
    _driftBeds(dt);
    _assignQueued();
    notifyListeners();
  }

  void _assign(EmergencyRequest r) {
    Ambulance? best;
    double bestDist = double.infinity;
    for (final a in ambulances) {
      if (a.state != AmbulanceState.available) continue;
      final d = meters(a.position, r.location);
      if (d < bestDist) {
        bestDist = d;
        best = a;
      }
    }
    if (best == null) {
      r.waitingForUnit = true;
      return;
    }
    best.state = AmbulanceState.toScene;
    best.requestId = r.id;
    best.wanderTarget = null;
    r.ambulanceId = best.id;
    r.waitingForUnit = false;
    r.status = RequestStatus.dispatched;
    r.timeline[RequestStatus.dispatched] = DateTime.now();
  }

  void _assignQueued() {
    final waiting = requests.where((r) => r.waitingForUnit && r.hospitalId != null).toList()
      ..sort((a, b) {
        final bySeverity = a.severity.index.compareTo(b.severity.index);
        return bySeverity != 0 ? bySeverity : a.createdAt.compareTo(b.createdAt);
      });
    for (final r in waiting) {
      _assign(r);
    }
  }

  void _moveFleet(double dt) {
    for (final a in ambulances) {
      switch (a.state) {
        case AmbulanceState.available:
          _patrol(a, dt);
        case AmbulanceState.busy:
          a.busyRemaining -= dt;
          if (a.busyRemaining <= 0) a.state = AmbulanceState.available;
        case AmbulanceState.toScene:
          final r = requestById(a.requestId);
          if (r == null) {
            a.state = AmbulanceState.available;
            break;
          }
          if (_step(a, r.location, dt)) {
            a.state = AmbulanceState.atScene;
            r.sceneDwell = 0;
          }
        case AmbulanceState.atScene:
          final r = requestById(a.requestId);
          if (r == null) {
            a.state = AmbulanceState.available;
            break;
          }
          r.sceneDwell += dt;
          if (r.sceneDwell >= autoPickupAfterSeconds) confirmPickup(r);
        case AmbulanceState.toHospital:
          final r = requestById(a.requestId);
          final h = hospitalById(r?.hospitalId);
          if (r == null || h == null) {
            a.state = AmbulanceState.available;
            break;
          }
          if (_step(a, h.location, dt)) {
            a.state = AmbulanceState.atHospital;
            r.status = RequestStatus.arrived;
            r.timeline[RequestStatus.arrived] = DateTime.now();
          }
        case AmbulanceState.atHospital:
          break; // waits for the hospital to confirm the handover
      }
    }
  }

  /// Idle units roam so the fleet looks alive, and occasionally take other calls.
  void _patrol(Ambulance a, double dt) {
    if (_rng.nextDouble() < dt / 900) {
      a.state = AmbulanceState.busy;
      a.busyRemaining = 90 + _rng.nextInt(180).toDouble();
      return;
    }
    a.wanderTarget ??= randomDelhiPoint(_rng);
    if (_step(a, a.wanderTarget!, dt, factor: 0.5)) a.wanderTarget = null;
  }

  /// Moves [a] toward [target]; returns true once it gets there.
  bool _step(Ambulance a, LatLng target, double dt, {double factor = 1}) {
    // Straight-line speed is the road speed divided by the road factor, so the
    // time to arrive matches the ETA shown to users.
    final step = ambulanceSpeedMps / roadFactor * factor * dt;
    final d = meters(a.position, target);
    if (step >= d) {
      a.position = target;
      return true;
    }
    final f = step / d;
    a.position = LatLng(
      a.position.latitude + (target.latitude - a.position.latitude) * f,
      a.position.longitude + (target.longitude - a.position.longitude) * f,
    );
    return false;
  }

  void _driftBeds(double dt) {
    _bedClock += dt;
    if (_bedClock < 25) return;
    _bedClock = 0;
    final h = hospitals[_rng.nextInt(hospitals.length)];
    h.freeBeds = (h.freeBeds + (_rng.nextBool() ? 1 : -1)).clamp(0, h.capacity);
  }
}

/// Gives widgets access to the [NexusStore] and rebuilds them on every change.
class NexusScope extends InheritedNotifier<NexusStore> {
  const NexusScope({super.key, required NexusStore store, required super.child}) : super(notifier: store);

  /// Subscribes the caller to updates.
  static NexusStore of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NexusScope>()!.notifier!;

  /// Reads the store without rebuilding on changes (for event handlers).
  static NexusStore read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<NexusScope>()!.notifier!;
}

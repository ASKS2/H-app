import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../models/models.dart';
import '../../services/geo.dart';
import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/map_sheet.dart';
import '../../widgets/nexus_map.dart';

/// Step 5: live tracking from dispatch to handover.
///
/// Full-screen map with a draggable sheet: status, ETAs, hospital, brief, log.
class TrackingView extends StatelessWidget {
  const TrackingView({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final c = context.nx;
    final r = request;
    final hospital = store.hospitalById(r.hospitalId)!;
    final amb = store.ambulanceById(r.ambulanceId);
    final pickedUp = r.status.index >= RequestStatus.enRoute.index;

    return MapSheet(
      mapBuilder: (inset) => TrackingMap(request: r, bottomInset: inset),
      children: [
        StatusHeadline(request: r, ambulance: amb, hospital: hospital),
        const SizedBox(height: Sp.d),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: Sp.b, vertical: Sp.c),
          child: StatusTrace(request: r),
        ),
        const SizedBox(height: Sp.d),
        Row(
          children: [
            Expanded(
              child: Figure(
                label: pickedUp ? 'Picked up' : 'Ambulance to you',
                value: pickedUp ? 'Done' : (r.waitingForUnit ? '-' : formatEta(store.etaToPatient(r))),
                dot: c.ambulance,
              ),
            ),
            Expanded(
              child: Figure(
                label: 'To hospital',
                value: r.status.index >= RequestStatus.arrived.index ? 'Arrived' : formatEta(store.etaToHospital(r)),
                dot: c.hospital,
              ),
            ),
          ],
        ),
        const SectionLabel('Hospital'),
        HospitalLine(hospital: hospital),
        const SectionLabel('Patient brief, shared with crew and hospital'),
        PatientBrief(request: r),
        const SectionLabel('Log'),
        StatusLog(request: r),
        if (!r.isOpen) ...[
          const SizedBox(height: Sp.e),
          FilledButton(
            key: const Key('new-emergency'),
            onPressed: store.clearActiveRequest,
            child: const Text('Report a new emergency'),
          ),
        ],
      ],
    );
  }
}

/// One-line hospital identity: name, area and simulated free beds.
class HospitalLine extends StatelessWidget {
  const HospitalLine({super.key, required this.hospital});

  final Hospital hospital;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    return Surface(
      child: Row(
        children: [
          Icon(Icons.local_hospital_outlined, color: c.hospital),
          const SizedBox(width: Sp.c),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(hospital.name, style: t.titleSmall),
                const SizedBox(height: 2),
                Text('${hospital.area}, ${hospital.freeBeds} free beds (simulated)', style: t.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Map that follows a request: patient, hospital and the assigned ambulance.
///
/// Shared by the citizen tracking view and the crew view. It fills its parent;
/// `bottomInset` keeps the framed points clear of the sheet on top.
class TrackingMap extends StatelessWidget {
  const TrackingMap({super.key, required this.request, this.bottomInset = 0});

  final EmergencyRequest request;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final c = context.nx;
    final r = request;
    final hospital = store.hospitalById(r.hospitalId);
    final amb = store.ambulanceById(r.ambulanceId);

    final lines = <Polyline>[];
    if (hospital != null) {
      lines.add(Polyline(
        points: [r.location, hospital.location],
        strokeWidth: 3,
        color: c.hospital.withValues(alpha: 0.55),
        pattern: StrokePattern.dashed(segments: const [8.0, 8.0]),
      ));
    }
    if (amb != null) {
      final target = switch (amb.state) {
        AmbulanceState.toScene || AmbulanceState.atScene => r.location,
        AmbulanceState.toHospital || AmbulanceState.atHospital => hospital?.location,
        _ => null,
      };
      if (target != null) {
        lines.add(Polyline(points: [amb.position, target], strokeWidth: 4, color: c.ambulance));
      }
    }

    return NexusMap(
      height: null,
      rounded: false,
      fitPadding: EdgeInsets.fromLTRB(48, 48, 48, bottomInset + 32),
      fitPoints: [r.location, if (hospital != null) hospital.location, if (amb != null) amb.position],
      markers: [
        if (hospital != null) pinMarker(hospital.location, c.hospital, Icons.local_hospital, label: 'Hospital'),
        pinMarker(r.location, c.patient, Icons.person_pin_circle, label: 'Patient'),
        if (amb != null) pinMarker(amb.position, c.ambulance, Icons.airport_shuttle, size: 34, label: amb.callsign),
      ],
      lines: lines,
    );
  }
}

/// What is happening now, in one line plus a short explanation.
class StatusHeadline extends StatelessWidget {
  const StatusHeadline({super.key, required this.request, required this.ambulance, required this.hospital});

  final EmergencyRequest request;
  final Ambulance? ambulance;
  final Hospital hospital;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final r = request;
    final (String title, String detail, Color dot) = switch (r.status) {
      RequestStatus.requested => (
          'Waiting for a free ambulance',
          'All nearby units are busy. The most severe requests are served first.',
          c.warn,
        ),
      RequestStatus.dispatched => ambulance?.state == AmbulanceState.atScene
          ? ('${ambulance!.callsign} is with the patient', 'The crew is confirming pickup.', c.ambulance)
          : (
              '${ambulance?.callsign ?? 'An ambulance'} is on the way',
              'The nearest available unit was assigned automatically.',
              c.ambulance,
            ),
      RequestStatus.enRoute => (
          'Heading to ${hospital.name}',
          'The hospital already has the patient brief and is preparing.',
          c.hospital,
        ),
      RequestStatus.arrived => (
          'Arrived at ${hospital.name}',
          'Waiting for the hospital team to confirm handover.',
          c.hospital,
        ),
      RequestStatus.handedOver => (
          'Handed over to ${hospital.name}',
          'Care has passed to the hospital team.',
          c.ok,
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            ),
            const SizedBox(width: Sp.c),
            Expanded(child: Text(title, key: const Key('status-title'), style: t.titleMedium)),
          ],
        ),
        const SizedBox(height: Sp.a),
        Padding(
          padding: const EdgeInsets.only(left: 22),
          child: Text(detail, style: t.bodySmall),
        ),
      ],
    );
  }
}

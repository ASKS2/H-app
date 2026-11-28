import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../models/models.dart';
import '../../services/geo.dart';
import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/nexus_map.dart';

/// Step 5: live tracking from dispatch to handover.
class TrackingView extends StatelessWidget {
  const TrackingView({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final r = request;
    final hospital = store.hospitalById(r.hospitalId)!;
    final amb = store.ambulanceById(r.ambulanceId);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        TrackingMap(request: r),
        const SizedBox(height: 12),
        _StatusBanner(request: r, ambulance: amb, hospital: hospital),
        const SizedBox(height: 12),
        Row(
          children: [
            EtaTile(
              label: r.status.index >= RequestStatus.enRoute.index ? 'Picked up' : 'Ambulance to you',
              value: r.status.index >= RequestStatus.enRoute.index
                  ? 'Done'
                  : (r.waitingForUnit ? '-' : formatEta(store.etaToPatient(r))),
              color: NX.teal,
            ),
            const SizedBox(width: 10),
            EtaTile(
              label: 'To hospital',
              value: r.status.index >= RequestStatus.arrived.index ? 'Arrived' : formatEta(store.etaToHospital(r)),
              color: NX.blue,
            ),
          ],
        ),
        const SectionTitle('Status'),
        Panel(child: StatusTimeline(request: r)),
        const SectionTitle('Hospital'),
        Panel(
          child: Row(
            children: [
              const Icon(Icons.local_hospital, color: NX.blue),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hospital.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text('${hospital.area}  ·  ${hospital.freeBeds} free beds (simulated)',
                        style: const TextStyle(color: NX.muted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SectionTitle('Patient brief, shared with crew and hospital'),
        PatientBriefCard(request: r),
        if (!r.isOpen) ...[
          const SizedBox(height: 16),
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

/// Map that follows a request: patient, hospital and the assigned ambulance.
///
/// Shared by the citizen tracking view and the crew view.
class TrackingMap extends StatelessWidget {
  const TrackingMap({super.key, required this.request, this.height = 260});

  final EmergencyRequest request;
  final double height;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final r = request;
    final hospital = store.hospitalById(r.hospitalId);
    final amb = store.ambulanceById(r.ambulanceId);

    final lines = <Polyline>[];
    if (hospital != null) {
      lines.add(Polyline(
        points: [r.location, hospital.location],
        strokeWidth: 3,
        color: NX.blue.withValues(alpha: 0.45),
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
        lines.add(Polyline(
          points: [amb.position, target],
          strokeWidth: 5,
          color: NX.teal,
        ));
      }
    }

    return NexusMap(
      height: height,
      fitPoints: [r.location, if (hospital != null) hospital.location, if (amb != null) amb.position],
      markers: [
        if (hospital != null) pinMarker(hospital.location, NX.blue, Icons.local_hospital, label: 'Hospital'),
        pinMarker(r.location, NX.red, Icons.person_pin_circle, label: 'Patient'),
        if (amb != null) pinMarker(amb.position, NX.teal, Icons.airport_shuttle, size: 34, label: amb.callsign),
      ],
      lines: lines,
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.request, required this.ambulance, required this.hospital});

  final EmergencyRequest request;
  final Ambulance? ambulance;
  final Hospital hospital;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final (String title, String detail, Color color, IconData icon) = switch (r.status) {
      RequestStatus.requested => (
          'Waiting for a free ambulance',
          'All nearby units are busy. The highest-severity requests are served first.',
          NX.amber,
          Icons.hourglass_top,
        ),
      RequestStatus.dispatched => ambulance?.state == AmbulanceState.atScene
          ? (
              '${ambulance!.callsign} is with the patient',
              'The crew is confirming pickup.',
              NX.teal,
              Icons.medical_services,
            )
          : (
              '${ambulance?.callsign ?? 'An ambulance'} is on the way',
              'The nearest available unit was assigned automatically.',
              NX.teal,
              Icons.airport_shuttle,
            ),
      RequestStatus.enRoute => (
          'Heading to ${hospital.name}',
          'The hospital already has the patient brief and is preparing.',
          NX.blue,
          Icons.route,
        ),
      RequestStatus.arrived => (
          'Arrived at ${hospital.name}',
          'Waiting for the hospital team to confirm handover.',
          NX.blue,
          Icons.local_hospital,
        ),
      RequestStatus.handedOver => (
          'Handed over to ${hospital.name}',
          'Care has passed to the hospital team.',
          NX.teal,
          Icons.check_circle,
        ),
    };
    return Panel(
      borderColor: color.withValues(alpha: 0.6),
      child: Row(
        children: [
          Icon(icon, color: color, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, key: const Key('status-title'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(detail, style: const TextStyle(color: NX.muted, fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

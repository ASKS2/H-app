import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/geo.dart';
import '../state/nexus_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/nexus_map.dart';
import 'citizen/tracking_view.dart';

/// Ambulance crew view: the job, the shared brief, pickup and vitals.
class CrewScreen extends StatelessWidget {
  const CrewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final unit = store.ambulanceById(store.crewUnitId) ?? store.ambulances.first;
    final job = store.requestForUnit(unit.id);
    final waiting = store.requests.where((r) => r.waitingForUnit).length;

    return RoleScaffold(
      title: 'Ambulance crew',
      accent: NX.teal,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        children: [
          DropdownButtonFormField<String>(
            key: const Key('crew-unit'),
            initialValue: unit.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Your unit'),
            dropdownColor: NX.surface2,
            items: [
              for (final a in store.ambulances)
                DropdownMenuItem(
                  value: a.id,
                  child: Text('${a.callsign}  ·  ${a.state.label}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) {
              if (id != null) store.selectCrewUnit(id);
            },
          ),
          const SizedBox(height: 12),
          if (job == null) _NoJob(unit: unit, waiting: waiting) else _Job(unit: unit, job: job),
        ],
      ),
    );
  }
}

class _NoJob extends StatelessWidget {
  const _NoJob({required this.unit, required this.waiting});

  final Ambulance unit;
  final int waiting;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NexusMap(
          height: 220,
          center: unit.position,
          zoom: 13,
          markers: [pinMarker(unit.position, NX.teal, Icons.airport_shuttle, size: 34, label: unit.callsign)],
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                unit.state == AmbulanceState.busy ? 'On another call' : 'No active job',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                unit.state == AmbulanceState.busy
                    ? 'This unit is busy and will be available again shortly.'
                    : 'This unit is available. Jobs appear here as soon as a citizen dispatches an emergency near it.',
                style: const TextStyle(color: NX.muted),
              ),
              if (waiting > 0) ...[
                const SizedBox(height: 10),
                Tag('$waiting request${waiting == 1 ? '' : 's'} waiting for a unit', color: NX.amber),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Job extends StatelessWidget {
  const _Job({required this.unit, required this.job});

  final Ambulance unit;
  final EmergencyRequest job;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final hospital = store.hospitalById(job.hospitalId)!;
    final atScene = unit.state == AmbulanceState.atScene;

    final String actionLabel;
    final VoidCallback? action;
    switch (unit.state) {
      case AmbulanceState.toScene:
        actionLabel = 'Driving to patient (${formatEta(store.etaToPatient(job))})';
        action = null;
      case AmbulanceState.atScene:
        actionLabel = 'Patient on board';
        action = () => store.confirmPickup(job);
      case AmbulanceState.toHospital:
        actionLabel = 'Driving to hospital (${formatEta(store.etaToHospital(job))})';
        action = null;
      case AmbulanceState.atHospital:
        actionLabel = 'At hospital, waiting for handover';
        action = null;
      default:
        actionLabel = job.status.label;
        action = null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TrackingMap(request: job),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('crew-action'),
          style: FilledButton.styleFrom(backgroundColor: atScene ? NX.teal : null),
          onPressed: action,
          icon: Icon(atScene ? Icons.check : Icons.navigation),
          label: Text(actionLabel),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            EtaTile(
              label: 'To patient',
              value: job.status.index >= RequestStatus.enRoute.index ? 'Done' : formatEta(store.etaToPatient(job)),
              color: NX.teal,
            ),
            const SizedBox(width: 10),
            EtaTile(
              label: 'To hospital',
              value: job.status.index >= RequestStatus.arrived.index ? 'Arrived' : formatEta(store.etaToHospital(job)),
              color: NX.blue,
            ),
          ],
        ),
        const SectionTitle('Destination'),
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
                    Text(hospital.area, style: const TextStyle(color: NX.muted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SectionTitle('Patient brief'),
        PatientBriefCard(request: job),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('add-vitals'),
          onPressed: job.isOpen ? () => _addVitals(context, store, job) : null,
          icon: const Icon(Icons.monitor_heart),
          label: const Text('Add vitals and send to hospital'),
        ),
        const SectionTitle('Status'),
        Panel(child: StatusTimeline(request: job)),
      ],
    );
  }

  Future<void> _addVitals(BuildContext context, NexusStore store, EmergencyRequest job) async {
    final result = await showModalBottomSheet<Vitals>(
      context: context,
      isScrollControlled: true,
      backgroundColor: NX.surface,
      builder: (_) => const _VitalsSheet(),
    );
    if (result != null) store.addVitals(job, result);
  }
}

class _VitalsSheet extends StatefulWidget {
  const _VitalsSheet();

  @override
  State<_VitalsSheet> createState() => _VitalsSheetState();
}

class _VitalsSheetState extends State<_VitalsSheet> {
  final _hr = TextEditingController();
  final _sys = TextEditingController();
  final _dia = TextEditingController();
  final _spo2 = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    for (final c in [_hr, _sys, _dia, _spo2, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _num(String label, TextEditingController c, Key key) => Expanded(
        child: TextField(
          key: key,
          controller: c,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Patient vitals', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          Row(children: [
            _num('Heart rate', _hr, const Key('vital-hr')),
            const SizedBox(width: 10),
            _num('SpO2 %', _spo2, const Key('vital-spo2')),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            _num('BP systolic', _sys, const Key('vital-sys')),
            const SizedBox(width: 10),
            _num('BP diastolic', _dia, const Key('vital-dia')),
          ]),
          const SizedBox(height: 10),
          TextField(
            key: const Key('vital-note'),
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note for the hospital'),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('send-vitals'),
            onPressed: () => Navigator.of(context).pop(
              Vitals(
                heartRate: int.tryParse(_hr.text.trim()),
                systolic: int.tryParse(_sys.text.trim()),
                diastolic: int.tryParse(_dia.text.trim()),
                spo2: int.tryParse(_spo2.text.trim()),
                note: _note.text.trim(),
              ),
            ),
            child: const Text('Send to hospital'),
          ),
        ],
      ),
    );
  }
}

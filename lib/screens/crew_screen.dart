import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/geo.dart';
import '../state/nexus_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/map_sheet.dart';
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
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.d, 0, Sp.d, Sp.c),
            child: DropdownButtonFormField<String>(
              key: const Key('crew-unit'),
              initialValue: unit.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Your unit'),
              dropdownColor: context.nx.raised,
              items: [
                for (final a in store.ambulances)
                  DropdownMenuItem(
                    value: a.id,
                    child: Text('${a.callsign}, ${a.state.label.toLowerCase()}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) {
                if (id != null) store.selectCrewUnit(id);
              },
            ),
          ),
          Expanded(child: job == null ? _NoJob(unit: unit, waiting: waiting) : _Job(unit: unit, job: job)),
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
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final busy = unit.state == AmbulanceState.busy;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Sp.d, 0, Sp.d, Sp.f),
      children: [
        NexusMap(
          height: 220,
          center: unit.position,
          zoom: 13,
          markers: [pinMarker(unit.position, c.ambulance, Icons.airport_shuttle, size: 34, label: unit.callsign)],
        ),
        const SizedBox(height: Sp.d),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(busy ? 'On another call' : 'No active job', style: t.titleMedium),
              const SizedBox(height: Sp.a),
              Text(
                busy
                    ? 'This unit is busy and will be available again shortly.'
                    : 'This unit is available. A job appears here as soon as a citizen dispatches an emergency near it.',
                style: t.bodySmall,
              ),
              if (waiting > 0) ...[
                const SizedBox(height: Sp.c),
                DotLabel('$waiting request${waiting == 1 ? '' : 's'} waiting for a unit', color: c.warn),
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
    final c = context.nx;
    final hospital = store.hospitalById(job.hospitalId)!;

    final String actionLabel;
    final VoidCallback? action;
    switch (unit.state) {
      case AmbulanceState.toScene:
        actionLabel = 'Driving to patient, ${formatEta(store.etaToPatient(job))}';
        action = null;
      case AmbulanceState.atScene:
        actionLabel = 'Patient on board';
        action = () => store.confirmPickup(job);
      case AmbulanceState.toHospital:
        actionLabel = 'Driving to hospital, ${formatEta(store.etaToHospital(job))}';
        action = null;
      case AmbulanceState.atHospital:
        actionLabel = 'At hospital, waiting for handover';
        action = null;
      default:
        actionLabel = job.status.label;
        action = null;
    }

    return MapSheet(
      mapBuilder: (inset) => TrackingMap(request: job, bottomInset: inset),
      children: [
        // Only the pickup moment is an action. The other states are information,
        // so they are shown as a status row rather than a dead-looking button.
        if (action != null)
          FilledButton(
            key: const Key('crew-action'),
            style: FilledButton.styleFrom(backgroundColor: c.ambulance),
            onPressed: action,
            child: Text(actionLabel),
          )
        else
          Surface(
            key: const Key('crew-action'),
            child: Row(
              children: [
                Icon(Icons.navigation_outlined, size: 20, color: c.textSecondary),
                const SizedBox(width: Sp.c),
                Expanded(child: Text(actionLabel, style: Theme.of(context).textTheme.titleSmall)),
              ],
            ),
          ),
        const SizedBox(height: Sp.d),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: Sp.b, vertical: Sp.c),
          child: StatusTrace(request: job),
        ),
        const SizedBox(height: Sp.d),
        Row(
          children: [
            Expanded(
              child: Figure(
                label: 'To patient',
                value: job.status.index >= RequestStatus.enRoute.index ? 'Done' : formatEta(store.etaToPatient(job)),
                dot: c.ambulance,
              ),
            ),
            Expanded(
              child: Figure(
                label: 'To hospital',
                value: job.status.index >= RequestStatus.arrived.index ? 'Arrived' : formatEta(store.etaToHospital(job)),
                dot: c.hospital,
              ),
            ),
          ],
        ),
        const SectionLabel('Destination'),
        HospitalLine(hospital: hospital),
        const SectionLabel('Patient brief'),
        PatientBrief(request: job),
        const SizedBox(height: Sp.c),
        OutlinedButton.icon(
          key: const Key('add-vitals'),
          onPressed: job.isOpen ? () => _addVitals(context, store, job) : null,
          icon: const Icon(Icons.monitor_heart_outlined, size: 20),
          label: const Text('Add vitals and send to hospital'),
        ),
        const SectionLabel('Log'),
        StatusLog(request: job),
      ],
    );
  }

  Future<void> _addVitals(BuildContext context, NexusStore store, EmergencyRequest job) async {
    final result = await showModalBottomSheet<Vitals>(
      context: context,
      isScrollControlled: true,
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
      padding: EdgeInsets.fromLTRB(Sp.d, Sp.d, Sp.d, Sp.d + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Patient vitals', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: Sp.d),
          Row(children: [
            _num('Heart rate', _hr, const Key('vital-hr')),
            const SizedBox(width: Sp.c),
            _num('SpO2 %', _spo2, const Key('vital-spo2')),
          ]),
          const SizedBox(height: Sp.c),
          Row(children: [
            _num('BP systolic', _sys, const Key('vital-sys')),
            const SizedBox(width: Sp.c),
            _num('BP diastolic', _dia, const Key('vital-dia')),
          ]),
          const SizedBox(height: Sp.c),
          TextField(
            key: const Key('vital-note'),
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note for the hospital'),
          ),
          const SizedBox(height: Sp.d),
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

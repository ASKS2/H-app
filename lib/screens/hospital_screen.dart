import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/geo.dart';
import '../state/nexus_store.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Hospital dashboard: free beds first, then incoming patients and handover.
class HospitalScreen extends StatelessWidget {
  const HospitalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final hospital = store.hospitalById(store.hospitalViewId) ?? store.hospitals.first;
    final incoming = store.incomingFor(hospital.id);
    final handed = store.handedOverCount(hospital.id);
    final used = hospital.capacity - hospital.freeBeds;
    final specialties = hospital.specialties.map((s) => s.label.toLowerCase()).join(', ');

    return RoleScaffold(
      title: 'Hospital',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.d, 0, Sp.d, Sp.f),
        children: [
          DropdownButtonFormField<String>(
            key: const Key('hospital-picker'),
            initialValue: hospital.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'You are'),
            dropdownColor: c.raised,
            items: [
              for (final h in store.hospitals)
                DropdownMenuItem(value: h.id, child: Text(h.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) {
              if (id != null) store.selectHospitalView(id);
            },
          ),
          const SectionLabel('Free emergency beds, simulated'),
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '${hospital.freeBeds}',
                            key: const Key('free-beds'),
                            style: context.mono(size: 44, color: hospital.freeBeds == 0 ? c.patient : c.text),
                          ),
                          const SizedBox(width: Sp.b),
                          Flexible(child: Text('of ${hospital.capacity} beds', style: t.bodySmall)),
                        ],
                      ),
                    ),
                    IconButton.outlined(
                      key: const Key('beds-minus'),
                      tooltip: 'One fewer free bed',
                      onPressed: () => store.adjustBeds(hospital.id, -1),
                      icon: const Icon(Icons.remove),
                    ),
                    const SizedBox(width: Sp.b),
                    IconButton.outlined(
                      key: const Key('beds-plus'),
                      tooltip: 'One more free bed',
                      onPressed: () => store.adjustBeds(hospital.id, 1),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.c),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: hospital.capacity == 0 ? 0 : used / hospital.capacity,
                    minHeight: 4,
                    backgroundColor: c.line,
                    color: c.hospital,
                  ),
                ),
                const SizedBox(height: Sp.c),
                Text('Treats: $specialties', style: t.bodySmall),
              ],
            ),
          ),
          SectionLabel('Incoming patients (${incoming.length})'),
          if (incoming.isEmpty)
            Surface(
              child: Text(
                'No patients on the way. When a citizen dispatches an emergency to this hospital, '
                'the brief shows up here before the ambulance arrives.',
                style: t.bodySmall,
              ),
            ),
          for (final r in incoming) _Incoming(key: Key('incoming-${r.id}'), request: r),
          if (handed > 0) ...[
            const SizedBox(height: Sp.b),
            Text('$handed patient${handed == 1 ? '' : 's'} handed over this session', style: t.bodySmall),
          ],
        ],
      ),
    );
  }
}

class _Incoming extends StatelessWidget {
  const _Incoming({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final r = request;
    final unit = store.ambulanceById(r.ambulanceId);
    final arrived = r.status == RequestStatus.arrived;
    final eta = arrived
        ? 'Arrived'
        : (r.waitingForUnit || unit == null ? 'Awaiting unit' : formatEta(store.etaToHospital(r)));

    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.d),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PatientBrief(request: r),
          const SizedBox(height: Sp.c),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      unit == null ? 'No ambulance assigned yet' : '${unit.callsign}, ${r.status.label.toLowerCase()}',
                      style: t.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text('Arrival: $eta', key: Key('eta-${r.id}'), style: context.mono(size: 13, weight: FontWeight.w400, color: c.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: Sp.c),
              SizedBox(
                width: 150,
                child: FilledButton(
                  key: Key('handover-${r.id}'),
                  style: FilledButton.styleFrom(backgroundColor: c.hospital, foregroundColor: Colors.white),
                  onPressed: arrived ? () => store.handOver(r) : null,
                  child: Text(arrived ? 'Mark handed over' : 'Awaiting arrival', textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

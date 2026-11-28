import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/geo.dart';
import '../state/nexus_store.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Hospital dashboard: incoming patients, free beds and handover.
class HospitalScreen extends StatelessWidget {
  const HospitalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final hospital = store.hospitalById(store.hospitalViewId) ?? store.hospitals.first;
    final incoming = store.incomingFor(hospital.id);
    final handed = store.handedOverCount(hospital.id);
    final used = hospital.capacity - hospital.freeBeds;

    return RoleScaffold(
      title: 'Hospital',
      accent: NX.blue,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        children: [
          DropdownButtonFormField<String>(
            key: const Key('hospital-picker'),
            initialValue: hospital.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'You are'),
            dropdownColor: NX.surface2,
            items: [
              for (final h in store.hospitals)
                DropdownMenuItem(value: h.id, child: Text(h.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) {
              if (id != null) store.selectHospitalView(id);
            },
          ),
          const SectionTitle('Emergency capacity (simulated)'),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        key: const Key('free-beds'),
                        TextSpan(children: [
                          TextSpan(
                            text: '${hospital.freeBeds}',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              color: hospital.freeBeds == 0 ? NX.red : NX.teal,
                            ),
                          ),
                          TextSpan(
                            text: '  free of ${hospital.capacity} beds',
                            style: const TextStyle(color: NX.muted),
                          ),
                        ]),
                      ),
                    ),
                    IconButton.filledTonal(
                      key: const Key('beds-minus'),
                      tooltip: 'One fewer free bed',
                      onPressed: () => store.adjustBeds(hospital.id, -1),
                      icon: const Icon(Icons.remove),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      key: const Key('beds-plus'),
                      tooltip: 'One more free bed',
                      onPressed: () => store.adjustBeds(hospital.id, 1),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: hospital.capacity == 0 ? 0 : used / hospital.capacity,
                    minHeight: 8,
                    backgroundColor: NX.surface2,
                    color: NX.blue,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final c in hospital.specialties) Tag(c.label, color: NX.blue, icon: c.icon),
                  ],
                ),
              ],
            ),
          ),
          SectionTitle('Incoming patients (${incoming.length})'),
          if (incoming.isEmpty)
            const Panel(
              child: Text(
                'No patients on the way. When a citizen dispatches an emergency to this hospital, '
                'the brief shows up here before the ambulance arrives.',
                style: TextStyle(color: NX.muted),
              ),
            ),
          for (final r in incoming) _IncomingCard(key: Key('incoming-${r.id}'), request: r),
          if (handed > 0) ...[
            const SizedBox(height: 6),
            Text('$handed patient${handed == 1 ? '' : 's'} handed over this session',
                style: const TextStyle(color: NX.muted, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

class _IncomingCard extends StatelessWidget {
  const _IncomingCard({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final r = request;
    final unit = store.ambulanceById(r.ambulanceId);
    final arrived = r.status == RequestStatus.arrived;
    final eta = arrived ? 'Arrived' : (r.waitingForUnit || unit == null ? 'Awaiting unit' : formatEta(store.etaToHospital(r)));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PatientBriefCard(request: r),
          const SizedBox(height: 8),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        unit == null ? 'No ambulance assigned yet' : '${unit.callsign}  ·  ${r.status.label}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text('Arrival: $eta', key: Key('eta-${r.id}'), style: const TextStyle(color: NX.muted, fontSize: 13)),
                    ],
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: FilledButton(
                    key: Key('handover-${r.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), backgroundColor: NX.blue),
                    onPressed: arrived ? () => store.handOver(r) : null,
                    child: Text(arrived ? 'Mark handed over' : 'Awaiting arrival', textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

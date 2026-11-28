import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/geo.dart';
import '../../services/matching.dart';
import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/nexus_map.dart';

/// Steps 2-3: review ranked hospitals, then dispatch.
class MatchesView extends StatefulWidget {
  const MatchesView({super.key, required this.request});

  final EmergencyRequest request;

  @override
  State<MatchesView> createState() => _MatchesViewState();
}

class _MatchesViewState extends State<MatchesView> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final r = widget.request;
    final matches = store.matchesFor(r);
    // Default to the best hospital; keep the user's pick unless it vanished.
    final selected = matches.where((m) => m.hospital.id == _selectedId).firstOrNull ?? matches.first;

    final top = matches.take(4).toList();
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              NexusMap(
                height: 210,
                fitPoints: [r.location, ...top.map((m) => m.hospital.location)],
                markers: [
                  for (final m in matches)
                    pinMarker(
                      m.hospital.location,
                      m.hospital.id == selected.hospital.id ? NX.amber : (m.suitable ? NX.blue : NX.muted),
                      Icons.local_hospital,
                      size: m.hospital.id == selected.hospital.id ? 38 : 28,
                    ),
                  pinMarker(r.location, NX.red, Icons.person_pin_circle, label: 'Patient'),
                ],
              ),
              const SectionTitle('Best hospitals for this emergency'),
              Text(
                '${r.condition.label}, ${r.severity.label.toLowerCase()}. Ranked by ETA, specialty and free beds (simulated capacity).',
                style: const TextStyle(color: NX.muted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < matches.length; i++)
                _MatchTile(
                  key: Key('match-${matches[i].hospital.id}'),
                  rank: i + 1,
                  match: matches[i],
                  selected: matches[i].hospital.id == selected.hospital.id,
                  onTap: () => setState(() => _selectedId = matches[i].hospital.id),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Row(
            children: [
              TextButton(
                onPressed: () => store.discardRequest(r),
                child: const Text('Back'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('dispatch'),
                  onPressed: () => store.dispatch(r, selected.hospital.id),
                  icon: const Icon(Icons.emergency),
                  label: Text('Dispatch to ${_short(selected.hospital.name)}', overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _short(String name) => name.length > 24 ? '${name.substring(0, 22)}...' : name;
}

class _MatchTile extends StatelessWidget {
  const _MatchTile({
    super.key,
    required this.rank,
    required this.match,
    required this.selected,
    required this.onTap,
  });

  final int rank;
  final HospitalMatch match;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = match.hospital;
    final pct = (match.score * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Panel(
          borderColor: selected ? NX.amber : NX.border,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: match.suitable ? NX.blue : NX.surface2,
                    child: Text('$rank', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(h.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                        Text(h.area, style: const TextStyle(color: NX.muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: match.suitable ? NX.teal : NX.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Tag('ETA ${formatEta(match.etaSeconds)}', color: NX.blue, icon: Icons.schedule),
                  Tag(formatKm(match.distanceKm), color: NX.muted, icon: Icons.near_me),
                  Tag(
                    h.freeBeds == 0 ? 'No free beds' : '${h.freeBeds} free beds',
                    color: h.freeBeds == 0 ? NX.red : NX.teal,
                    icon: Icons.bed,
                  ),
                  if (match.specialtyScore == 0) const Tag('No matching specialty', color: NX.red),
                ],
              ),
              if (selected) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: NX.border),
                const SizedBox(height: 10),
                _Bar(label: 'ETA', weight: weightEta, value: match.etaScore),
                _Bar(label: 'Specialty', weight: weightSpecialty, value: match.specialtyScore),
                _Bar(label: 'Free beds', weight: weightBeds, value: match.bedScore),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.weight, required this.value});

  final String label;
  final double weight;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(width: 84, child: Text('$label ${(weight * 100).round()}%', style: const TextStyle(color: NX.muted, fontSize: 12))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: value,
                minHeight: 7,
                backgroundColor: NX.surface2,
                color: NX.teal,
              ),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text('${(value * 100).round()}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

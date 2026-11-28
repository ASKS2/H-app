import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/geo.dart';
import '../../services/matching.dart';
import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/nexus_map.dart';

/// Steps 2 and 3: review ranked hospitals, then dispatch.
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
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final r = widget.request;
    final matches = store.matchesFor(r);
    // Default to the best hospital; keep the user's pick unless it vanished.
    final selected = matches.where((m) => m.hospital.id == _selectedId).firstOrNull ?? matches.first;
    final top = matches.take(4).toList();

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Sp.d, 0, Sp.d, Sp.d),
            children: [
              NexusMap(
                height: 200,
                fitPoints: [r.location, ...top.map((m) => m.hospital.location)],
                markers: [
                  // Only the best six, so the map stays readable.
                  for (final m in matches.take(6))
                    pinMarker(
                      m.hospital.location,
                      m.suitable ? c.hospital : c.textMuted,
                      Icons.local_hospital,
                      size: m.hospital.id == selected.hospital.id ? 36 : 26,
                    ),
                  pinMarker(r.location, c.patient, Icons.person_pin_circle, label: 'Patient'),
                ],
              ),
              const SectionLabel('Best hospitals for this emergency'),
              Text(
                '${r.condition.label}, ${r.severity.label.toLowerCase()}. Ranked by ETA, specialty and free beds (simulated capacity).',
                style: t.bodySmall,
              ),
              const SizedBox(height: Sp.c),
              Surface(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var i = 0; i < matches.length; i++) ...[
                      if (i > 0) const Divider(),
                      _MatchRow(
                        key: Key('match-${matches[i].hospital.id}'),
                        rank: i + 1,
                        match: matches[i],
                        selected: matches[i].hospital.id == selected.hospital.id,
                        onTap: () => setState(() => _selectedId = matches[i].hospital.id),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.d, Sp.c, Sp.d, Sp.c),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.local_hospital_outlined, size: 16, color: c.hospital),
                    const SizedBox(width: Sp.b),
                    Expanded(
                      child: Text(
                        selected.hospital.name,
                        key: const Key('selected-hospital'),
                        style: t.bodySmall?.copyWith(color: c.text),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.b),
                Row(
                  children: [
                    TextButton(onPressed: () => store.discardRequest(r), child: const Text('Back')),
                    const SizedBox(width: Sp.b),
                    Expanded(
                      child: FilledButton(
                        key: const Key('dispatch'),
                        onPressed: () => store.dispatch(r, selected.hospital.id),
                        child: const Text('Dispatch ambulance'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({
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
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    final h = match.hospital;
    final pct = (match.score * 100).round();
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? c.raised : Colors.transparent,
        padding: const EdgeInsets.all(Sp.d),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 28, child: Text('$rank', style: context.mono(size: 14, color: c.textMuted))),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        h.name,
                        style: t.titleSmall?.copyWith(color: match.suitable ? c.text : c.textSecondary),
                      ),
                      Text(h.area, style: t.bodySmall),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('$pct', style: context.mono(size: 22, color: match.suitable ? c.text : c.textMuted)),
                    Text('score', style: t.labelSmall),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Sp.b),
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: Wrap(
                spacing: Sp.d,
                runSpacing: Sp.a,
                children: [
                  MetaItem('ETA ${formatEta(match.etaSeconds)}', icon: Icons.schedule, mono: true),
                  MetaItem(formatKm(match.distanceKm), icon: Icons.near_me_outlined, mono: true),
                  MetaItem(
                    h.freeBeds == 0 ? 'No free beds' : '${h.freeBeds} free beds',
                    icon: Icons.bed_outlined,
                    color: h.freeBeds == 0 ? c.patient : null,
                    mono: true,
                  ),
                  if (match.specialtyScore == 0) MetaItem('No matching specialty', color: c.patient),
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(height: Sp.c),
              Padding(
                padding: const EdgeInsets.only(left: 28),
                child: Column(
                  children: [
                    _Bar(label: 'ETA', weight: weightEta, value: match.etaScore),
                    _Bar(label: 'Specialty', weight: weightSpecialty, value: match.specialtyScore),
                    _Bar(label: 'Free beds', weight: weightBeds, value: match.bedScore),
                  ],
                ),
              ),
            ],
          ],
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
    final c = context.nx;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.b - 2),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text('$label ${(weight * 100).round()}%', style: Theme.of(context).textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: value, minHeight: 4, backgroundColor: c.line, color: c.text),
            ),
          ),
          SizedBox(
            width: 36,
            child: Text('${(value * 100).round()}', textAlign: TextAlign.right, style: context.mono(size: 12, weight: FontWeight.w400, color: c.textSecondary)),
          ),
        ],
      ),
    );
  }
}

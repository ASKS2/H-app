import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/nexus_store.dart';
import '../theme.dart';
import '../widgets/common.dart';

class RolePickerScreen extends StatelessWidget {
  const RolePickerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.read(context);
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Sp.e, Sp.e, Sp.e, Sp.e),
          children: [
            const Align(alignment: Alignment.centerLeft, child: Wordmark()),
            const SizedBox(height: Sp.f + Sp.e),
            Text('Right hospital. Right ambulance. Right now.', style: t.headlineMedium),
            const SizedBox(height: Sp.c),
            Text(
              'Emergency coordination across citizens, ambulance crews and hospitals.',
              style: t.bodySmall?.copyWith(fontSize: 15),
            ),
            const SizedBox(height: Sp.f),
            Text('Choose a role', style: t.labelMedium),
            const SizedBox(height: Sp.b),
            Surface(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _RoleRow(
                    key: const Key('role-citizen'),
                    icon: Icons.person_pin_circle_outlined,
                    color: c.patient,
                    title: 'Citizen',
                    subtitle: 'Report an emergency, get matched to a hospital, track the ambulance',
                    onTap: () => store.setRole(Role.citizen),
                  ),
                  const Divider(),
                  _RoleRow(
                    key: const Key('role-crew'),
                    icon: Icons.airport_shuttle_outlined,
                    color: c.ambulance,
                    title: 'Ambulance crew',
                    subtitle: 'See the job and patient brief, confirm pickup, send vitals ahead',
                    onTap: () => store.setRole(Role.crew),
                  ),
                  const Divider(),
                  _RoleRow(
                    key: const Key('role-hospital'),
                    icon: Icons.local_hospital_outlined,
                    color: c.hospital,
                    title: 'Hospital',
                    subtitle: 'Watch incoming patients, manage free beds, confirm handover',
                    onTap: () => store.setRole(Role.hospital),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.e),
            Text(
              'Runs on simulated data for Delhi NCR. Not a medical device. '
              'In a real emergency, call your local emergency number.',
              style: t.bodySmall?.copyWith(color: c.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleRow extends StatelessWidget {
  const _RoleRow({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Rad.card),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.d, vertical: Sp.d),
        child: Row(
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(width: Sp.d),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.titleSmall?.copyWith(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: t.bodySmall),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: context.nx.textMuted),
          ],
        ),
      ),
    );
  }
}

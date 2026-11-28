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
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          children: [
            const Text(
              'N E X U S',
              style: TextStyle(color: NX.muted, fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 2),
            ),
            const SizedBox(height: 18),
            const Text(
              'Smart Emergency Response & Hospital Coordination',
              style: TextStyle(fontSize: 30, height: 1.15, fontWeight: FontWeight.w800, fontFamily: 'serif'),
            ),
            const SizedBox(height: 12),
            const Text('Right hospital. Right ambulance. Right now.', style: TextStyle(color: NX.muted, fontSize: 16)),
            const SizedBox(height: 18),
            const HeartbeatLine(),
            const SizedBox(height: 22),
            const Text('Choose your role', style: TextStyle(fontSize: 14, color: NX.muted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            _RoleCard(
              key: const Key('role-citizen'),
              icon: Icons.person_pin_circle,
              color: NX.red,
              title: 'Citizen',
              subtitle: 'Report an emergency, get matched to a hospital, track the ambulance.',
              onTap: () => store.setRole(Role.citizen),
            ),
            _RoleCard(
              key: const Key('role-crew'),
              icon: Icons.emergency,
              color: NX.teal,
              title: 'Ambulance crew',
              subtitle: 'See the job and patient brief, confirm pickup, send vitals ahead.',
              onTap: () => store.setRole(Role.crew),
            ),
            _RoleCard(
              key: const Key('role-hospital'),
              icon: Icons.local_hospital,
              color: NX.blue,
              title: 'Hospital',
              subtitle: 'Watch incoming patients, manage free beds, confirm handover.',
              onTap: () => store.setRole(Role.hospital),
            ),
            const SizedBox(height: 14),
            const Text(
              'Prototype running on simulated data (Delhi NCR). Not a medical device. '
              'In a real emergency, call your local emergency number.',
              style: TextStyle(color: NX.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Panel(
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Icon(icon, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(color: NX.muted, fontSize: 13)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: NX.muted),
            ],
          ),
        ),
      ),
    );
  }
}

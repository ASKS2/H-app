import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/nexus_store.dart';
import '../theme.dart';

/// A rounded card on the dark surface.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? NX.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? NX.border),
      ),
      child: child,
    );
  }
}

/// Small coloured label.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.color = NX.blue, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(color: NX.muted, fontSize: 12, letterSpacing: 1.6, fontWeight: FontWeight.w700),
        ),
      );
}

/// The shared page frame: back-to-role-picker, role title, simulation speed.
class RoleScaffold extends StatelessWidget {
  const RoleScaffold({super.key, required this.title, required this.accent, required this.body});

  final String title;
  final Color accent;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Switch role',
          icon: const Icon(Icons.swap_horiz),
          onPressed: () => store.setRole(null),
        ),
        title: Row(
          children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: accent, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Text(title),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ActionChip(
              key: const Key('speed-chip'),
              avatar: const Icon(Icons.speed, size: 16),
              label: Text('${store.speed.toStringAsFixed(0)}x'),
              tooltip: 'Simulation speed',
              onPressed: store.cycleSpeed,
            ),
          ),
        ],
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}

/// Five-step status timeline: Requested, Dispatched, En route, Arrived, Handed over.
class StatusTimeline extends StatelessWidget {
  const StatusTimeline({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    const steps = RequestStatus.values;
    final current = request.status.index;
    return Column(
      children: [
        for (var i = 0; i < steps.length; i++)
          _Step(
            label: steps[i].label,
            hint: steps[i].hint,
            time: request.timeline[steps[i]],
            done: i < current,
            active: i == current,
            last: i == steps.length - 1,
          ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.label,
    required this.hint,
    required this.time,
    required this.done,
    required this.active,
    required this.last,
  });

  final String label;
  final String hint;
  final DateTime? time;
  final bool done;
  final bool active;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final color = done ? NX.teal : (active ? NX.red : NX.border);
    final reached = done || active;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: reached ? color : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 2),
                  ),
                  child: done ? const Icon(Icons.check, size: 13, color: Colors.white) : null,
                ),
                if (!last) Expanded(child: Container(width: 2, color: done ? NX.teal : NX.border)),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: reached ? NX.text : NX.muted,
                          ),
                        ),
                        Text(hint, style: const TextStyle(color: NX.muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  if (time != null)
                    Text(_hms(time!), style: const TextStyle(color: NX.muted, fontSize: 12)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _hms(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}

/// The patient brief that the citizen, crew and hospital all see.
class PatientBriefCard extends StatelessWidget {
  const PatientBriefCard({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final r = request;
    return Panel(
      borderColor: r.severity.color.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  r.patientName,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              Tag(r.severity.label, color: r.severity.color),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Tag(r.condition.label, color: NX.blue, icon: r.condition.icon),
              if (r.age != null) Tag('Age ${r.age}', color: NX.muted),
              Tag(r.id, color: NX.muted),
            ],
          ),
          if (r.notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(r.notes, style: const TextStyle(color: NX.text)),
          ],
          if (r.vitals.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('LATEST VITALS FROM CREW',
                style: TextStyle(color: NX.muted, fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(r.vitals.last.summary, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (r.vitals.last.note.isNotEmpty)
              Text(r.vitals.last.note, style: const TextStyle(color: NX.muted)),
          ],
        ],
      ),
    );
  }
}

/// Big ETA readout.
class EtaTile extends StatelessWidget {
  const EtaTile({super.key, required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Panel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                style: const TextStyle(color: NX.muted, fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(color: color, fontSize: 26, fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    );
  }
}

/// ECG-style line used on the role picker.
class HeartbeatLine extends StatelessWidget {
  const HeartbeatLine({super.key, this.height = 48});

  final double height;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _HeartbeatPainter()));
}

class _HeartbeatPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final mid = size.height / 2;
    final p = Path()
      ..moveTo(0, mid)
      ..lineTo(w * 0.34, mid)
      ..lineTo(w * 0.40, mid - size.height * 0.32)
      ..lineTo(w * 0.45, mid + size.height * 0.34)
      ..lineTo(w * 0.51, mid - size.height * 0.46)
      ..lineTo(w * 0.57, mid + size.height * 0.46)
      ..lineTo(w * 0.62, mid)
      ..lineTo(w * 0.70, mid - size.height * 0.12)
      ..lineTo(w * 0.76, mid)
      ..lineTo(w, mid);
    canvas.drawPath(
      p,
      Paint()
        ..color = NX.red
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Plain grid shown under the map so it still looks right when tiles cannot load.
class GridBackground extends StatelessWidget {
  const GridBackground({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.expand(child: CustomPaint(painter: _GridPainter()));
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = NX.border.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    const step = 40.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    // A subtle vignette so markers stay readable.
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: math.sqrt2 / 2,
          colors: [Colors.transparent, NX.bg.withValues(alpha: 0.5)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

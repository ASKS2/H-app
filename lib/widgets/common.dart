import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/nexus_store.dart';
import '../theme.dart';

/// A flat panel: surface fill, hairline border, no shadow.
class Surface extends StatelessWidget {
  const Surface({super.key, required this.child, this.padding = const EdgeInsets.all(Sp.d), this.color});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        borderRadius: BorderRadius.circular(Rad.card),
        border: Border.all(color: c.line),
      ),
      child: child,
    );
  }
}

/// Group heading: sentence case, quiet, no tracking.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Sp.e, bottom: Sp.b),
        child: Text(text, style: Theme.of(context).textTheme.labelMedium),
      );
}

/// A small coloured dot and a label, used for severity and live states.
class DotLabel extends StatelessWidget {
  const DotLabel(this.text, {super.key, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: Sp.b - 2),
          Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: context.nx.text)),
        ],
      );
}

class SeverityMark extends StatelessWidget {
  const SeverityMark(this.severity, {super.key});

  final Severity severity;

  @override
  Widget build(BuildContext context) => DotLabel(severity.label, color: context.nx.severity(severity));
}

/// Small fact with an optional icon, for rows of metadata.
class MetaItem extends StatelessWidget {
  const MetaItem(this.text, {super.key, this.icon, this.color, this.mono = false});

  final String text;
  final IconData? icon;
  final Color? color;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    // `mono` here means "figures line up": tabular numerals in the sans face.
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: color ?? c.textSecondary,
          fontFeatures: mono ? const [FontFeature.tabularFigures()] : null,
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 16, color: color ?? c.textMuted), const SizedBox(width: Sp.a)],
        Flexible(child: Text(text, style: style, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}

/// Labelled figure, e.g. an ETA. The dot says which map role it belongs to.
class Figure extends StatelessWidget {
  const Figure({super.key, required this.label, required this.value, required this.dot, this.valueKey});

  final String label;
  final String value;
  final Color dot;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    // "9 min" shows the number large and the unit quiet; other values as is.
    final m = RegExp(r'^(\d+) (min|s)$').firstMatch(value);
    final Widget figure = m == null
        ? Text(value, key: valueKey, style: context.mono(size: 30), maxLines: 1, overflow: TextOverflow.ellipsis)
        : Text.rich(
            key: valueKey,
            TextSpan(children: [
              TextSpan(text: m[1], style: context.mono(size: 32)),
              TextSpan(text: ' ${m[2]}', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.nx.textSecondary)),
            ]),
            maxLines: 1,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DotLabel(label, color: dot),
        const SizedBox(height: Sp.a),
        figure,
      ],
    );
  }
}

/// App frame shared by the three roles: switch role, title, simulation speed.
class RoleScaffold extends StatelessWidget {
  const RoleScaffold({super.key, required this.title, required this.body});

  final String title;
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
        title: Text(title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Sp.b),
            child: TextButton.icon(
              key: const Key('speed-chip'),
              onPressed: store.cycleSpeed,
              icon: const Icon(Icons.speed, size: 18),
              label: Text('${store.speed.toStringAsFixed(0)}x', style: context.mono(size: 14, color: context.nx.text)),
            ),
          ),
        ],
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}

/// Product mark: a short heartbeat trace and the name.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size(32, 18), painter: _MarkPainter(context.nx.accent)),
          const SizedBox(width: Sp.b),
          Text('Nexus', style: Theme.of(context).textTheme.titleLarge),
        ],
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final m = s.height / 2;
    final p = Path()
      ..moveTo(0, m)
      ..lineTo(s.width * 0.28, m)
      ..lineTo(s.width * 0.40, m - s.height * 0.42)
      ..lineTo(s.width * 0.55, m + s.height * 0.46)
      ..lineTo(s.width * 0.68, m)
      ..lineTo(s.width, m);
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _MarkPainter old) => old.color != color;
}

/// The status progress line: a heartbeat trace that advances through the five
/// steps (Requested, Dispatched, En route, Arrived, Handed over).
class StatusTrace extends StatelessWidget {
  const StatusTrace({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    const steps = RequestStatus.values;
    final index = request.status.index;
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    return Semantics(
      label: 'Status: ${request.status.label}',
      child: Column(
        children: [
          SizedBox(
            height: 40,
            width: double.infinity,
            child: CustomPaint(
              painter: _TracePainter(
                index: index,
                count: steps.length,
                done: c.ambulance,
                rest: c.line,
                now: c.text,
                bg: c.surface,
              ),
            ),
          ),
          const SizedBox(height: Sp.b),
          Row(
            children: [
              for (var i = 0; i < steps.length; i++)
                Expanded(
                  child: Text(
                    steps[i].label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: labelStyle?.copyWith(
                      fontSize: 11.5,
                      color: i <= index ? c.text : c.textMuted,
                      fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  _TracePainter({
    required this.index,
    required this.count,
    required this.done,
    required this.rest,
    required this.now,
    required this.bg,
  });

  final int index;
  final int count;
  final Color done;
  final Color rest;
  final Color now;
  final Color bg;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / count;
    double x(int i) => cell * (i + 0.5);
    final mid = size.height / 2;

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Remaining track.
    canvas.drawLine(Offset(x(0), mid), Offset(x(count - 1), mid), line..color = rest);

    // Completed track with the heartbeat blip just behind the current step.
    final cx = x(index);
    final blip = (cell * 0.34).clamp(10.0, 28.0);
    final path = Path()..moveTo(x(0), mid);
    final start = (cx - blip * 2).clamp(x(0), cx);
    path
      ..lineTo(start, mid)
      ..lineTo(start + blip * 0.35, mid - 4)
      ..lineTo(start + blip * 0.7, mid + 9)
      ..lineTo(start + blip * 1.05, mid - 15)
      ..lineTo(start + blip * 1.4, mid + 7)
      ..lineTo(start + blip * 1.7, mid)
      ..lineTo(cx, mid);
    canvas.drawPath(path, line..color = done);

    for (var i = 0; i < count; i++) {
      final center = Offset(x(i), mid);
      if (i < index) {
        canvas.drawCircle(center, 4.5, Paint()..color = done);
      } else if (i == index) {
        canvas.drawCircle(center, 6, Paint()..color = now);
        canvas.drawCircle(center, 2.5, Paint()..color = bg);
      } else {
        canvas.drawCircle(center, 4.5, Paint()..color = bg);
        canvas.drawCircle(
          center,
          4.5,
          Paint()
            ..color = rest
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TracePainter old) => old.index != index || old.done != done || old.rest != rest;
}

/// Times each step happened, newest last.
class StatusLog extends StatelessWidget {
  const StatusLog({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    final rows = [
      for (final s in RequestStatus.values)
        if (request.timeline[s] != null) (s, request.timeline[s]!),
    ];
    return Column(
      children: [
        for (final (status, at) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.a),
            child: Row(
              children: [
                SizedBox(width: 72, child: Text(_hms(at), style: context.mono(size: 13, weight: FontWeight.w400, color: c.textSecondary))),
                Expanded(child: Text(status.label, style: Theme.of(context).textTheme.bodyMedium)),
                Flexible(
                  child: Text(
                    status.hint,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _hms(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}

/// The patient brief that the citizen, crew and hospital all see.
class PatientBrief extends StatelessWidget {
  const PatientBrief({super.key, required this.request});

  final EmergencyRequest request;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final c = context.nx;
    final t = Theme.of(context).textTheme;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(r.patientName, style: t.titleMedium)),
              const SizedBox(width: Sp.c),
              SeverityMark(r.severity),
            ],
          ),
          const SizedBox(height: Sp.b),
          Wrap(
            spacing: Sp.d,
            runSpacing: Sp.a,
            children: [
              MetaItem(r.condition.label, icon: r.condition.icon),
              if (r.age != null) MetaItem('Age ${r.age}'),
              MetaItem(r.id, mono: true),
            ],
          ),
          if (r.notes.isNotEmpty) ...[
            const SizedBox(height: Sp.c),
            Text(r.notes, style: t.bodyMedium),
          ],
          if (r.vitals.isNotEmpty) ...[
            const SizedBox(height: Sp.c),
            Divider(color: c.line),
            const SizedBox(height: Sp.c),
            Text('Latest vitals from crew', style: t.labelSmall),
            const SizedBox(height: Sp.a),
            Text(r.vitals.last.summary, style: context.mono(size: 15)),
            if (r.vitals.last.note.isNotEmpty) ...[
              const SizedBox(height: Sp.a),
              Text(r.vitals.last.note, style: t.bodySmall),
            ],
          ],
        ],
      ),
    );
  }
}

/// Plain grid shown under the map so it still reads when tiles cannot load.
class GridBackground extends StatelessWidget {
  const GridBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    return SizedBox.expand(child: CustomPaint(painter: _GridPainter(c.line.withValues(alpha: 0.7), c.bg)));
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter(this.line, this.bg);

  final Color line;
  final Color bg;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final paint = Paint()
      ..color = line
      ..strokeWidth = 1;
    const step = 40.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) => old.line != line || old.bg != bg;
}

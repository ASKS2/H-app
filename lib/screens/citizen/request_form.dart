import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../models/models.dart';
import '../../services/geo.dart';
import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/nexus_map.dart';

/// Step 1 of the demo: report an emergency.
class RequestForm extends StatefulWidget {
  const RequestForm({super.key});

  @override
  State<RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends State<RequestForm> {
  final _name = TextEditingController();
  final _age = TextEditingController();
  final _notes = TextEditingController();
  final _map = MapController();

  Condition _condition = Condition.cardiac;
  Severity _severity = Severity.critical;
  LatLng _location = demoPatientLocation;
  bool _locating = false;

  @override
  void dispose() {
    _name.dispose();
    _age.dispose();
    _notes.dispose();
    _map.dispose();
    super.dispose();
  }

  void _setLocation(LatLng p, {bool moveCamera = false}) {
    setState(() => _location = p);
    if (moveCamera) _map.move(p, 14);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _useGps() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw 'location is turned off';
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        throw 'location permission was denied';
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 12)),
      );
      final here = LatLng(p.latitude, p.longitude);
      if (!mounted) return;
      if (meters(here, delhiCenter) > 60000) {
        _toast('You are outside the Delhi demo area, so the pin stays in Delhi. Tap the map to move it.');
      } else {
        _setLocation(here, moveCamera: true);
      }
    } catch (e) {
      if (mounted) _toast('Could not get GPS ($e). Tap the map to place the pin instead.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _submit() {
    NexusScope.read(context).createRequest(
      patientName: _name.text,
      age: int.tryParse(_age.text.trim()),
      condition: _condition,
      severity: _severity,
      notes: _notes.text,
      location: _location,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.nx;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Sp.d, Sp.a, Sp.d, Sp.f),
      children: [
        Text('Report an emergency', style: t.headlineMedium),
        const SizedBox(height: Sp.b),
        Text('Nexus finds the best hospital and the nearest ambulance.', style: t.bodySmall),
        const SectionLabel('Emergency type'),
        Wrap(
          spacing: Sp.b,
          runSpacing: Sp.b,
          children: [
            for (final cond in Condition.values)
              _Choice(
                key: Key('condition-${cond.name}'),
                icon: cond.icon,
                label: cond.label,
                selected: _condition == cond,
                onTap: () => setState(() => _condition = cond),
              ),
          ],
        ),
        const SectionLabel('Severity'),
        Row(
          key: const Key('severity'),
          children: [
            for (final s in Severity.values) ...[
              Expanded(
                child: _Choice(
                  key: Key('severity-${s.name}'),
                  dot: c.severity(s),
                  label: s.label,
                  selected: _severity == s,
                  expand: true,
                  onTap: () => setState(() => _severity = s),
                ),
              ),
              if (s != Severity.values.last) const SizedBox(width: Sp.b),
            ],
          ],
        ),
        const SectionLabel('Patient'),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: const Key('patient-name'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
            ),
            const SizedBox(width: Sp.c),
            Expanded(
              child: TextField(
                key: const Key('patient-age'),
                controller: _age,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Age'),
              ),
            ),
          ],
        ),
        const SizedBox(height: Sp.c),
        TextField(
          key: const Key('patient-notes'),
          controller: _notes,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Symptoms, allergies, medication'),
        ),
        const SectionLabel('Location'),
        NexusMap(
          controller: _map,
          center: _location,
          zoom: 13,
          height: 200,
          onTap: (p) => _setLocation(p),
          markers: [pinMarker(_location, c.patient, Icons.person_pin_circle, label: 'Patient')],
        ),
        const SizedBox(height: Sp.b),
        Text(
          'Pin at ${_location.latitude.toStringAsFixed(4)}, ${_location.longitude.toStringAsFixed(4)}. Tap the map to move it.',
          style: t.bodySmall,
        ),
        const SizedBox(height: Sp.c),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('use-gps'),
                onPressed: _locating ? null : _useGps,
                icon: _locating
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location, size: 18),
                label: const Text('Use my GPS'),
              ),
            ),
            const SizedBox(width: Sp.c),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _setLocation(demoPatientLocation, moveCamera: true),
                icon: const Icon(Icons.restart_alt, size: 18),
                label: const Text('Demo spot'),
              ),
            ),
          ],
        ),
        const SizedBox(height: Sp.e),
        FilledButton(
          key: const Key('find-hospitals'),
          onPressed: _submit,
          child: const Text('Find hospitals'),
        ),
      ],
    );
  }
}

/// A selectable option: flat, hairline border, stronger border when selected.
class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.dot,
    this.expand = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? dot;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Rad.control),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: Sp.c),
          decoration: BoxDecoration(
            color: selected ? c.raised : Colors.transparent,
            borderRadius: BorderRadius.circular(Rad.control),
            border: Border.all(color: selected ? c.text : c.line, width: selected ? 1.5 : 1),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[Icon(icon, size: 18, color: selected ? c.text : c.textMuted), const SizedBox(width: Sp.b)],
              if (dot != null) ...[
                Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                const SizedBox(width: Sp.b),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected ? c.text : c.textSecondary,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

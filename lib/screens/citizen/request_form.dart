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
    final store = NexusScope.read(context);
    store.createRequest(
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        const Text('Report an emergency', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('Nexus will find the best hospital and the nearest ambulance.',
            style: TextStyle(color: NX.muted)),
        const SectionTitle('What is the emergency?'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in Condition.values)
              ChoiceChip(
                key: Key('condition-${c.name}'),
                avatar: Icon(c.icon, size: 16, color: _condition == c ? Colors.white : NX.muted),
                label: Text(c.label),
                selected: _condition == c,
                selectedColor: NX.red,
                onSelected: (_) => setState(() => _condition = c),
              ),
          ],
        ),
        const SectionTitle('How severe?'),
        SegmentedButton<Severity>(
          key: const Key('severity'),
          showSelectedIcon: false,
          segments: [
            for (final s in Severity.values)
              ButtonSegment(value: s, label: Text(s.label)),
          ],
          selected: {_severity},
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected) ? _severity.color : NX.surface2,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected) ? Colors.white : NX.muted,
            ),
          ),
          onSelectionChanged: (s) => setState(() => _severity = s.first),
        ),
        const SectionTitle('Patient'),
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
            const SizedBox(width: 10),
            Expanded(
              flex: 1,
              child: TextField(
                key: const Key('patient-age'),
                controller: _age,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Age'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('patient-notes'),
          controller: _notes,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Notes (symptoms, allergies, medication)'),
        ),
        const SectionTitle('Where is the patient?'),
        NexusMap(
          controller: _map,
          center: _location,
          zoom: 13,
          height: 210,
          onTap: (p) => _setLocation(p),
          markers: [pinMarker(_location, NX.red, Icons.person_pin_circle, label: 'Patient')],
        ),
        const SizedBox(height: 8),
        Text(
          'Pin at ${_location.latitude.toStringAsFixed(4)}, ${_location.longitude.toStringAsFixed(4)}. Tap the map to move it.',
          style: const TextStyle(color: NX.muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('use-gps'),
                onPressed: _locating ? null : _useGps,
                icon: _locating
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location),
                label: const Text('Use my GPS'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _setLocation(demoPatientLocation, moveCamera: true),
                icon: const Icon(Icons.restart_alt),
                label: const Text('Demo spot'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        FilledButton.icon(
          key: const Key('find-hospitals'),
          onPressed: _submit,
          icon: const Icon(Icons.local_hospital),
          label: const Text('Find hospitals'),
        ),
      ],
    );
  }
}

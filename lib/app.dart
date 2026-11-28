import 'package:flutter/material.dart';

import 'models/models.dart';
import 'screens/citizen/citizen_screen.dart';
import 'screens/crew_screen.dart';
import 'screens/hospital_screen.dart';
import 'screens/role_picker.dart';
import 'state/nexus_store.dart';
import 'theme.dart';

class NexusApp extends StatefulWidget {
  const NexusApp({super.key, this.store});

  /// Injected in tests; the app creates its own store otherwise.
  final NexusStore? store;

  @override
  State<NexusApp> createState() => _NexusAppState();
}

class _NexusAppState extends State<NexusApp> {
  late final NexusStore _store = widget.store ?? NexusStore();

  @override
  void dispose() {
    // A store passed in from outside is owned (and disposed) by the caller.
    if (widget.store == null) _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NexusScope(
      store: _store,
      child: MaterialApp(
        title: 'Nexus',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        home: const _Home(),
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final role = store.role;
    return PopScope(
      // Back from a role view returns to the role picker instead of exiting.
      canPop: role == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) store.setRole(null);
      },
      child: switch (role) {
        null => const RolePickerScreen(),
        Role.citizen => const CitizenScreen(),
        Role.crew => const CrewScreen(),
        Role.hospital => const HospitalScreen(),
      },
    );
  }
}

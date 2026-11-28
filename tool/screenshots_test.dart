// Renders the main screens to PNG files so the design can be reviewed without a
// device. Map tiles are not drawn (no network in tests), so maps show the grid.
//
//   $env:SHOTS_DIR = "build/shots"; flutter test tool/screenshots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app.dart';
import 'package:nexus/models/models.dart';
import 'package:nexus/services/geo.dart';
import 'package:nexus/state/nexus_store.dart';

Future<void> _loadFont(String family, List<String> assets) async {
  final loader = FontLoader(family);
  for (final a in assets) {
    loader.addFont(rootBundle.load(a));
  }
  await loader.load();
}

void main() {
  final outDir = Directory(Platform.environment['SHOTS_DIR'] ?? 'build/shots')..createSync(recursive: true);
  final key = GlobalKey();

  setUpAll(() async {
    await _loadFont('IBMPlexSans', [
      'assets/fonts/IBMPlexSans-Regular.ttf',
      'assets/fonts/IBMPlexSans-Medium.ttf',
      'assets/fonts/IBMPlexSans-SemiBold.ttf',
    ]);
    await _loadFont('IBMPlexMono', [
      'assets/fonts/IBMPlexMono-Regular.ttf',
      'assets/fonts/IBMPlexMono-Medium.ttf',
    ]);
    await _loadFont('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump();
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outDir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  for (final brightness in [Brightness.dark, Brightness.light]) {
    final mode = brightness.name;
    testWidgets('screens in $mode', (tester) async {
      tester.view.physicalSize = const Size(780, 1688); // 390x844 logical at 2x
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearAllTestValues();
      });

      final store = NexusStore(useMapTiles: false, autoStart: false);
      addTearDown(store.dispose);
      await tester.pumpWidget(RepaintBoundary(key: key, child: NexusApp(store: store)));
      await shot(tester, '$mode-1-roles');

      store.setRole(Role.citizen);
      await tester.pump();
      await shot(tester, '$mode-2-form');

      final r = store.createRequest(
        patientName: 'Ravi Kumar',
        age: 58,
        condition: Condition.cardiac,
        severity: Severity.critical,
        notes: 'Crushing chest pain, sweating',
        location: demoPatientLocation,
      );
      await tester.pump();
      await shot(tester, '$mode-3-matches');

      store.dispatch(r, store.matchesFor(r).first.hospital.id);
      for (var i = 0; i < 6; i++) {
        store.tick(5);
      }
      await tester.pump();
      await shot(tester, '$mode-4-tracking');

      store.addVitals(r, Vitals(heartRate: 112, systolic: 150, diastolic: 95, spo2: 93, note: 'Aspirin given'));
      store.setRole(Role.crew);
      store.crewUnitId = r.ambulanceId;
      await tester.pump();
      await shot(tester, '$mode-5-crew');

      store.setRole(Role.hospital);
      store.hospitalViewId = r.hospitalId;
      await tester.pump();
      await shot(tester, '$mode-6-hospital');
    });
  }
}

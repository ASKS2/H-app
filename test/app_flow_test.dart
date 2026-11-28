import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/app.dart';
import 'package:nexus/models/models.dart';
import 'package:nexus/state/nexus_store.dart';

/// Pumps the app on a tall phone-sized surface with no timers or network tiles.
Future<NexusStore> pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final store = NexusStore(useMapTiles: false, autoStart: false);
  addTearDown(store.dispose);
  await tester.pumpWidget(NexusApp(store: store));
  return store;
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

/// Advances the simulation and rebuilds until [done] is true.
Future<void> simulateUntil(WidgetTester tester, NexusStore s, bool Function() done) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    s.tick(5);
  }
  expect(done(), isTrue, reason: 'simulation did not reach the expected state');
  await tester.pump();
}

void main() {
  testWidgets('role picker offers the three roles', (tester) async {
    await pumpApp(tester);
    expect(find.text('Citizen'), findsOneWidget);
    expect(find.text('Ambulance crew'), findsOneWidget);
    expect(find.text('Hospital'), findsOneWidget);
    expect(find.textContaining('simulated data'), findsOneWidget);
  });

  testWidgets('full demo: report, match, dispatch, share brief, track to handover', (tester) async {
    final store = await pumpApp(tester);

    // 1. Report an emergency as a citizen.
    await tapKey(tester, 'role-citizen');
    expect(find.text('Report an emergency'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('patient-name')), 'Ravi Kumar');
    await tester.enterText(find.byKey(const Key('patient-age')), '58');
    await tester.enterText(find.byKey(const Key('patient-notes')), 'Crushing chest pain');
    await tapKey(tester, 'condition-cardiac');
    await tapKey(tester, 'find-hospitals');

    // 2. Review ranked matches.
    expect(find.text('Best hospitals for this emergency'.toUpperCase()), findsOneWidget);
    expect(store.activeRequest, isNotNull);
    final topMatch = store.matchesFor(store.activeRequest!).first;
    expect(find.byKey(Key('match-${topMatch.hospital.id}')), findsOneWidget);
    expect(find.textContaining('ETA'), findsWidgets);

    // 3. Dispatch to the top hospital.
    await tapKey(tester, 'dispatch');
    final request = store.activeRequest!;
    expect(request.hospitalId, topMatch.hospital.id);
    expect(request.status, RequestStatus.dispatched);
    expect(find.byKey(const Key('status-title')), findsOneWidget);
    expect(find.textContaining('is on the way'), findsOneWidget);

    // 4. The crew sees the same brief and can add vitals.
    store.setRole(Role.crew);
    await tester.pump();
    expect(find.text('Ravi Kumar'), findsOneWidget);
    expect(find.text('Crushing chest pain'), findsOneWidget);
    await tapKey(tester, 'add-vitals');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('vital-hr')), '112');
    await tester.enterText(find.byKey(const Key('vital-spo2')), '93');
    await tester.tap(find.byKey(const Key('send-vitals')));
    await tester.pumpAndSettle();
    expect(request.vitals, hasLength(1));
    expect(find.textContaining('HR 112'), findsOneWidget);

    // The hospital sees the same patient and vitals before the ambulance arrives.
    store.setRole(Role.hospital);
    await tester.pump();
    expect(store.hospitalViewId, request.hospitalId);
    expect(find.text('Ravi Kumar'), findsOneWidget);
    expect(find.textContaining('HR 112'), findsOneWidget);
    expect(find.byKey(Key('incoming-${request.id}')), findsOneWidget);
    final handover = tester.widget<FilledButton>(find.byKey(Key('handover-${request.id}')));
    expect(handover.onPressed, isNull, reason: 'cannot hand over before arrival');

    // 5. Track to handover.
    await simulateUntil(tester, store, () => request.status == RequestStatus.arrived);
    await tapKey(tester, 'handover-${request.id}');
    expect(request.status, RequestStatus.handedOver);

    store.setRole(Role.citizen);
    await tester.pump();
    expect(find.textContaining('Handed over to'), findsWidgets);
    await tapKey(tester, 'new-emergency');
    expect(find.text('Report an emergency'), findsOneWidget);
  });

  testWidgets('hospital free-bed buttons change the count', (tester) async {
    final store = await pumpApp(tester);
    await tapKey(tester, 'role-hospital');
    final hospital = store.hospitalById(store.hospitalViewId)!;
    final before = hospital.freeBeds;
    await tapKey(tester, 'beds-minus');
    expect(hospital.freeBeds, before - 1);
    await tapKey(tester, 'beds-plus');
    expect(hospital.freeBeds, before);
  });

  testWidgets('the speed chip cycles the simulation speed', (tester) async {
    final store = await pumpApp(tester);
    await tapKey(tester, 'role-crew');
    expect(find.text('5x'), findsOneWidget);
    await tester.tap(find.byKey(const Key('speed-chip')));
    await tester.pump();
    expect(store.speed, 20);
    expect(find.text('20x'), findsOneWidget);
  });

  testWidgets('a unit with no job shows the empty crew state', (tester) async {
    final store = await pumpApp(tester);
    // First seeded unit is idle (every fifth one starts busy).
    store.crewUnitId = store.ambulances.first.id;
    await tapKey(tester, 'role-crew');
    expect(find.text('No active job'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';

import '../../state/nexus_store.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'matches_view.dart';
import 'request_form.dart';
import 'tracking_view.dart';

/// Citizen flow: request form -> hospital matches -> live tracking.
class CitizenScreen extends StatelessWidget {
  const CitizenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = NexusScope.of(context);
    final request = store.activeRequest;
    final Widget body;
    if (request == null) {
      body = const RequestForm();
    } else if (request.hospitalId == null) {
      body = MatchesView(key: ValueKey(request.id), request: request);
    } else {
      body = TrackingView(request: request);
    }
    return RoleScaffold(title: 'Citizen', accent: NX.red, body: body);
  }
}

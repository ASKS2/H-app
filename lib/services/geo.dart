import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Straight-line distance is multiplied by this to approximate road distance.
const double roadFactor = 1.4;

/// Assumed average ambulance speed in Delhi traffic (km/h).
const double ambulanceSpeedKmh = 30;
const double ambulanceSpeedMps = ambulanceSpeedKmh / 3.6;

/// Centre of the Delhi NCR demo area.
const LatLng delhiCenter = LatLng(28.6139, 77.2090);

/// Default patient location for the demo (Connaught Place).
const LatLng demoPatientLocation = LatLng(28.6315, 77.2167);

/// Great-circle distance in metres (haversine).
double meters(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = _rad(b.latitude - a.latitude);
  final dLng = _rad(b.longitude - a.longitude);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(a.latitude)) * math.cos(_rad(b.latitude)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
}

double _rad(double d) => d * math.pi / 180;

/// Estimated driving time in seconds between two points.
double etaSeconds(LatLng a, LatLng b) => meters(a, b) * roadFactor / ambulanceSpeedMps;

/// "7 min", "45 s", or "-" when unknown.
String formatEta(double? seconds) {
  if (seconds == null) return '-';
  if (seconds < 1) return 'now';
  if (seconds < 60) return '${seconds.round()} s';
  return '${(seconds / 60).ceil()} min';
}

String formatKm(double km) => km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';

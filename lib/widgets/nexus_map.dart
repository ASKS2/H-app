import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../state/nexus_store.dart';
import '../theme.dart';
import 'common.dart';

/// A round map pin with an icon and an optional label.
///
/// The pin colour is the map role: patient, ambulance or hospital.
Marker pinMarker(LatLng point, Color color, IconData icon, {double size = 32, String? label}) {
  return Marker(
    point: point,
    width: size + 80,
    height: size + 26,
    child: Builder(builder: (context) {
      final c = context.nx;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
            ),
            child: Icon(icon, color: Colors.white, size: size * 0.55),
          ),
          if (label != null)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(4)),
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.text, fontSize: 11, fontWeight: FontWeight.w500),
              ),
            ),
        ],
      );
    }),
  );
}

/// OpenStreetMap view with a grid fallback.
///
/// Tiles are drawn over a plain grid, so with no internet the map degrades to
/// the grid and every marker and route line still shows. Tiles follow the app
/// theme (dark tiles in dark mode).
class NexusMap extends StatelessWidget {
  const NexusMap({
    super.key,
    required this.markers,
    this.lines = const [],
    this.fitPoints,
    this.fitPadding = const EdgeInsets.all(48),
    this.center = delhiCenterPoint,
    this.zoom = 11,
    this.onTap,
    this.controller,
    this.height = 240,
    this.rounded = true,
  });

  static const delhiCenterPoint = LatLng(28.6139, 77.2090);

  final List<Marker> markers;
  final List<Polyline> lines;

  /// If given, the camera starts framed around these points.
  final List<LatLng>? fitPoints;
  final EdgeInsets fitPadding;
  final LatLng center;
  final double zoom;
  final void Function(LatLng point)? onTap;
  final MapController? controller;

  /// Fixed height, or null to fill the available space.
  final double? height;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    final useTiles = NexusScope.read(context).useMapTiles;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fit = fitPoints;
    final map = FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: center,
        initialZoom: zoom,
        minZoom: 4,
        maxZoom: 18,
        backgroundColor: context.nx.bg,
        initialCameraFit: (fit != null && fit.length >= 2)
            ? CameraFit.coordinates(coordinates: fit, padding: fitPadding, maxZoom: 15)
            : null,
        onTap: onTap == null ? null : (_, point) => onTap!(point),
      ),
      children: [
        const GridBackground(),
        if (useTiles)
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.nexus.nexus',
            tileBuilder: dark ? darkModeTileBuilder : null,
          ),
        PolylineLayer(polylines: lines),
        MarkerLayer(markers: markers),
        if (useTiles)
          const SimpleAttributionWidget(
            source: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10)),
          ),
      ],
    );
    final sized = height == null ? map : SizedBox(height: height, child: map);
    return rounded ? ClipRRect(borderRadius: BorderRadius.circular(Rad.card), child: sized) : sized;
  }
}

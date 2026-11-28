import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../state/nexus_store.dart';
import '../theme.dart';
import 'common.dart';

/// A round map pin with an icon.
Marker pinMarker(LatLng point, Color color, IconData icon, {double size = 36, String? label}) {
  return Marker(
    point: point,
    width: size + 80,
    height: size + 26,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 6)],
          ),
          child: Icon(icon, color: Colors.white, size: size * 0.55),
        ),
        if (label != null)
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(6)),
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    ),
  );
}

/// OpenStreetMap view with a grid fallback.
///
/// Tiles are drawn over a plain grid, so with no internet the map degrades to
/// the grid and every marker and route line still shows.
class NexusMap extends StatelessWidget {
  const NexusMap({
    super.key,
    required this.markers,
    this.lines = const [],
    this.fitPoints,
    this.center = delhiCenterPoint,
    this.zoom = 11,
    this.onTap,
    this.controller,
    this.height = 240,
  });

  static const delhiCenterPoint = LatLng(28.6139, 77.2090);

  final List<Marker> markers;
  final List<Polyline> lines;

  /// If given, the camera starts framed around these points.
  final List<LatLng>? fitPoints;
  final LatLng center;
  final double zoom;
  final void Function(LatLng point)? onTap;
  final MapController? controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    final useTiles = NexusScope.read(context).useMapTiles;
    final fit = fitPoints;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: height,
        child: FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: center,
            initialZoom: zoom,
            minZoom: 4,
            maxZoom: 18,
            backgroundColor: NX.bg,
            initialCameraFit: (fit != null && fit.length >= 2)
                ? CameraFit.coordinates(
                    coordinates: fit,
                    padding: const EdgeInsets.all(48),
                    maxZoom: 15,
                  )
                : null,
            onTap: onTap == null ? null : (_, point) => onTap!(point),
          ),
          children: [
            const GridBackground(),
            if (useTiles)
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.nexus.nexus',
                tileBuilder: darkModeTileBuilder,
              ),
            PolylineLayer(polylines: lines),
            MarkerLayer(markers: markers),
            if (useTiles)
              const SimpleAttributionWidget(
                source: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10)),
              ),
          ],
        ),
      ),
    );
  }
}

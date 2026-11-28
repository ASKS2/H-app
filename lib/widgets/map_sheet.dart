import 'package:flutter/material.dart';

import '../theme.dart';

/// Full-screen map with a draggable bottom sheet, the layout used for live
/// tracking. The map sits behind; the sheet holds status, ETAs and details.
class MapSheet extends StatelessWidget {
  const MapSheet({
    super.key,
    required this.mapBuilder,
    required this.children,
    this.minSize = 0.26,
    this.initialSize = 0.46,
    this.maxSize = 0.94,
  });

  /// Builds the map. `bottomInset` is the height the sheet covers initially, so
  /// the map can frame its points in the visible area above it.
  final Widget Function(double bottomInset) mapBuilder;
  final List<Widget> children;
  final double minSize;
  final double initialSize;
  final double maxSize;

  @override
  Widget build(BuildContext context) {
    final c = context.nx;
    return LayoutBuilder(
      builder: (context, box) {
        final inset = box.maxHeight * initialSize;
        return Stack(
          children: [
            Positioned.fill(child: mapBuilder(inset)),
            DraggableScrollableSheet(
              initialChildSize: initialSize,
              minChildSize: minSize,
              maxChildSize: maxSize,
              snap: true,
              builder: (context, controller) => DecoratedBox(
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(Rad.card + 4)),
                  border: Border(top: BorderSide(color: c.line)),
                ),
                child: ListView(
                  controller: controller,
                  padding: const EdgeInsets.fromLTRB(Sp.d, 0, Sp.d, Sp.f),
                  children: [
                    Center(
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: Sp.c),
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    ...children,
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 2:1 Isometric projection camera with smooth pan, pinch-zoom, and viewport culling.
library;

import 'dart:ui';

import '../engine/game_map.dart';

class IsoCamera {
  static const double tileW = 64.0;
  static const double tileH = 32.0;

  double camX = 0.0;
  double camY = 0.0;
  double zoom = 1.05;

  static const double minZoom = 0.52;
  static const double maxZoom = 1.85;

  /// Converts map tile coordinates (wx, wy) to world isometric pixel space.
  static Offset worldToIso(double wx, double wy) {
    return Offset(
      (wx - wy) * (tileW * 0.5),
      (wx + wy) * (tileH * 0.5),
    );
  }

  /// Converts world isometric pixel space back to map tile coordinates (wx, wy).
  static Offset isoToWorld(double ix, double iy) {
    final halfW = tileW * 0.5;
    final halfH = tileH * 0.5;
    final wx = (ix / halfW + iy / halfH) * 0.5;
    final wy = (iy / halfH - ix / halfW) * 0.5;
    return Offset(wx, wy);
  }

  Offset worldToScreen(double wx, double wy, Size viewport) {
    final iso = worldToIso(wx, wy);
    return Offset(
      (iso.dx - camX) * zoom + viewport.width * 0.5,
      (iso.dy - camY) * zoom + viewport.height * 0.5,
    );
  }

  Offset screenToWorld(Offset screenPos, Size viewport) {
    final ix = (screenPos.dx - viewport.width * 0.5) / zoom + camX;
    final iy = (screenPos.dy - viewport.height * 0.5) / zoom + camY;
    return isoToWorld(ix, iy);
  }

  void centerOnWorld(double wx, double wy) {
    final iso = worldToIso(wx, wy);
    camX = iso.dx;
    camY = iso.dy;
    clampToMap();
  }

  void panByScreenDelta(Offset delta) {
    camX -= delta.dx / zoom;
    camY -= delta.dy / zoom;
    clampToMap();
  }

  void zoomAround(double newZoom, Offset focalPoint, Size viewport) {
    final clamped = newZoom.clamp(minZoom, maxZoom);
    final before = screenToWorld(focalPoint, viewport);
    zoom = clamped;
    final afterIso = worldToIso(before.dx, before.dy);
    camX = afterIso.dx - (focalPoint.dx - viewport.width * 0.5) / zoom;
    camY = afterIso.dy - (focalPoint.dy - viewport.height * 0.5) / zoom;
    clampToMap();
  }

  void clampToMap() {
    final maxIsoX = GameMap.width * tileW * 0.52;
    final maxIsoY = GameMap.height * tileH * 1.02;
    camX = camX.clamp(-maxIsoX, maxIsoX);
    camY = camY.clamp(-60.0, maxIsoY);
  }

  /// Returns visible tile bounds [minX, maxX, minY, maxY] for fast viewport culling.
  ({int minX, int maxX, int minY, int maxY}) visibleTileBounds(Size viewport) {
    final tl = screenToWorld(const Offset(-90, -110), viewport);
    final tr = screenToWorld(Offset(viewport.width + 90, -110), viewport);
    final bl = screenToWorld(Offset(-90, viewport.height + 110), viewport);
    final br = screenToWorld(
      Offset(viewport.width + 90, viewport.height + 110),
      viewport,
    );

    final xs = [tl.dx, tr.dx, bl.dx, br.dx];
    final ys = [tl.dy, tr.dy, bl.dy, br.dy];
    final minX = xs.reduce((a, b) => a < b ? a : b).floor().clamp(0, GameMap.width - 1);
    final maxX = xs.reduce((a, b) => a > b ? a : b).ceil().clamp(0, GameMap.width - 1);
    final minY = ys.reduce((a, b) => a < b ? a : b).floor().clamp(0, GameMap.height - 1);
    final maxY = ys.reduce((a, b) => a > b ? a : b).ceil().clamp(0, GameMap.height - 1);
    return (minX: minX, maxX: maxX, minY: minY, maxY: maxY);
  }
}

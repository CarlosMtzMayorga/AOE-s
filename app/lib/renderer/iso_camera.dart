/// 2:1 Isometric projection camera with 4-angle 90° rotation, smooth pan, pinch-zoom, and culling.
library;

import 'dart:ui';

import '../engine/game_map.dart';

class IsoCamera {
  static const double tileW = 64.0;
  static const double tileH = 32.0;

  double camX = 0.0;
  double camY = 0.0;
  double zoom = 1.05;

  /// Cardinal rotation step: 0 (0°), 1 (90°), 2 (180°), 3 (270°).
  int rotationStep = 0;

  static const double minZoom = 0.52;
  static const double maxZoom = 1.85;

  static const double _cx = GameMap.width * 0.5;
  static const double _cy = GameMap.height * 0.5;

  /// Maps world tile coordinates (wx, wy) into rotated view-grid coordinates (vx, vy).
  Offset worldToViewGrid(double wx, double wy) {
    final dx = wx - _cx;
    final dy = wy - _cy;
    return switch (rotationStep & 3) {
      1 => Offset(_cx - dy, _cy + dx),
      2 => Offset(_cx - dx, _cy - dy),
      3 => Offset(_cx + dy, _cy - dx),
      _ => Offset(wx, wy),
    };
  }

  /// Exact inverse of [worldToViewGrid].
  Offset viewGridToWorld(double vx, double vy) {
    final dx = vx - _cx;
    final dy = vy - _cy;
    return switch (rotationStep & 3) {
      1 => Offset(_cx + dy, _cy - dx),
      2 => Offset(_cx - dx, _cy - dy),
      3 => Offset(_cx - dy, _cy + dx),
      _ => Offset(vx, vy),
    };
  }

  /// Painter's depth value in the current camera rotation (larger = closer to viewer).
  double depthOf(double wx, double wy) {
    final vg = worldToViewGrid(wx, wy);
    return vg.dx + vg.dy;
  }

  /// Converts rotated view-grid coordinates to raw isometric pixels.
  static Offset viewGridToIso(double vx, double vy) {
    return Offset(
      (vx - vy) * (tileW * 0.5),
      (vx + vy) * (tileH * 0.5),
    );
  }

  static Offset isoToViewGrid(double ix, double iy) {
    final halfW = tileW * 0.5;
    final halfH = tileH * 0.5;
    final vx = (ix / halfW + iy / halfH) * 0.5;
    final vy = (iy / halfH - ix / halfW) * 0.5;
    return Offset(vx, vy);
  }

  Offset worldToScreen(double wx, double wy, Size viewport) {
    final vg = worldToViewGrid(wx, wy);
    final iso = viewGridToIso(vg.dx, vg.dy);
    return Offset(
      (iso.dx - camX) * zoom + viewport.width * 0.5,
      (iso.dy - camY) * zoom + viewport.height * 0.5,
    );
  }

  Offset screenToWorld(Offset screenPos, Size viewport) {
    final ix = (screenPos.dx - viewport.width * 0.5) / zoom + camX;
    final iy = (screenPos.dy - viewport.height * 0.5) / zoom + camY;
    final vg = isoToViewGrid(ix, iy);
    return viewGridToWorld(vg.dx, vg.dy);
  }

  void centerOnWorld(double wx, double wy) {
    final vg = worldToViewGrid(wx, wy);
    final iso = viewGridToIso(vg.dx, vg.dy);
    camX = iso.dx;
    camY = iso.dy;
    clampToMap();
  }

  /// Rotates the camera by +1 (90° CW) or -1 (90° CCW) while keeping the center focus locked.
  void rotateBy(int deltaSteps, Size viewport) {
    final focus = screenToWorld(
      Offset(viewport.width * 0.5, viewport.height * 0.5),
      viewport,
    );
    rotationStep = (rotationStep + deltaSteps) & 3;
    centerOnWorld(focus.dx, focus.dy);
  }

  String get compassLabel => switch (rotationStep & 3) {
        1 => 'E',
        2 => 'S',
        3 => 'O',
        _ => 'N',
      };

  void panByScreenDelta(Offset delta) {
    camX -= delta.dx / zoom;
    camY -= delta.dy / zoom;
    clampToMap();
  }

  void zoomAround(double newZoom, Offset focalPoint, Size viewport) {
    final clamped = newZoom.clamp(minZoom, maxZoom);
    final before = screenToWorld(focalPoint, viewport);
    zoom = clamped;
    final vg = worldToViewGrid(before.dx, before.dy);
    final afterIso = viewGridToIso(vg.dx, vg.dy);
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

  /// Returns visible world tile bounds [minX, maxX, minY, maxY] for fast viewport culling.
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

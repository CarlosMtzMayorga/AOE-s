/// Smooth continuous 360° free-orbit 2:1 Isometric projection camera.
/// Supports smooth animated orbit, two-finger twist rotation, pinch-zoom, and pan.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../engine/game_map.dart';

class IsoCamera {
  static const double tileW = 64.0;
  static const double tileH = 32.0;

  double camX = 0.0;
  double camY = 0.0;
  double zoom = 1.05;

  /// Continuous smooth yaw angle in radians (0 = classic North).
  double yaw = 0.0;
  double targetYaw = 0.0;

  static const double minZoom = 0.52;
  static const double maxZoom = 1.85;

  static const double _cx = GameMap.width * 0.5;
  static const double _cy = GameMap.height * 0.5;

  /// Maps world tile coordinates (wx, wy) into continuously rotated view-grid coordinates.
  Offset worldToViewGrid(double wx, double wy) {
    final dx = wx - _cx;
    final dy = wy - _cy;
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(
      _cx + dx * c - dy * s,
      _cy + dx * s + dy * c,
    );
  }

  /// Exact inverse of [worldToViewGrid].
  Offset viewGridToWorld(double vx, double vy) {
    final dx = vx - _cx;
    final dy = vy - _cy;
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    return Offset(
      _cx + dx * c + dy * s,
      _cy - dx * s + dy * c,
    );
  }

  /// Painter's depth value in the current camera rotation (larger = closer to viewer).
  double depthOf(double wx, double wy) {
    final vg = worldToViewGrid(wx, wy);
    return vg.dx + vg.dy;
  }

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

  /// Smoothly rotates camera to [newYaw] around the current viewport focus point.
  void setYawImmediate(double newYaw, Size viewport) {
    final focus = screenToWorld(
      Offset(viewport.width * 0.5, viewport.height * 0.5),
      viewport,
    );
    yaw = newYaw;
    targetYaw = newYaw;
    centerOnWorld(focus.dx, focus.dy);
  }

  /// Queues a smooth orbit nudge (e.g. +90° or -90°), interpolated every frame.
  void nudgeOrbit(double deltaRadians) {
    targetYaw += deltaRadians;
  }

  /// Rotates immediately to the next exact 90° cardinal isometric view (0°, 90°, 180°, 270°)
  /// so multi-angle 3D buildings stay 100% locked to their ground footprint with zero turntable twist!
  void stepCardinal90Immediate(int dir, Size viewport) {
    const step = math.pi * 0.5;
    final nextYaw = (yaw / step).round() * step + dir * step;
    setYawImmediate(nextYaw, viewport);
  }

  /// Resets camera immediately back to classic North (0°).
  void resetNorthImmediate(Size viewport) {
    final nearestFull = (yaw / (math.pi * 2)).round() * (math.pi * 2);
    setYawImmediate(nearestFull, viewport);
  }

  /// Smoothly rotates to the next exact 90° cardinal isometric view (0°, 90°, 180°, 270°).
  void stepCardinal90(int dir) {
    const step = math.pi * 0.5;
    targetYaw = (targetYaw / step).round() * step + dir * step;
  }

  /// Gently settles [targetYaw] onto the nearest 90° cardinal isometric view after free-orbit drag.
  void snapTargetToCardinal90() {
    const step = math.pi * 0.5;
    targetYaw = (yaw / step).round() * step;
  }

  /// Smoothly resets camera back to classic North (0°).
  void resetNorth() {
    // Pick nearest multiple of 2*pi so it takes the shortest spin back to North
    final nearestFull = (yaw / (math.pi * 2)).round() * (math.pi * 2);
    targetYaw = nearestFull;
  }

  /// Called once per render frame for silky-smooth continuous orbit interpolation.
  bool tickSmoothOrbit(double dt, Size viewport) {
    final diff = targetYaw - yaw;
    if (diff.abs() < 0.001) {
      if (diff != 0) {
        setYawImmediate(targetYaw, viewport);
      }
      return false;
    }
    final focus = screenToWorld(
      Offset(viewport.width * 0.5, viewport.height * 0.5),
      viewport,
    );
    final factor = (1.0 - math.exp(-11.0 * dt)).clamp(0.05, 1.0);
    yaw += diff * factor;
    centerOnWorld(focus.dx, focus.dy);
    return true;
  }

  String get compassLabel {
    var deg = (yaw * 180 / math.pi) % 360;
    if (deg < 0) deg += 360;
    if (deg >= 337.5 || deg < 22.5) return 'N';
    if (deg < 67.5) return 'NE';
    if (deg < 112.5) return 'E';
    if (deg < 157.5) return 'SE';
    if (deg < 202.5) return 'S';
    if (deg < 247.5) return 'SO';
    if (deg < 292.5) return 'O';
    return 'NO';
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
    final vg = worldToViewGrid(before.dx, before.dy);
    final afterIso = viewGridToIso(vg.dx, vg.dy);
    camX = afterIso.dx - (focalPoint.dx - viewport.width * 0.5) / zoom;
    camY = afterIso.dy - (focalPoint.dy - viewport.height * 0.5) / zoom;
    clampToMap();
  }

  void clampToMap() {
    final maxIsoX = GameMap.width * tileW * 0.62;
    final maxIsoY = GameMap.height * tileH * 1.15;
    camX = camX.clamp(-maxIsoX, maxIsoX);
    camY = camY.clamp(-240.0, maxIsoY);
  }

  /// Exact 4x4 affine matrix mapping seamless 128x128 texture space directly onto
  /// the rotated isometric ground plane so terrain textures NEVER swim when panning/rotating!
  Float64List terrainShaderMatrix(
    Size viewport, {
    double texelsPerTile = 44.0,
    double worldOffsetX = 0.0,
    double worldOffsetY = 0.0,
  }) {
    final o = worldToScreen(worldOffsetX, worldOffsetY, viewport);
    final ex = worldToScreen(worldOffsetX + 1.0, worldOffsetY, viewport) - o;
    final ey = worldToScreen(worldOffsetX, worldOffsetY + 1.0, viewport) - o;
    final invT = 1.0 / texelsPerTile;
    return Float64List.fromList([
      ex.dx * invT, ex.dy * invT, 0, 0,
      ey.dx * invT, ey.dy * invT, 0, 0,
      0,            0,            1, 0,
      o.dx,         o.dy,         0, 1,
    ]);
  }

  /// Exact 4x4 affine matrix shearing a 128x128 wall texture along an arbitrary 3D wall edge (pA -> pB).
  static Float64List wallShaderMatrix({
    required Offset pA,
    required Offset pB,
    required double wallH,
    required double zoom,
    double tileSpan = 2.0,
  }) {
    final uScale = 1.0 / (tileSpan * 52.0);
    final vScale = 0.65 * zoom;
    final dx = (pB.dx - pA.dx) * uScale;
    final dy = (pB.dy - pA.dy) * uScale;
    return Float64List.fromList([
      dx,   dy,            0, 0,
      0,    vScale,        0, 0,
      0,    0,             1, 0,
      pA.dx, pA.dy - wallH, 0, 1,
    ]);
  }

  /// Returns visible world tile bounds [minX, maxX, minY, maxY] for fast viewport culling.
  ({int minX, int maxX, int minY, int maxY}) visibleTileBounds(Size viewport) {
    final tl = screenToWorld(const Offset(-100, -120), viewport);
    final tr = screenToWorld(Offset(viewport.width + 100, -120), viewport);
    final bl = screenToWorld(Offset(-100, viewport.height + 120), viewport);
    final br = screenToWorld(
      Offset(viewport.width + 100, viewport.height + 120),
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

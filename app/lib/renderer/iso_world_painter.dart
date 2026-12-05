/// High-detail 2.5D isometric painterly renderer inspired by Age of Empires & Age of Mythology.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/entities.dart';
import '../engine/models.dart';
import '../engine/simulation.dart';
import 'iso_camera.dart';

class IsoWorldPainter extends CustomPainter {
  final RtsSimulation sim;
  final IsoCamera camera;
  final Set<int> selectedUnitIds;
  final int? selectedBuildingId;
  final Rect? selectionBox;
  final BuildingType? placementMode;
  final (int, int)? placementTile;
  final double animClock;

  IsoWorldPainter({
    required this.sim,
    required this.camera,
    required this.selectedUnitIds,
    required this.selectedBuildingId,
    required this.selectionBox,
    required this.placementMode,
    required this.placementTile,
    required this.animClock,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Rich dark Mediterranean night-stone background outside map bounds
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF141820),
    );

    final bounds = camera.visibleTileBounds(size);
    final fog = sim.fogForTeam(sim.localTeam);

    // 1. Isometric textured terrain layer
    _drawTerrain(canvas, size, bounds, fog);

    // 2. Gather depth-sorted 2.5D drawables (resources, buildings, units)
    final drawables = <_DrawableItem>[];

    for (final r in sim.resources) {
      if (r.isDepleted) continue;
      if (r.tileX < bounds.minX - 2 ||
          r.tileX > bounds.maxX + 2 ||
          r.tileY < bounds.minY - 2 ||
          r.tileY > bounds.maxY + 2) {
        continue;
      }
      final f = sim.fogStateAt(sim.localTeam, r.tileX, r.tileY);
      if (f == 0) continue;
      drawables.add(_DrawableItem(
        depth: r.x + r.y,
        draw: (c) => _drawResource(c, size, r, dimmed: f == 1),
      ));
    }

    for (final b in sim.buildings) {
      if (!b.isAlive) continue;
      if (b.tileX + b.tileSize < bounds.minX - 3 ||
          b.tileX > bounds.maxX + 3 ||
          b.tileY + b.tileSize < bounds.minY - 3 ||
          b.tileY > bounds.maxY + 3) {
        continue;
      }
      final isAlly = !sim.areEnemies(sim.config.localPlayerId, b.playerId);
      final f = sim.fogStateAt(sim.localTeam, b.tileX, b.tileY);
      if (!isAlly && f == 0) continue;
      drawables.add(_DrawableItem(
        depth: b.centerX + b.centerY + b.tileSize * 0.25,
        draw: (c) => _drawBuilding(
          c,
          size,
          b,
          selected: selectedBuildingId == b.id,
          dimmed: !isAlly && f == 1,
        ),
      ));
    }

    for (final u in sim.units) {
      if (u.isDeadAndGone) continue;
      if (u.x < bounds.minX - 2 ||
          u.x > bounds.maxX + 2 ||
          u.y < bounds.minY - 2 ||
          u.y > bounds.maxY + 2) {
        continue;
      }
      final isAlly = !sim.areEnemies(sim.config.localPlayerId, u.playerId);
      if (!isAlly && !sim.isVisibleToTeam(sim.localTeam, u.x, u.y)) continue;
      drawables.add(_DrawableItem(
        depth: u.x + u.y + 0.15,
        draw: (c) => _drawUnit(
          c,
          size,
          u,
          selected: selectedUnitIds.contains(u.id),
        ),
      ));
    }

    drawables.sort((a, b) => a.depth.compareTo(b.depth));
    for (final item in drawables) {
      item.draw(canvas);
    }

    // 3. Projectiles (arrows & fire arrows)
    _drawProjectiles(canvas, size);

    // 4. Visual effects (tap order ripples, sparks, shockwaves, floating +resource text)
    _drawEffects(canvas, size);

    // 5. Building placement ghost preview
    if (placementMode != null && placementTile != null) {
      _drawPlacementPreview(canvas, size, placementMode!, placementTile!);
    }

    // 6. Fog of war shroud overlay
    _drawFogOverlay(canvas, size, bounds, fog);

    // 7. Rally point line for selected building
    if (selectedBuildingId != null) {
      final b = sim.findBuildingById(selectedBuildingId!);
      if (b != null &&
          b.isAlive &&
          b.playerId == sim.config.localPlayerId &&
          b.spec.trainableUnits.isNotEmpty) {
        _drawRallyLine(canvas, size, b);
      }
    }

    // 8. Marquee multi-selection box
    if (selectionBox != null) {
      canvas.drawRect(
        selectionBox!,
        Paint()..color = const Color(0x33FFD54F),
      );
      canvas.drawRect(
        selectionBox!,
        Paint()
          ..color = const Color(0xEEFFD54F)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }
  }

  // ==================== TERRAIN ====================

  void _drawTerrain(
    Canvas canvas,
    Size size,
    ({int minX, int maxX, int minY, int maxY}) bounds,
    List<int> fog,
  ) {
    final fill = Paint()..style = PaintingStyle.fill;
    final detailPaint = Paint()..style = PaintingStyle.fill;
    final z = camera.zoom;

    for (int ty = bounds.minY; ty <= bounds.maxY; ty++) {
      for (int tx = bounds.minX; tx <= bounds.maxX; tx++) {
        final idx = sim.map.index(tx, ty);
        if (fog[idx] == 0) continue;

        final terrain = sim.map.terrain[idx];
        final elev = sim.map.elevation[idx];

        final top = camera.worldToScreen(tx.toDouble(), ty.toDouble(), size);
        final right = camera.worldToScreen(tx + 1.0, ty.toDouble(), size);
        final bottom = camera.worldToScreen(tx + 1.0, ty + 1.0, size);
        final left = camera.worldToScreen(tx.toDouble(), ty + 1.0, size);

        final path = Path()
          ..moveTo(top.dx, top.dy)
          ..lineTo(right.dx + 0.6, right.dy)
          ..lineTo(bottom.dx, bottom.dy + 0.6)
          ..lineTo(left.dx - 0.6, left.dy)
          ..close();

        fill.color = _terrainTileColor(terrain, elev, tx, ty);
        canvas.drawPath(path, fill);

        final cx = (top.dx + bottom.dx) * 0.5;
        final cy = (top.dy + bottom.dy) * 0.5;

        // Animated water shimmer waves
        if (terrain == TerrainType.water || terrain == TerrainType.shallowWater) {
          final wavePhase = math.sin(animClock * 2.4 + tx * 0.7 + ty * 0.5);
          if (wavePhase > 0.25) {
            detailPaint.color = const Color(0x55CCF2FF);
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(cx + wavePhase * 5 * z, cy),
                width: 14 * z,
                height: 3 * z,
              ),
              detailPaint,
            );
          }
        } else if (terrain == TerrainType.cliff) {
          // Layered sunlit 3D cliff boulder face
          final rockPath = Path()
            ..moveTo(left.dx, left.dy)
            ..lineTo(top.dx, top.dy - 14 * z)
            ..lineTo(right.dx, right.dy - 10 * z)
            ..lineTo(bottom.dx, bottom.dy)
            ..close();
          detailPaint.color = const Color(0xFF7B7368);
          canvas.drawPath(rockPath, detailPaint);
          final darkFace = Path()
            ..moveTo(top.dx, top.dy - 14 * z)
            ..lineTo(right.dx, right.dy - 10 * z)
            ..lineTo(bottom.dx, bottom.dy)
            ..lineTo(cx, cy - 3 * z)
            ..close();
          detailPaint.color = const Color(0xFF544E46);
          canvas.drawPath(darkFace, detailPaint);
        } else {
          // Subtle warm organic ground texture tufts / wildflowers / pebbles
          final decor = sim.map.tileDecor[idx];
          if (decor == 1 && z > 0.65) {
            detailPaint.color = const Color(0x55365F25);
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(cx - 5 * z, cy + 2 * z),
                width: 7 * z,
                height: 3.5 * z,
              ),
              detailPaint,
            );
          } else if (decor == 2 && z > 0.75) {
            // Sunlit Mediterranean wildflower dots
            detailPaint.color = const Color(0xCCFFE082);
            canvas.drawCircle(Offset(cx + 4 * z, cy - 1 * z), 1.6 * z, detailPaint);
            detailPaint.color = const Color(0xCCFFFFFF);
            canvas.drawCircle(Offset(cx - 3 * z, cy + 3 * z), 1.3 * z, detailPaint);
          } else if (decor == 3 && z > 0.75) {
            detailPaint.color = const Color(0x448D7755);
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(cx + 2 * z, cy),
                width: 6 * z,
                height: 3 * z,
              ),
              detailPaint,
            );
          }
        }
      }
    }
  }

  Color _terrainTileColor(TerrainType t, double elev, int tx, int ty) {
    final checker = ((tx + ty) & 1) == 0 ? 0.025 : -0.025;
    final shade = ((elev - 0.5) * 0.16 + checker).clamp(-0.14, 0.14);
    final base = switch (t) {
      TerrainType.grass => const Color(0xFF6B9847),
      TerrainType.grassLush => const Color(0xFF56853C),
      TerrainType.dirt => const Color(0xFFB39463),
      TerrainType.sand => const Color(0xFFD9C086),
      TerrainType.shallowWater => const Color(0xFF3E95B5),
      TerrainType.water => const Color(0xFF1E648F),
      TerrainType.cliff => const Color(0xFF6A6258),
    };
    return _adjustBrightness(base, shade);
  }

  // ==================== RESOURCES ====================

  void _drawResource(
    Canvas canvas,
    Size size,
    ResourceNode r, {
    required bool dimmed,
  }) {
    final pos = camera.worldToScreen(r.x, r.y, size);
    final z = camera.zoom;
    final fullness = (r.remaining / r.maxAmount).clamp(0.35, 1.0);
    final s = z * (0.72 + 0.28 * fullness);

    // Warm elliptical ground shadow
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(pos.dx + 4 * s, pos.dy + 3 * s),
        width: 28 * s,
        height: 14 * s,
      ),
      Paint()..color = const Color(0x5512140D),
    );

    switch (r.type) {
      case ResourceType.wood:
        // Mediterranean Oak / Cypress Tree
        // Trunk
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(pos.dx, pos.dy - 8 * s),
              width: 6.5 * s,
              height: 18 * s,
            ),
            Radius.circular(2 * s),
          ),
          Paint()..color = const Color(0xFF5D3E26),
        );
        // Layered sunlit foliage canopy
        final darkLeaf = r.variant == 0
            ? const Color(0xFF224F26)
            : const Color(0xFF2B5C28);
        final midLeaf = r.variant == 0
            ? const Color(0xFF357332)
            : const Color(0xFF428434);
        final sunLeaf = const Color(0xFF6AA844);

        if (r.variant == 2) {
          // Tall Mediterranean Cypress silhouette
          final p1 = Path()
            ..moveTo(pos.dx, pos.dy - 44 * s)
            ..quadraticBezierTo(pos.dx + 12 * s, pos.dy - 20 * s, pos.dx + 8 * s, pos.dy - 10 * s)
            ..lineTo(pos.dx - 8 * s, pos.dy - 10 * s)
            ..quadraticBezierTo(pos.dx - 12 * s, pos.dy - 20 * s, pos.dx, pos.dy - 44 * s);
          canvas.drawPath(p1, Paint()..color = darkLeaf);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(pos.dx - 2 * s, pos.dy - 26 * s),
              width: 9 * s,
              height: 22 * s,
            ),
            Paint()..color = midLeaf,
          );
        } else {
          // Full leafy oak crown with directional golden sunlight on top-left
          canvas.drawCircle(
            Offset(pos.dx + 5 * s, pos.dy - 20 * s),
            12.5 * s,
            Paint()..color = darkLeaf,
          );
          canvas.drawCircle(
            Offset(pos.dx - 5 * s, pos.dy - 22 * s),
            13 * s,
            Paint()..color = midLeaf,
          );
          canvas.drawCircle(
            Offset(pos.dx, pos.dy - 29 * s),
            12 * s,
            Paint()..color = midLeaf,
          );
          canvas.drawCircle(
            Offset(pos.dx - 4 * s, pos.dy - 31 * s),
            7.5 * s,
            Paint()..color = sunLeaf,
          );
        }

      case ResourceType.food:
        // Lush berry bush with bright crimson/amber fruit clusters
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx, pos.dy - 5 * s),
            width: 24 * s,
            height: 15 * s,
          ),
          Paint()..color = const Color(0xFF2D662A),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx - 3 * s, pos.dy - 9 * s),
            width: 18 * s,
            height: 11 * s,
          ),
          Paint()..color = const Color(0xFF478A38),
        );
        final berryPaint = Paint()..color = const Color(0xFFE53935);
        final berryHi = Paint()..color = const Color(0xFFFFB74D);
        for (final off in const [
          [-6.0, -7.0],
          [1.0, -10.0],
          [6.0, -5.0],
          [-2.0, -3.0],
          [5.0, -9.0],
        ]) {
          canvas.drawCircle(
            Offset(pos.dx + off[0] * s, pos.dy + off[1] * s),
            2.3 * s,
            berryPaint,
          );
          canvas.drawCircle(
            Offset(pos.dx + (off[0] - 0.6) * s, pos.dy + (off[1] - 0.6) * s),
            0.9 * s,
            berryHi,
          );
        }

      case ResourceType.gold:
        // Faceted golden ore boulder with shimmering metallic veins
        final rock = Path()
          ..moveTo(pos.dx - 15 * s, pos.dy + 2 * s)
          ..lineTo(pos.dx - 10 * s, pos.dy - 14 * s)
          ..lineTo(pos.dx + 2 * s, pos.dy - 19 * s)
          ..lineTo(pos.dx + 14 * s, pos.dy - 9 * s)
          ..lineTo(pos.dx + 15 * s, pos.dy + 3 * s)
          ..lineTo(pos.dx, pos.dy + 7 * s)
          ..close();
        canvas.drawPath(rock, Paint()..color = const Color(0xFF7B6E5B));

        // Shadow right facet
        final rightFacet = Path()
          ..moveTo(pos.dx + 2 * s, pos.dy - 19 * s)
          ..lineTo(pos.dx + 14 * s, pos.dy - 9 * s)
          ..lineTo(pos.dx + 15 * s, pos.dy + 3 * s)
          ..lineTo(pos.dx, pos.dy + 7 * s)
          ..close();
        canvas.drawPath(rightFacet, Paint()..color = const Color(0xFF564B3E));

        // Gleaming gold ore veins
        final shimmer = 0.75 + 0.25 * math.sin(animClock * 3.5 + r.id);
        final goldPaint = Paint()
          ..color = Color.lerp(
            const Color(0xFFD4A017),
            const Color(0xFFFFF176),
            shimmer,
          )!;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx - 5 * s, pos.dy - 7 * s),
            width: 8 * s,
            height: 5 * s,
          ),
          goldPaint,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx + 4 * s, pos.dy - 4 * s),
            width: 6.5 * s,
            height: 4.5 * s,
          ),
          goldPaint,
        );
        canvas.drawCircle(
          Offset(pos.dx - 1 * s, pos.dy - 13 * s),
          3.2 * s,
          goldPaint,
        );
    }

    if (dimmed) {
      canvas.drawCircle(
        Offset(pos.dx, pos.dy - 12 * s),
        18 * s,
        Paint()..color = const Color(0x550C121E),
      );
    }
  }

  // ==================== BUILDINGS ====================

  void _drawBuilding(
    Canvas canvas,
    Size size,
    BuildingEntity b, {
    required bool selected,
    required bool dimmed,
  }) {
    final palette = kPlayerColors[
        sim.players[b.playerId]!.config.colorIndex % kPlayerColors.length];
    final teamColor = Color(palette.primaryArgb);
    final teamAccent = Color(palette.accentArgb);
    final z = camera.zoom;

    // Footprint diamond corners
    final top = camera.worldToScreen(b.tileX.toDouble(), b.tileY.toDouble(), size);
    final right = camera.worldToScreen(
      (b.tileX + b.tileSize).toDouble(),
      b.tileY.toDouble(),
      size,
    );
    final bottom = camera.worldToScreen(
      (b.tileX + b.tileSize).toDouble(),
      (b.tileY + b.tileSize).toDouble(),
      size,
    );
    final left = camera.worldToScreen(
      b.tileX.toDouble(),
      (b.tileY + b.tileSize).toDouble(),
      size,
    );
    final center = Offset((top.dx + bottom.dx) * 0.5, (top.dy + bottom.dy) * 0.5);

    final basePath = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(right.dx, right.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(left.dx, left.dy)
      ..close();

    // Ground stone courtyard / shadow pad
    canvas.drawPath(
      basePath.shift(Offset(4 * z, 4 * z)),
      Paint()..color = const Color(0x550E110C),
    );
    canvas.drawPath(basePath, Paint()..color = const Color(0xFF9C8B6E));
    canvas.drawPath(
      basePath,
      Paint()
        ..color = selected ? const Color(0xFF69F0AE) : const Color(0x664A3E2D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2.8 : 1.1,
    );

    final hFactor = b.isComplete ? 1.0 : (0.25 + 0.75 * b.buildProgress);
    final wallH = switch (b.type) {
      BuildingType.townCenter => 42.0,
      BuildingType.tower => 56.0,
      BuildingType.barracks => 34.0,
      BuildingType.archeryRange => 28.0,
      BuildingType.blacksmith => 26.0,
      BuildingType.house => 24.0,
      BuildingType.wall => 22.0,
    } * z * hFactor;

    // Draw isometric 3D stone/plaster walls
    final leftWallColor = switch (b.type) {
      BuildingType.townCenter => const Color(0xFFE7DFCF), // sunlit marble
      BuildingType.tower || BuildingType.wall => const Color(0xFFB5AA98),
      BuildingType.barracks => const Color(0xFFC8B9A0),
      BuildingType.blacksmith => const Color(0xFF9E9284),
      _ => const Color(0xFFDFCFB2),
    };
    final rightWallColor = _adjustBrightness(leftWallColor, -0.18);

    // Inset structure slightly inside courtyard (except walls!)
    final inset = b.type == BuildingType.wall ? 0.08 : 0.14;
    Offset lerpPt(Offset a, Offset target, double t) =>
        Offset(a.dx + (target.dx - a.dx) * t, a.dy + (target.dy - a.dy) * t);

    final iTop = lerpPt(top, center, inset);
    final iRight = lerpPt(right, center, inset);
    final iBottom = lerpPt(bottom, center, inset);
    final iLeft = lerpPt(left, center, inset);

    // Left (sunlit) wall face
    final leftFace = Path()
      ..moveTo(iLeft.dx, iLeft.dy)
      ..lineTo(iBottom.dx, iBottom.dy)
      ..lineTo(iBottom.dx, iBottom.dy - wallH)
      ..lineTo(iLeft.dx, iLeft.dy - wallH)
      ..close();
    canvas.drawPath(leftFace, Paint()..color = leftWallColor);

    // Right (shaded) wall face
    final rightFace = Path()
      ..moveTo(iBottom.dx, iBottom.dy)
      ..lineTo(iRight.dx, iRight.dy)
      ..lineTo(iRight.dx, iRight.dy - wallH)
      ..lineTo(iBottom.dx, iBottom.dy - wallH)
      ..close();
    canvas.drawPath(rightFace, Paint()..color = rightWallColor);

    // Architectural masonry lines & arched doorway
    final trimPaint = Paint()
      ..color = const Color(0x553B2E22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0 * z;
    canvas.drawPath(leftFace, trimPaint);
    canvas.drawPath(rightFace, trimPaint);

    // Roofs & Unique Age of Empires / AoM Silhouettes
    final roofTop = Offset(iTop.dx, iTop.dy - wallH);
    final roofRight = Offset(iRight.dx, iRight.dy - wallH);
    final roofBottom = Offset(iBottom.dx, iBottom.dy - wallH);
    final roofLeft = Offset(iLeft.dx, iLeft.dy - wallH);
    final roofCenter = Offset(center.dx, center.dy - wallH);

    if (b.type == BuildingType.wall) {
      // Top battlement walkway + automatic connections to adjacent walls!
      final topCap = Path()
        ..moveTo(roofTop.dx, roofTop.dy)
        ..lineTo(roofRight.dx, roofRight.dy)
        ..lineTo(roofBottom.dx, roofBottom.dy)
        ..lineTo(roofLeft.dx, roofLeft.dy)
        ..close();
      canvas.drawPath(topCap, Paint()..color = const Color(0xFFCFC4B2));
      // Team colored merlon trim
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(roofCenter.dx, roofCenter.dy - 3 * z),
          width: 10 * z,
          height: 5 * z,
        ),
        Paint()..color = teamColor,
      );
      // Connect visually to neighbor walls
      final connPaint = Paint()
        ..color = const Color(0xFFA99D8A)
        ..strokeWidth = 8 * z
        ..strokeCap = StrokeCap.round;
      for (final d in const [
        [1, 0],
        [-1, 0],
        [0, 1],
        [0, -1],
      ]) {
        if (sim.hasWallAt(b.playerId, b.tileX + d[0], b.tileY + d[1])) {
          final nPos = camera.worldToScreen(
            b.tileX + d[0] + 0.5,
            b.tileY + d[1] + 0.5,
            size,
          );
          canvas.drawLine(
            Offset(center.dx, center.dy - wallH * 0.5),
            Offset(
              (center.dx + nPos.dx) * 0.5,
              (center.dy + nPos.dy) * 0.5 - wallH * 0.5,
            ),
            connPaint,
          );
        }
      }
    } else if (b.type == BuildingType.townCenter) {
      // Grand terracotta hipped roof + golden Mythic dome cupola + marble pillars
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 24 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        const Color(0xFFB84A32),
        const Color(0xFF8C3320),
      );
      // Golden dome cupola
      canvas.drawCircle(
        Offset(roofApex.dx, roofApex.dy - 2 * z),
        10 * z * hFactor,
        Paint()..color = const Color(0xFFE0B04B),
      );
      canvas.drawCircle(
        Offset(roofApex.dx - 3 * z, roofApex.dy - 5 * z),
        4 * z * hFactor,
        Paint()..color = const Color(0xFFFFF3B0),
      );
      // Arched palace entrance
      final doorCenter = Offset(
        (iLeft.dx + iBottom.dx) * 0.5,
        (iLeft.dy + iBottom.dy) * 0.5 - 8 * z,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromCenter(center: doorCenter, width: 11 * z, height: 15 * z),
          topLeft: Radius.circular(6 * z),
          topRight: Radius.circular(6 * z),
        ),
        Paint()..color = const Color(0xFF3E2723),
      );
      _drawBanner(canvas, Offset(roofApex.dx, roofApex.dy - 10 * z), z, teamColor, teamAccent);
    } else if (b.type == BuildingType.tower) {
      // Battlements + conical terracotta watchtower roof + team pennant
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 24 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        teamColor,
        _adjustBrightness(teamColor, -0.22),
      );
      // Arrow slits
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset((iLeft.dx + iBottom.dx) * 0.5, center.dy - wallH * 0.55),
          width: 3 * z,
          height: 10 * z,
        ),
        Paint()..color = const Color(0xFF231F1C),
      );
      _drawBanner(canvas, roofApex, z, teamColor, teamAccent);
    } else if (b.type == BuildingType.barracks) {
      // Fortified barracks roof + team shield emblem + spear rack
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 16 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        const Color(0xFF7D3C2C),
        const Color(0xFF5A281D),
      );
      // Bronze war shield on front wall
      final shieldPos = Offset(
        (iLeft.dx + iBottom.dx) * 0.5,
        (iLeft.dy + iBottom.dy) * 0.5 - wallH * 0.45,
      );
      canvas.drawCircle(shieldPos, 6.5 * z, Paint()..color = const Color(0xFFD4A017));
      canvas.drawCircle(shieldPos, 4.2 * z, Paint()..color = teamColor);
      _drawBanner(canvas, roofApex, z, teamColor, teamAccent);
    } else if (b.type == BuildingType.archeryRange) {
      // Timber & striped awning roof + painted bullseye archery target!
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 14 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        const Color(0xFFC29B52),
        const Color(0xFF947236),
      );
      final targetPos = Offset(iRight.dx - 4 * z, iRight.dy - 10 * z);
      canvas.drawCircle(targetPos, 6 * z, Paint()..color = const Color(0xFFF5EFE0));
      canvas.drawCircle(targetPos, 4 * z, Paint()..color = const Color(0xFFC62828));
      canvas.drawCircle(targetPos, 1.8 * z, Paint()..color = const Color(0xFFFFD54F));
      _drawBanner(canvas, roofApex, z, teamColor, teamAccent);
    } else if (b.type == BuildingType.blacksmith) {
      // Stone smithy roof + glowing orange furnace chimney & rising smoke!
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 14 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        const Color(0xFF5D534B),
        const Color(0xFF3E3731),
      );
      // Chimney
      final chimPos = Offset(roofRight.dx - 6 * z, roofRight.dy - 14 * z);
      canvas.drawRect(
        Rect.fromCenter(center: chimPos, width: 7 * z, height: 14 * z),
        Paint()..color = const Color(0xFF4A423D),
      );
      // Furnace glow
      final glow = 0.7 + 0.3 * math.sin(animClock * 6.0 + b.id);
      canvas.drawCircle(
        Offset((iLeft.dx + iBottom.dx) * 0.5, (iLeft.dy + iBottom.dy) * 0.5 - 7 * z),
        5 * z,
        Paint()
          ..color = Color.lerp(
            const Color(0xFFE65100),
            const Color(0xFFFFD54F),
            glow,
          )!,
      );
      // Rising forge smoke puff
      if (b.isComplete) {
        final puffT = (animClock * 0.6 + b.id * 0.3) % 1.0;
        canvas.drawCircle(
          Offset(chimPos.dx + puffT * 8 * z, chimPos.dy - 10 * z - puffT * 18 * z),
          (4 + puffT * 5) * z,
          Paint()..color = Color.fromARGB(((1 - puffT) * 110).round(), 210, 205, 195),
        );
      }
    } else {
      // Mediterranean Villa House
      final roofApex = Offset(roofCenter.dx, roofCenter.dy - 14 * z * hFactor);
      _drawPitchedRoof(
        canvas,
        roofTop,
        roofRight,
        roofBottom,
        roofLeft,
        roofApex,
        const Color(0xFFC25B3E),
        const Color(0xFF94412B),
      );
      // Team colored awning stripe
      canvas.drawLine(
        Offset(iLeft.dx, iLeft.dy - wallH * 0.75),
        Offset(iBottom.dx, iBottom.dy - wallH * 0.75),
        Paint()
          ..color = teamColor
          ..strokeWidth = 3.5 * z,
      );
    }

    // Wooden scaffolding & progress bar if under construction
    if (!b.isComplete) {
      final scafPaint = Paint()
        ..color = const Color(0xFF795548)
        ..strokeWidth = 2.0 * z;
      canvas.drawLine(iLeft, Offset(iLeft.dx, iLeft.dy - 26 * z), scafPaint);
      canvas.drawLine(iRight, Offset(iRight.dx, iRight.dy - 26 * z), scafPaint);
      canvas.drawLine(
        Offset(iLeft.dx, iLeft.dy - 16 * z),
        Offset(iRight.dx, iRight.dy - 16 * z),
        scafPaint,
      );
      _drawProgressBar(
        canvas,
        Offset(center.dx, center.dy - wallH - 22 * z),
        36 * z,
        b.buildProgress,
        const Color(0xFF40C4FF),
      );
    }

    // Active training/research progress bar
    if (b.isComplete &&
        b.playerId == sim.config.localPlayerId &&
        (b.trainQueue.isNotEmpty || b.activeResearch != null)) {
      final prog = b.trainQueue.isNotEmpty
          ? b.trainQueue.first.progress
          : b.activeResearch!.progress;
      _drawProgressBar(
        canvas,
        Offset(center.dx, center.dy - wallH - 30 * z),
        34 * z,
        prog,
        const Color(0xFFFFD54F),
      );
    }

    // HP bar if damaged or selected
    if (selected || b.hp < b.maxHp) {
      _drawHealthBar(
        canvas,
        Offset(center.dx, center.dy - wallH - 22 * z),
        40 * z,
        (b.hp / b.maxHp).clamp(0.0, 1.0),
        teamColor,
      );
    }

    if (dimmed) {
      canvas.drawPath(basePath, Paint()..color = const Color(0x550D121C));
    }
  }

  void _drawPitchedRoof(
    Canvas canvas,
    Offset top,
    Offset right,
    Offset bottom,
    Offset left,
    Offset apex,
    Color sunlitColor,
    Color shadedColor,
  ) {
    final leftSlope = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(apex.dx, apex.dy)
      ..close();
    final rightSlope = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(right.dx, right.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(apex.dx, apex.dy)
      ..close();
    canvas.drawPath(leftSlope, Paint()..color = sunlitColor);
    canvas.drawPath(rightSlope, Paint()..color = shadedColor);
  }

  void _drawBanner(
    Canvas canvas,
    Offset base,
    double z,
    Color primary,
    Color accent,
  ) {
    final poleTop = Offset(base.dx, base.dy - 15 * z);
    canvas.drawLine(
      base,
      poleTop,
      Paint()
        ..color = const Color(0xFFD7C299)
        ..strokeWidth = 1.6 * z,
    );
    final wave = math.sin(animClock * 5.0 + base.dx * 0.05) * 2.5 * z;
    final flag = Path()
      ..moveTo(poleTop.dx, poleTop.dy)
      ..lineTo(poleTop.dx + 12 * z, poleTop.dy + 3 * z + wave)
      ..lineTo(poleTop.dx, poleTop.dy + 8 * z)
      ..close();
    canvas.drawPath(flag, Paint()..color = primary);
    canvas.drawCircle(
      Offset(poleTop.dx + 4 * z, poleTop.dy + 4 * z),
      1.6 * z,
      Paint()..color = accent,
    );
  }

  // ==================== UNITS ====================

  void _drawUnit(
    Canvas canvas,
    Size size,
    UnitEntity u, {
    required bool selected,
  }) {
    final pos = camera.worldToScreen(u.x, u.y, size);
    final z = camera.zoom;
    final palette = kPlayerColors[
        sim.players[u.playerId]!.config.colorIndex % kPlayerColors.length];
    final teamColor =
        u.hitFlashTimer > 0 ? const Color(0xFFFFFFFF) : Color(palette.primaryArgb);
    final teamAccent = Color(palette.accentArgb);

    final isMythic = u.type == UnitType.mythic;
    final isCav = u.type == UnitType.cavalry;
    final scale = isMythic ? 1.38 * z : (isCav ? 1.15 * z : 1.0 * z);

    // Dying tilt/fade
    double alpha = 1.0;
    double fallOffset = 0.0;
    if (u.animState == UnitAnimState.dying) {
      alpha = (u.deathTimer / 0.6).clamp(0.0, 1.0);
      fallOffset = (1.0 - alpha) * 8 * z;
    }

    // Ground drop shadow
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(pos.dx, pos.dy + 2 * z),
        width: (isCav ? 24 : 18) * scale,
        height: 9 * scale,
      ),
      Paint()..color = Color.fromARGB((95 * alpha).round(), 12, 14, 10),
    );

    // Mythic golden AoM ground aura ring!
    if (isMythic && u.isAlive) {
      final pulse = 0.75 + 0.25 * math.sin(animClock * 4.5 + u.id);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1 * z),
          width: 28 * scale * pulse,
          height: 14 * scale * pulse,
        ),
        Paint()
          ..color = const Color(0x77FFD54F)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2 * z,
      );
    }

    // Selection ring (glowing emerald/gold)
    if (selected) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1 * z),
          width: (isCav ? 28 : 22) * scale,
          height: 12 * scale,
        ),
        Paint()
          ..color = const Color(0xFF69F0AE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }

    // Walk/action animation offsets
    final walkBob = u.animState == UnitAnimState.move
        ? (math.sin(u.animTime * 12.0).abs() * -3.5 * scale)
        : 0.0;
    final actionSwing = (u.animState == UnitAnimState.attack ||
            u.animState == UnitAnimState.gather ||
            u.animState == UnitAnimState.build)
        ? math.sin(u.animTime * 11.0)
        : 0.0;
    final dir = u.facingX >= 0 ? 1.0 : -1.0;

    final bodyBase = Offset(pos.dx, pos.dy + walkBob + fallOffset);

    if (isCav) {
      _drawCavalryUnit(canvas, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha);
    } else if (isMythic) {
      _drawMinotaurUnit(canvas, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha);
    } else {
      _drawHumanoidUnit(canvas, u, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha);
    }

    // Health bar when selected or damaged
    if (u.isAlive && (selected || u.hp < u.maxHp)) {
      _drawHealthBar(
        canvas,
        Offset(pos.dx, pos.dy - (isMythic ? 36 : (isCav ? 32 : 25)) * z),
        (isMythic ? 30 : 22) * z,
        (u.hp / u.maxHp).clamp(0.0, 1.0),
        Color(palette.primaryArgb),
      );
    }
  }

  void _drawHumanoidUnit(
    Canvas canvas,
    UnitEntity u,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamAccent,
    double swing,
    double alpha,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);

    // Legs
    final legSpread = u.animState == UnitAnimState.move
        ? math.sin(u.animTime * 12.0) * 3.0 * s
        : 0.0;
    final legPaint = Paint()
      ..color = a(const Color(0xFF4E342E))
      ..strokeWidth = 2.6 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(base.dx - 2 * s, base.dy - 7 * s),
      Offset(base.dx - 2 * s - legSpread, base.dy),
      legPaint,
    );
    canvas.drawLine(
      Offset(base.dx + 2 * s, base.dy - 7 * s),
      Offset(base.dx + 2 * s + legSpread, base.dy),
      legPaint,
    );

    // Tunic / Torso
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 11.5 * s),
          width: 9.5 * s,
          height: 11 * s,
        ),
        Radius.circular(3.5 * s),
      ),
      Paint()..color = a(teamColor),
    );

    // Head
    canvas.drawCircle(
      Offset(base.dx, base.dy - 19 * s),
      4.2 * s,
      Paint()..color = a(const Color(0xFFEBC09C)),
    );

    if (u.type == UnitType.villager) {
      // Sun hat / straw brim
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 21.5 * s),
          width: 11 * s,
          height: 4 * s,
        ),
        Paint()..color = a(const Color(0xFFD7B377)),
      );
      // Tool (axe/hammer)
      canvas.drawLine(
        Offset(base.dx + dir * 3 * s, base.dy - 12 * s),
        Offset(base.dx + dir * (9 + swing * 3) * s, base.dy - (16 - swing * 5) * s),
        Paint()
          ..color = a(const Color(0xFF6D4C41))
          ..strokeWidth = 2.0 * s,
      );
      // Visible carried resource bundle!
      if (u.carryingAmount > 0 && u.carryingType != null) {
        final bundleColor = switch (u.carryingType!) {
          ResourceType.wood => const Color(0xFF795548),
          ResourceType.food => const Color(0xFFE53935),
          ResourceType.gold => const Color(0xFFFFD54F),
        };
        canvas.drawCircle(
          Offset(base.dx - dir * 5 * s, base.dy - 14 * s),
          3.8 * s,
          Paint()..color = a(bundleColor),
        );
      }
    } else if (u.type == UnitType.infantry) {
      // Bronze Corinthian helmet + team plume!
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 19.5 * s),
          width: 9.5 * s,
          height: 9 * s,
        ),
        math.pi,
        math.pi,
        true,
        Paint()..color = a(const Color(0xFFD4A017)),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(base.dx - dir * 1 * s, base.dy - 24.5 * s),
          width: 7 * s,
          height: 3.5 * s,
        ),
        Paint()..color = a(teamAccent),
      );
      // Round bronze Hoplite shield
      canvas.drawCircle(
        Offset(base.dx - dir * 5.2 * s, base.dy - 11.5 * s),
        5.4 * s,
        Paint()..color = a(const Color(0xFFD4A017)),
      );
      canvas.drawCircle(
        Offset(base.dx - dir * 5.2 * s, base.dy - 11.5 * s),
        3.4 * s,
        Paint()..color = a(teamColor),
      );
      // Thrusting spear
      final thrust = swing * 4.5 * s;
      canvas.drawLine(
        Offset(base.dx + dir * 2 * s, base.dy - 11 * s),
        Offset(base.dx + dir * (13 * s + thrust), base.dy - 17 * s),
        Paint()
          ..color = a(const Color(0xFFE0E0E0))
          ..strokeWidth = 2.0 * s,
      );
    } else if (u.type == UnitType.archer) {
      // Hooded cloak
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 19.5 * s),
          width: 9.5 * s,
          height: 9.5 * s,
        ),
        math.pi * 0.9,
        math.pi * 1.2,
        true,
        Paint()..color = a(_adjustBrightness(teamColor, -0.15)),
      );
      // Curved wooden bow
      final bowCenter = Offset(base.dx + dir * 6.5 * s, base.dy - 13 * s);
      canvas.drawArc(
        Rect.fromCenter(center: bowCenter, width: 7 * s, height: 13 * s),
        dir > 0 ? -math.pi * 0.45 : math.pi * 0.55,
        math.pi * 0.9,
        false,
        Paint()
          ..color = a(const Color(0xFF8D5B2D))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * s,
      );
    }
  }

  void _drawCavalryUnit(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamAccent,
    double swing,
    double alpha,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);

    // Horse body
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 9 * s),
          width: 18 * s,
          height: 9.5 * s,
        ),
        Radius.circular(4.5 * s),
      ),
      Paint()..color = a(const Color(0xFF8D5524)),
    );
    // Horse neck & head
    canvas.drawLine(
      Offset(base.dx + dir * 7 * s, base.dy - 11 * s),
      Offset(base.dx + dir * 11 * s, base.dy - 17 * s),
      Paint()
        ..color = a(const Color(0xFF75431C))
        ..strokeWidth = 4.2 * s
        ..strokeCap = StrokeCap.round,
    );
    // Horse legs
    final legPaint = Paint()
      ..color = a(const Color(0xFF5D3415))
      ..strokeWidth = 2.2 * s;
    canvas.drawLine(
      Offset(base.dx - 6 * s, base.dy - 6 * s),
      Offset(base.dx - 7 * s, base.dy),
      legPaint,
    );
    canvas.drawLine(
      Offset(base.dx + 6 * s, base.dy - 6 * s),
      Offset(base.dx + 7 * s, base.dy),
      legPaint,
    );
    // Rider armored torso + cape
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(base.dx - dir * 1 * s, base.dy - 17 * s),
          width: 8 * s,
          height: 9 * s,
        ),
        Radius.circular(3 * s),
      ),
      Paint()..color = a(teamColor),
    );
    // Helmeted head
    canvas.drawCircle(
      Offset(base.dx - dir * 1 * s, base.dy - 23.5 * s),
      3.8 * s,
      Paint()..color = a(const Color(0xFFD9D9D9)),
    );
    // Long cavalry lance with team pennant
    canvas.drawLine(
      Offset(base.dx - dir * 3 * s, base.dy - 16 * s),
      Offset(base.dx + dir * (17 + swing * 4) * s, base.dy - 22 * s),
      Paint()
        ..color = a(const Color(0xFFECEFF1))
        ..strokeWidth = 2.2 * s,
    );
    canvas.drawCircle(
      Offset(base.dx + dir * 12 * s, base.dy - 20 * s),
      2.3 * s,
      Paint()..color = a(teamAccent),
    );
  }

  void _drawMinotaurUnit(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamAccent,
    double swing,
    double alpha,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);

    // Muscular legs
    final legPaint = Paint()
      ..color = a(const Color(0xFF5C3A21))
      ..strokeWidth = 3.8 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(base.dx - 3.5 * s, base.dy - 8 * s),
      Offset(base.dx - 4.5 * s, base.dy),
      legPaint,
    );
    canvas.drawLine(
      Offset(base.dx + 3.5 * s, base.dy - 8 * s),
      Offset(base.dx + 4.5 * s, base.dy),
      legPaint,
    );

    // Broad Minotaur bronze-armored torso + team loincloth
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 14 * s),
          width: 14 * s,
          height: 13 * s,
        ),
        Radius.circular(5 * s),
      ),
      Paint()..color = a(const Color(0xFF6E4325)),
    );
    // Team war shoulder pauldrons
    canvas.drawCircle(
      Offset(base.dx - 6 * s, base.dy - 18 * s),
      4.2 * s,
      Paint()..color = a(teamColor),
    );
    canvas.drawCircle(
      Offset(base.dx + 6 * s, base.dy - 18 * s),
      4.2 * s,
      Paint()..color = a(teamColor),
    );

    // Bull head + gleaming ivory curved horns
    canvas.drawCircle(
      Offset(base.dx, base.dy - 22.5 * s),
      5.2 * s,
      Paint()..color = a(const Color(0xFF523018)),
    );
    final hornPaint = Paint()
      ..color = a(const Color(0xFFFFF8E1))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(base.dx, base.dy - 25.5 * s),
        width: 17 * s,
        height: 9 * s,
      ),
      0.15,
      math.pi - 0.3,
      false,
      hornPaint,
    );

    // Massive golden-edged double-headed battle axe
    final axeEnd = Offset(
      base.dx + dir * (13 + swing * 4) * s,
      base.dy - (20 - swing * 8) * s,
    );
    canvas.drawLine(
      Offset(base.dx + dir * 4 * s, base.dy - 12 * s),
      axeEnd,
      Paint()
        ..color = a(const Color(0xFF4E342E))
        ..strokeWidth = 2.8 * s,
    );
    canvas.drawCircle(
      axeEnd,
      4.5 * s,
      Paint()..color = a(const Color(0xFFFFD54F)),
    );
    canvas.drawCircle(
      axeEnd,
      2.6 * s,
      Paint()..color = a(teamAccent),
    );
  }

  // ==================== PROJECTILES, VFX, FOG & PREVIEW ====================

  void _drawProjectiles(Canvas canvas, Size size) {
    final z = camera.zoom;
    for (final p in sim.projectiles) {
      final pos = camera.worldToScreen(p.x, p.y, size);
      // Parabolic flight arc height
      final arcH = math.sin(p.progress.clamp(0.0, 1.0) * math.pi) * 24 * z;
      final tip = Offset(pos.dx, pos.dy - arcH);

      final isFire = p.kind == ProjectileKind.fireArrow;
      canvas.drawCircle(
        tip,
        (isFire ? 3.5 : 2.3) * z,
        Paint()
          ..color = isFire ? const Color(0xFFFF6D00) : const Color(0xFFFFF8E1),
      );
      if (isFire) {
        canvas.drawCircle(
          tip,
          6.5 * z,
          Paint()..color = const Color(0x55FFAB00),
        );
      }
    }
  }

  void _drawEffects(Canvas canvas, Size size) {
    final z = camera.zoom;
    for (final fx in sim.effects) {
      final pos = camera.worldToScreen(fx.x, fx.y, size);
      final alpha = (1.0 - fx.t).clamp(0.0, 1.0);
      final baseColor = Color(fx.colorArgb).withValues(alpha: alpha);

      switch (fx.kind) {
        case VfxKind.moveRipple:
        case VfxKind.attackRipple:
        case VfxKind.gatherRipple:
        case VfxKind.buildRipple:
          final r = (8 + fx.t * 24) * z;
          canvas.drawOval(
            Rect.fromCenter(center: pos, width: r * 2, height: r),
            Paint()
              ..color = baseColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4,
          );
        case VfxKind.mythicShockwave:
          final r = (12 + fx.t * 48) * z;
          canvas.drawOval(
            Rect.fromCenter(center: pos, width: r * 2, height: r),
            Paint()
              ..color = baseColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.5 * z,
          );
        case VfxKind.hitSpark:
        case VfxKind.woodChip:
        case VfxKind.goldSpark:
          canvas.drawCircle(
            Offset(pos.dx, pos.dy - (10 + fx.t * 14) * z),
            (4.0 * (1 - fx.t * 0.5)) * z,
            Paint()..color = baseColor,
          );
        case VfxKind.floatingText:
          if (fx.text != null) {
            final tp = TextPainter(
              text: TextSpan(
                text: fx.text,
                style: TextStyle(
                  color: baseColor,
                  fontSize: (13 * z).clamp(11.0, 18.0),
                  fontWeight: FontWeight.w800,
                  shadows: const [
                    Shadow(color: Colors.black, blurRadius: 4),
                  ],
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            tp.paint(
              canvas,
              Offset(pos.dx - tp.width * 0.5, pos.dy - 24 * z - fx.t * 28 * z),
            );
          }
      }
    }
  }

  void _drawPlacementPreview(
    Canvas canvas,
    Size size,
    BuildingType type,
    (int, int) tile,
  ) {
    final spec = kBuildingSpecs[type]!;
    final valid = sim.map.canPlaceBuilding(tile.$1, tile.$2, spec.tileSize) &&
        sim.localPlayer.resources.canAfford(spec.cost);

    final top = camera.worldToScreen(tile.$1.toDouble(), tile.$2.toDouble(), size);
    final right = camera.worldToScreen(
      (tile.$1 + spec.tileSize).toDouble(),
      tile.$2.toDouble(),
      size,
    );
    final bottom = camera.worldToScreen(
      (tile.$1 + spec.tileSize).toDouble(),
      (tile.$2 + spec.tileSize).toDouble(),
      size,
    );
    final left = camera.worldToScreen(
      tile.$1.toDouble(),
      (tile.$2 + spec.tileSize).toDouble(),
      size,
    );

    final path = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(right.dx, right.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(left.dx, left.dy)
      ..close();

    canvas.drawPath(
      path,
      Paint()..color = valid ? const Color(0x664CAF50) : const Color(0x77F44336),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = valid ? const Color(0xFF69F0AE) : const Color(0xFFFF5252)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
  }

  void _drawFogOverlay(
    Canvas canvas,
    Size size,
    ({int minX, int maxX, int minY, int maxY}) bounds,
    List<int> fog,
  ) {
    final dimPaint = Paint()..color = const Color(0x6E0B101A);
    for (int ty = bounds.minY; ty <= bounds.maxY; ty++) {
      for (int tx = bounds.minX; tx <= bounds.maxX; tx++) {
        final f = fog[sim.map.index(tx, ty)];
        if (f != 1) continue;
        final top = camera.worldToScreen(tx.toDouble(), ty.toDouble(), size);
        final right = camera.worldToScreen(tx + 1.0, ty.toDouble(), size);
        final bottom = camera.worldToScreen(tx + 1.0, ty + 1.0, size);
        final left = camera.worldToScreen(tx.toDouble(), ty + 1.0, size);
        final path = Path()
          ..moveTo(top.dx, top.dy)
          ..lineTo(right.dx + 0.6, right.dy)
          ..lineTo(bottom.dx, bottom.dy + 0.6)
          ..lineTo(left.dx - 0.6, left.dy)
          ..close();
        canvas.drawPath(path, dimPaint);
      }
    }
  }

  void _drawRallyLine(Canvas canvas, Size size, BuildingEntity b) {
    final a = camera.worldToScreen(b.centerX, b.centerY, size);
    final p = camera.worldToScreen(b.rallyX, b.rallyY, size);
    canvas.drawLine(
      a,
      p,
      Paint()
        ..color = const Color(0xAAFFD54F)
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(p, 4.5, Paint()..color = const Color(0xFFFFD54F));
  }

  void _drawHealthBar(
    Canvas canvas,
    Offset center,
    double width,
    double ratio,
    Color teamColor,
  ) {
    final rect = Rect.fromCenter(center: center, width: width, height: 4.5);
    canvas.drawRect(rect, Paint()..color = const Color(0xCC111111));
    final fillColor = ratio > 0.5
        ? const Color(0xFF66BB6A)
        : (ratio > 0.25 ? const Color(0xFFFFCA28) : const Color(0xFFEF5350));
    canvas.drawRect(
      Rect.fromLTWH(rect.left + 0.6, rect.top + 0.6, (rect.width - 1.2) * ratio,
          rect.height - 1.2),
      Paint()..color = fillColor,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = teamColor.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  void _drawProgressBar(
    Canvas canvas,
    Offset center,
    double width,
    double ratio,
    Color color,
  ) {
    final rect = Rect.fromCenter(center: center, width: width, height: 4.2);
    canvas.drawRect(rect, Paint()..color = const Color(0xCC111111));
    canvas.drawRect(
      Rect.fromLTWH(rect.left + 0.6, rect.top + 0.6,
          (rect.width - 1.2) * ratio.clamp(0.0, 1.0), rect.height - 1.2),
      Paint()..color = color,
    );
  }

  static Color _adjustBrightness(Color c, double delta) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness + delta).clamp(0.05, 0.95)).toColor();
  }

  @override
  bool shouldRepaint(covariant IsoWorldPainter oldDelegate) => true;
}

class _DrawableItem {
  final double depth;
  final void Function(Canvas canvas) draw;
  _DrawableItem({required this.depth, required this.draw});
}

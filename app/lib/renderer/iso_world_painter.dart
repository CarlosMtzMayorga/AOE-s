/// High-detail textured 2.5D isometric painterly renderer inspired by Age of Empires & Age of Mythology.
/// - GPU-baked world-locked seamless textures on ALL terrain, water, cliffs, walls, and roofs
/// - True world-fixed 3D building walls & roof slopes with backface culling (doors/pillars NEVER jump when rotating!)
/// - Visible warrior/villager upgrade gear, upgraded Towers, Age visual evolution, and occluded unit hints
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/entities.dart';
import '../engine/models.dart';
import '../engine/simulation.dart';
import 'game_textures.dart';
import 'iso_camera.dart';

enum _WallDir { north, east, south, west }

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

  /// Projects the 4 world-fixed rectangle corners in clockwise world order:
  /// [0]=NW(x0,y0), [1]=NE(x1,y0), [2]=SE(x1,y1), [3]=SW(x0,y1).
  List<Offset> _worldCorners(
    double x0,
    double y0,
    double x1,
    double y1,
    Size size,
  ) {
    return [
      camera.worldToScreen(x0, y0, size),
      camera.worldToScreen(x1, y0, size),
      camera.worldToScreen(x1, y1, size),
      camera.worldToScreen(x0, y1, size),
    ];
  }

  /// Computes how strongly a world-fixed horizontal outward normal (nx, ny) faces the camera.
  /// Positive = front-facing (draw it!), Zero/Negative = back-facing (cull it!).
  double _faceFacing(double nx, double ny) {
    return camera.depthOf(24.0 + nx, 24.0 + ny) - camera.depthOf(24.0, 24.0);
  }

  /// World-fixed directional sunlight factor (Sun shines from South-West in world space).
  /// Stays fixed to world geometry as you orbit 360°!
  double _worldSunShade(_WallDir dir) => switch (dir) {
        _WallDir.south => 0.0, // warm sunlit front
        _WallDir.west => -0.06, // golden afternoon side
        _WallDir.east => -0.18, // shaded cool side
        _WallDir.north => -0.24, // deep north shade
      };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF141820),
    );

    final bounds = camera.visibleTileBounds(size);
    final fog = sim.fogForTeam(sim.localTeam);

    // 1. World-locked textured isometric terrain layer
    _drawTerrain(canvas, size, bounds, fog);

    // 2. Depth-sorted 2.5D drawables (resources, buildings, units)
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
        depth: camera.depthOf(r.x, r.y),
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
        depth: camera.depthOf(b.centerX, b.centerY) + b.tileSize * 0.2,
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
        depth: camera.depthOf(u.x, u.y) + 0.15,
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

    // 2b. Subtle X-ray halo for allied units behind tall buildings/trees
    _drawOccludedAllyHints(canvas, size, bounds);

    // 3. Projectiles
    _drawProjectiles(canvas, size);

    // 4. Visual effects
    _drawEffects(canvas, size);

    // 4b. Waiting-for-resources Planned Building Blueprints!
    _drawPlannedBlueprints(canvas, size);

    // 5. Full 2.5D translucent Green/Amber/Red Ghost Building Placement Preview
    if (placementMode != null && placementTile != null) {
      _drawPlacementPreview(canvas, size, placementMode!, placementTile!);
    }

    // 6. Fog of war shroud overlay
    _drawFogOverlay(canvas, size, bounds, fog);

    // 7. Rally point line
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

  // ==================== WORLD-LOCKED TEXTURED TERRAIN ====================

  void _drawTerrain(
    Canvas canvas,
    Size size,
    ({int minX, int maxX, int minY, int maxY}) bounds,
    List<int> fog,
  ) {
    final tex = GameTextures.instance;
    final z = camera.zoom;

    // Precompute world-locked ImageShaders once per frame (zero texture swimming!)
    final landMat = camera.terrainShaderMatrix(size, texelsPerTile: 44.0);
    final waterMat = camera.terrainShaderMatrix(
      size,
      texelsPerTile: 40.0,
      worldOffsetX: (animClock * 0.14) % 4.0,
      worldOffsetY: (animClock * 0.08) % 4.0,
    );

    final terrainPaints = <TerrainType, Paint>{};
    void regTerrain(TerrainType t, ui.Image? img, Color fallback, Float64List m) {
      final p = Paint()..style = PaintingStyle.fill;
      if (img != null) {
        p.shader = GameTextures.shaderFor(img, m);
      } else {
        p.color = fallback;
      }
      terrainPaints[t] = p;
    }

    regTerrain(TerrainType.grass, tex.grass, const Color(0xFF6B9847), landMat);
    regTerrain(
        TerrainType.grassLush, tex.grassLush, const Color(0xFF56853C), landMat);
    regTerrain(TerrainType.dirt, tex.dirt, const Color(0xFFB39463), landMat);
    regTerrain(TerrainType.sand, tex.sand, const Color(0xFFD9C086), landMat);
    regTerrain(TerrainType.shallowWater, tex.shallowWater,
        const Color(0xFF3E95B5), waterMat);
    regTerrain(TerrainType.water, tex.water, const Color(0xFF1E648F), waterMat);
    regTerrain(
        TerrainType.cliff, tex.cliffRock, const Color(0xFF6A6258), landMat);

    final shadeOverlay = Paint()..style = PaintingStyle.fill;
    final detailPaint = Paint()..style = PaintingStyle.fill;

    for (int ty = bounds.minY; ty <= bounds.maxY; ty++) {
      for (int tx = bounds.minX; tx <= bounds.maxX; tx++) {
        final idx = sim.map.index(tx, ty);
        if (fog[idx] == 0) continue;

        final terrain = sim.map.terrain[idx];
        final elev = sim.map.elevation[idx];
        final pts = _worldCorners(
          tx.toDouble(),
          ty.toDouble(),
          tx + 1.0,
          ty + 1.0,
          size,
        );

        final path = Path()
          ..moveTo(pts[0].dx, pts[0].dy)
          ..lineTo(pts[1].dx, pts[1].dy)
          ..lineTo(pts[2].dx, pts[2].dy)
          ..lineTo(pts[3].dx, pts[3].dy)
          ..close();

        final paint = terrainPaints[terrain]!;
        canvas.drawPath(path, paint);
        // Subtle 0.8px matching hairline prevents sub-pixel rotation gaps
        canvas.drawPath(
          path,
          Paint()
            ..shader = paint.shader
            ..color = paint.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8,
        );

        // Soft organic elevation lighting tint over texture
        final elevDelta = (elev - 0.5) * 0.22;
        if (elevDelta.abs() > 0.02 && terrain != TerrainType.water) {
          shadeOverlay.color = elevDelta > 0
              ? Colors.white.withValues(alpha: elevDelta.clamp(0.0, 0.12))
              : Colors.black.withValues(alpha: (-elevDelta).clamp(0.0, 0.14));
          canvas.drawPath(path, shadeOverlay);
        }

        final cx = (pts[0].dx + pts[2].dx) * 0.5;
        final cy = (pts[0].dy + pts[2].dy) * 0.5;

        if (terrain == TerrainType.water || terrain == TerrainType.shallowWater) {
          final wavePhase = math.sin(animClock * 2.4 + tx * 0.7 + ty * 0.5);
          if (wavePhase > 0.25) {
            detailPaint.color = const Color(0x66D8F8FF);
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(cx + wavePhase * 5 * z, cy),
                width: 15 * z,
                height: 3.2 * z,
              ),
              detailPaint,
            );
          }
        } else if (terrain == TerrainType.cliff) {
          final peak = Offset(cx, cy - 16 * z);
          final cliffPoly = Path()
            ..moveTo(pts[0].dx, pts[0].dy)
            ..lineTo(peak.dx, peak.dy)
            ..lineTo(pts[2].dx, pts[2].dy)
            ..lineTo(pts[3].dx, pts[3].dy)
            ..close();
          canvas.drawPath(cliffPoly, terrainPaints[TerrainType.cliff]!);
          canvas.drawPath(
            cliffPoly,
            Paint()
              ..color = const Color(0x44221C16)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2 * z,
          );
        } else {
          final decor = sim.map.tileDecor[idx];
          if (decor == 2 && z > 0.75) {
            detailPaint.color = const Color(0xCCFFE082);
            canvas.drawCircle(Offset(cx + 4 * z, cy - 1 * z), 1.6 * z, detailPaint);
            detailPaint.color = const Color(0xCCFFFFFF);
            canvas.drawCircle(Offset(cx - 3 * z, cy + 3 * z), 1.3 * z, detailPaint);
          }
        }
      }
    }
  }

  // ==================== TEXTURED RESOURCES ====================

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
    final tex = GameTextures.instance;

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
        // Textured bark trunk with highlights
        final trunkRect = Rect.fromCenter(
          center: Offset(pos.dx, pos.dy - 8 * s),
          width: 6.8 * s,
          height: 18 * s,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(trunkRect, Radius.circular(2 * s)),
          Paint()..color = const Color(0xFF5D3E26),
        );
        canvas.drawLine(
          Offset(pos.dx - 1.5 * s, pos.dy - 16 * s),
          Offset(pos.dx - 1.5 * s, pos.dy),
          Paint()
            ..color = const Color(0xFF7D583B)
            ..strokeWidth = 1.4 * s,
        );

        final darkLeaf = r.variant == 0
            ? const Color(0xFF1F4B23)
            : const Color(0xFF285826);
        final midLeaf = r.variant == 0
            ? const Color(0xFF347330)
            : const Color(0xFF428434);
        final sunLeaf = const Color(0xFF6FAA46);

        if (r.variant == 2) {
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
          // Dappled sunlit needle highlights
          canvas.drawCircle(
              Offset(pos.dx - 2 * s, pos.dy - 33 * s), 3.2 * s, Paint()..color = sunLeaf);
        } else {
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
          // Leafy texture clusters
          for (final off in const [
            [-6.0, -29.0, 5.5],
            [-1.0, -34.0, 5.0],
            [4.0, -27.0, 4.2],
            [-7.0, -21.0, 4.5],
          ]) {
            canvas.drawCircle(
              Offset(pos.dx + off[0] * s, pos.dy + off[1] * s),
              off[2] * s,
              Paint()..color = sunLeaf.withValues(alpha: 0.72),
            );
          }
        }

      case ResourceType.food:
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
        final rock = Path()
          ..moveTo(pos.dx - 15 * s, pos.dy + 2 * s)
          ..lineTo(pos.dx - 10 * s, pos.dy - 14 * s)
          ..lineTo(pos.dx + 2 * s, pos.dy - 19 * s)
          ..lineTo(pos.dx + 14 * s, pos.dy - 9 * s)
          ..lineTo(pos.dx + 15 * s, pos.dy + 3 * s)
          ..lineTo(pos.dx, pos.dy + 7 * s)
          ..close();
        final rockPaint = Paint();
        if (tex.cliffRock != null) {
          rockPaint.shader = GameTextures.shaderFor(
            tex.cliffRock!,
            Float64List.fromList([
              0.5 * s, 0, 0, 0,
              0, 0.5 * s, 0, 0,
              0, 0, 1, 0,
              pos.dx, pos.dy, 0, 1,
            ]),
          );
        } else {
          rockPaint.color = const Color(0xFF7B6E5B);
        }
        canvas.drawPath(rock, rockPaint);

        final rightFacet = Path()
          ..moveTo(pos.dx + 2 * s, pos.dy - 19 * s)
          ..lineTo(pos.dx + 14 * s, pos.dy - 9 * s)
          ..lineTo(pos.dx + 15 * s, pos.dy + 3 * s)
          ..lineTo(pos.dx, pos.dy + 7 * s)
          ..close();
        canvas.drawPath(rightFacet, Paint()..color = const Color(0x55221B12));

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

  // ==================== WORLD-FIXED TEXTURED 3D BUILDINGS ====================

  void _drawBuilding(
    Canvas canvas,
    Size size,
    BuildingEntity b, {
    required bool selected,
    required bool dimmed,
  }) {
    final owner = sim.players[b.playerId]!;
    final palette =
        kPlayerColors[owner.config.colorIndex % kPlayerColors.length];
    final teamColor = Color(palette.primaryArgb);
    final teamAccent = Color(palette.accentArgb);
    final tex = GameTextures.instance;
    final z = camera.zoom;

    // 4 WORLD-FIXED corners in clockwise order: [0]=NW, [1]=NE, [2]=SE, [3]=SW
    final c = _worldCorners(
      b.tileX.toDouble(),
      b.tileY.toDouble(),
      (b.tileX + b.tileSize).toDouble(),
      (b.tileY + b.tileSize).toDouble(),
      size,
    );
    final center = Offset(
      (c[0].dx + c[1].dx + c[2].dx + c[3].dx) * 0.25,
      (c[0].dy + c[1].dy + c[2].dy + c[3].dy) * 0.25,
    );

    final basePath = Path()
      ..moveTo(c[0].dx, c[0].dy)
      ..lineTo(c[1].dx, c[1].dy)
      ..lineTo(c[2].dx, c[2].dy)
      ..lineTo(c[3].dx, c[3].dy)
      ..close();

    // Ground courtyard stone pad with stone texture!
    canvas.drawPath(
      basePath.shift(Offset(4 * z, 4 * z)),
      Paint()..color = const Color(0x550E110C),
    );
    final padPaint = Paint();
    if (tex.stoneWall != null) {
      padPaint.shader = GameTextures.shaderFor(
        tex.stoneWall!,
        camera.terrainShaderMatrix(size, texelsPerTile: 36.0),
      );
    } else {
      padPaint.color = const Color(0xFF9C8B6E);
    }
    canvas.drawPath(basePath, padPaint);
    canvas.drawPath(basePath, Paint()..color = const Color(0x333A2E1E));
    canvas.drawPath(
      basePath,
      Paint()
        ..color = selected ? const Color(0xFF69F0AE) : const Color(0x774A3E2D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2.8 : 1.1,
    );

    final hFactor = b.isComplete ? 1.0 : (0.25 + 0.75 * b.buildProgress);
    final towerLv = b.type == BuildingType.tower ? owner.towerLevel : 0;
    final wallH = _buildingWallHeight(b.type, towerLevel: towerLv) * z * hFactor;

    final inset = b.type == BuildingType.wall ? 0.08 : 0.14;
    Offset lerpPt(Offset a, Offset target, double t) =>
        Offset(a.dx + (target.dx - a.dx) * t, a.dy + (target.dy - a.dy) * t);

    // World-fixed inset base corners: [0]=NW, [1]=NE, [2]=SE, [3]=SW
    final ic = [
      lerpPt(c[0], center, inset),
      lerpPt(c[1], center, inset),
      lerpPt(c[2], center, inset),
      lerpPt(c[3], center, inset),
    ];
    final rc = ic.map((p) => Offset(p.dx, p.dy - wallH)).toList();
    final roofCenter = Offset(center.dx, center.dy - wallH);

    // Choose building wall texture evolving across Ages I (Arcaica) -> II (Clásica) -> III (Mítica)!
    final ui.Image? wallTex = switch (b.type) {
      BuildingType.townCenter =>
        owner.age == AgeLevel.archaic ? tex.stoneWall : tex.marbleWall,
      BuildingType.tower => (towerLv >= 2 || owner.age == AgeLevel.mythic)
          ? tex.marbleWall
          : tex.stoneWall,
      BuildingType.wall =>
        owner.age == AgeLevel.mythic ? tex.marbleWall : tex.stoneWall,
      BuildingType.barracks =>
        owner.age == AgeLevel.mythic ? tex.marbleWall : tex.stoneWall,
      BuildingType.house ||
      BuildingType.archeryRange ||
      BuildingType.blacksmith =>
        owner.age == AgeLevel.mythic
            ? tex.marbleWall
            : (owner.age == AgeLevel.classical
                ? tex.stoneWall
                : tex.plasterTimber),
    };
    final fallbackWallColor = switch (b.type) {
      BuildingType.townCenter => const Color(0xFFEDE6D8),
      BuildingType.tower || BuildingType.wall => const Color(0xFFB5AA98),
      BuildingType.barracks => const Color(0xFFC8B9A0),
      _ => const Color(0xFFDFCFB2),
    };

    // Define the 4 WORLD-FIXED walls:
    // North: NW(0)->NE(1), normal (0,-1)
    // East:  NE(1)->SE(2), normal (+1,0)
    // South: SE(2)->SW(3), normal (0,+1)  <-- PERMANENT FRONT FACADE (door, pillars, shield, furnace)!
    // West:  SW(3)->NW(0), normal (-1,0)
    final wallDefs = [
      (dir: _WallDir.north, a: ic[0], b: ic[1], nx: 0.0, ny: -1.0),
      (dir: _WallDir.east, a: ic[1], b: ic[2], nx: 1.0, ny: 0.0),
      (dir: _WallDir.south, a: ic[2], b: ic[3], nx: 0.0, ny: 1.0),
      (dir: _WallDir.west, a: ic[3], b: ic[0], nx: -1.0, ny: 0.0),
    ];

    // True backface culling: ONLY draw walls whose world outward normal faces the camera!
    for (final w in wallDefs) {
      if (_faceFacing(w.nx, w.ny) <= 0.001) continue;

      final wallPath = Path()
        ..moveTo(w.a.dx, w.a.dy)
        ..lineTo(w.b.dx, w.b.dy)
        ..lineTo(w.b.dx, w.b.dy - wallH)
        ..lineTo(w.a.dx, w.a.dy - wallH)
        ..close();

      final wp = Paint();
      if (wallTex != null) {
        wp.shader = GameTextures.shaderFor(
          wallTex,
          IsoCamera.wallShaderMatrix(
            pA: w.a,
            pB: w.b,
            wallH: wallH,
            zoom: z,
            tileSpan: b.tileSize.toDouble(),
          ),
        );
      } else {
        wp.color = fallbackWallColor;
      }
      canvas.drawPath(wallPath, wp);

      // Fixed world directional sun lighting veil
      final shade = _worldSunShade(w.dir);
      if (shade < 0) {
        canvas.drawPath(
          wallPath,
          Paint()..color = Colors.black.withValues(alpha: (-shade).clamp(0.0, 0.35)),
        );
      }

      // Crisp architectural mortar/corner trim
      canvas.drawPath(
        wallPath,
        Paint()
          ..color = const Color(0x663B2E22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 * z,
      );

      // World-locked architectural facade details (NEVER jump walls when camera rotates!)
      _drawWallFacadeDetails(
        canvas,
        b,
        owner,
        w.dir,
        w.a,
        w.b,
        wallH,
        z,
        teamColor,
      );
    }

    // ==================== WORLD-FIXED TEXTURED 3D ROOFS ====================
    if (b.type == BuildingType.wall) {
      final topCap = Path()
        ..moveTo(rc[0].dx, rc[0].dy)
        ..lineTo(rc[1].dx, rc[1].dy)
        ..lineTo(rc[2].dx, rc[2].dy)
        ..lineTo(rc[3].dx, rc[3].dy)
        ..close();
      final capPaint = Paint();
      final wallCapTex =
          owner.age == AgeLevel.mythic ? tex.marbleWall : tex.stoneWall;
      if (wallCapTex != null) {
        capPaint.shader = GameTextures.shaderFor(
          wallCapTex,
          camera.terrainShaderMatrix(size, texelsPerTile: 36.0),
        );
      } else {
        capPaint.color = const Color(0xFFCFC4B2);
      }
      canvas.drawPath(topCap, capPaint);
      // Age visual upgrade on Wall battlements: Timber -> Team Stone -> Gilded Imperial Gold!
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(roofCenter.dx, roofCenter.dy - 3 * z),
          width: (owner.age.index >= AgeLevel.classical.index ? 12 : 9) * z,
          height: 5 * z,
        ),
        Paint()
          ..color = owner.age == AgeLevel.mythic
              ? const Color(0xFFD4A017)
              : (owner.age == AgeLevel.classical
                  ? teamColor
                  : const Color(0xFF795548)),
      );
      if (owner.age == AgeLevel.mythic) {
        canvas.drawCircle(
          Offset(roofCenter.dx, roofCenter.dy - 6 * z),
          2.6 * z,
          Paint()..color = const Color(0xFFFFF59D),
        );
      }
      final connPaint = Paint()
        ..color = owner.age == AgeLevel.mythic
            ? const Color(0xFFE5DAC4)
            : const Color(0xFFA99D8A)
        ..strokeWidth = (owner.age.index >= AgeLevel.classical.index ? 9 : 7.5) * z
        ..strokeCap = StrokeCap.round;
      for (final dir in const [
        [1, 0],
        [-1, 0],
        [0, 1],
        [0, -1],
      ]) {
        if (sim.hasWallAt(b.playerId, b.tileX + dir[0], b.tileY + dir[1])) {
          final nPos = camera.worldToScreen(
            b.tileX + dir[0] + 0.5,
            b.tileY + dir[1] + 0.5,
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
    } else {
      final roofH = _buildingRoofHeight(b.type, towerLevel: towerLv) * z * hFactor;
      final apex = Offset(roofCenter.dx, roofCenter.dy - roofH);
      // Age III transforms Town Center, Barracks & Mythic Tower roofs into gleaming Gilded Gold!
      final isGoldRoof =
          (owner.age == AgeLevel.mythic &&
              (b.type == BuildingType.townCenter ||
                  b.type == BuildingType.barracks ||
                  b.type == BuildingType.house)) ||
              (b.type == BuildingType.tower && towerLv >= 2);
      final ui.Image? roofTex = isGoldRoof ? tex.goldRoof : tex.terracottaRoof;
      final roofTint = switch (b.type) {
        BuildingType.townCenter => const Color(0x00000000),
        BuildingType.tower =>
          isGoldRoof ? const Color(0x00000000) : teamColor.withValues(alpha: 0.55),
        BuildingType.barracks => isGoldRoof
            ? const Color(0x227D3C2C)
            : (owner.age == AgeLevel.classical
                ? const Color(0x22992218)
                : const Color(0x444A1810)),
        BuildingType.archeryRange => owner.age == AgeLevel.mythic
            ? const Color(0x33D4A017)
            : const Color(0x55C8A040),
        BuildingType.blacksmith => owner.age == AgeLevel.mythic
            ? const Color(0x448A6218)
            : const Color(0x883A332E),
        _ => const Color(0x00000000),
      };

      // Draw all 4 world-fixed roof slopes sorted back-to-front so pyramid looks genuinely 3D at ANY 360° angle!
      final slopes = [
        (dir: _WallDir.north, a: rc[0], b: rc[1], facing: _faceFacing(0, -1)),
        (dir: _WallDir.east, a: rc[1], b: rc[2], facing: _faceFacing(1, 0)),
        (dir: _WallDir.south, a: rc[2], b: rc[3], facing: _faceFacing(0, 1)),
        (dir: _WallDir.west, a: rc[3], b: rc[0], facing: _faceFacing(-1, 0)),
      ]..sort((x, y) => x.facing.compareTo(y.facing));

      for (final sl in slopes) {
        final slopePath = Path()
          ..moveTo(sl.a.dx, sl.a.dy)
          ..lineTo(sl.b.dx, sl.b.dy)
          ..lineTo(apex.dx, apex.dy)
          ..close();

        final rp = Paint();
        if (roofTex != null) {
          rp.shader = GameTextures.shaderFor(
            roofTex,
            IsoCamera.wallShaderMatrix(
              pA: sl.a,
              pB: sl.b,
              wallH: roofH,
              zoom: z,
              tileSpan: b.tileSize.toDouble(),
            ),
          );
        } else {
          rp.color = isGoldRoof
              ? const Color(0xFFD49A2A)
              : const Color(0xFFB84A32);
        }
        canvas.drawPath(slopePath, rp);
        if (roofTint.a > 0) {
          canvas.drawPath(slopePath, Paint()..color = roofTint);
        }
        final shade = _worldSunShade(sl.dir);
        if (shade < 0) {
          canvas.drawPath(
            slopePath,
            Paint()..color = Colors.black.withValues(alpha: (-shade).clamp(0.0, 0.35)),
          );
        }
        // Roof ridge line
        canvas.drawLine(
          sl.a,
          apex,
          Paint()
            ..color = const Color(0x552E180D)
            ..strokeWidth = 1.0 * z,
        );
      }

      // Roof crown ornaments (fixed at world center/apex)
      if (b.type == BuildingType.townCenter) {
        final isMythic = owner.age == AgeLevel.mythic;
        canvas.drawCircle(
          Offset(apex.dx, apex.dy - 2 * z),
          (isMythic ? 12.5 : 9.5) * z * hFactor,
          Paint()
            ..color = isMythic ? const Color(0xFFFFD54F) : const Color(0xFFE0B04B),
        );
        canvas.drawCircle(
          Offset(apex.dx - 3 * z, apex.dy - 5 * z),
          4.5 * z * hFactor,
          Paint()..color = const Color(0xFFFFF8C5),
        );
        _drawBanner(canvas, Offset(apex.dx, apex.dy - 11 * z), z, teamColor, teamAccent);
      } else if (b.type == BuildingType.tower) {
        if (towerLv >= 2) {
          _drawFlameBrazier(canvas, Offset(apex.dx, apex.dy - 4 * z), z * 1.2, b.id);
        } else {
          _drawBanner(canvas, apex, z, teamColor, teamAccent);
        }
      } else if (b.type == BuildingType.blacksmith) {
        // World-fixed stone chimney anchored to NE corner!
        final chimPos = Offset(rc[1].dx, rc[1].dy - 10 * z);
        canvas.drawRect(
          Rect.fromCenter(center: chimPos, width: 7 * z, height: 14 * z),
          Paint()..color = const Color(0xFF4A423D),
        );
        if (b.isComplete) {
          final puffT = (animClock * 0.6 + b.id * 0.3) % 1.0;
          canvas.drawCircle(
            Offset(chimPos.dx + puffT * 8 * z, chimPos.dy - 10 * z - puffT * 18 * z),
            (4 + puffT * 5) * z,
            Paint()..color = Color.fromARGB(((1 - puffT) * 110).round(), 210, 205, 195),
          );
        }
      } else if (b.type == BuildingType.barracks ||
          b.type == BuildingType.archeryRange) {
        _drawBanner(canvas, apex, z, teamColor, teamAccent);
      }
    }

    // Construction scaffolding
    if (!b.isComplete) {
      final scafPaint = Paint()
        ..color = const Color(0xFF795548)
        ..strokeWidth = 2.0 * z;
      for (final corner in ic) {
        canvas.drawLine(corner, Offset(corner.dx, corner.dy - 24 * z), scafPaint);
      }
      _drawProgressBar(
        canvas,
        Offset(center.dx, center.dy - wallH - 22 * z),
        36 * z,
        b.buildProgress,
        const Color(0xFF40C4FF),
      );
    }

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

  /// Draws architectural details strictly locked to each building's TRUE WORLD WALL!
  /// South = permanent front entrance; East = right side; North = back; West = left side.
  void _drawWallFacadeDetails(
    Canvas canvas,
    BuildingEntity b,
    PlayerRuntimeState owner,
    _WallDir dir,
    Offset a,
    Offset bPt,
    double wallH,
    double z,
    Color teamColor,
  ) {
    Offset along(double t, double heightFrac) => Offset(
          a.dx + (bPt.dx - a.dx) * t,
          a.dy + (bPt.dy - a.dy) * t - wallH * heightFrac,
        );

    final faceWidth = (bPt - a).distance;
    if (faceWidth < 6 * z) return; // Skip tiny edge-on foreshortened faces

    // Global Age II & III architectural moldings visible on ALL buildings!
    if (owner.age.index >= AgeLevel.classical.index &&
        b.type != BuildingType.wall) {
      canvas.drawLine(
        along(0.0, 0.94),
        along(1.0, 0.94),
        Paint()
          ..color = owner.age == AgeLevel.mythic
              ? const Color(0xFFFFD54F)
              : const Color(0xFFD7C8AA)
          ..strokeWidth = (owner.age == AgeLevel.mythic ? 2.6 : 1.8) * z,
      );
      if (owner.age == AgeLevel.mythic) {
        // Golden corner pilasters on every Mythic Age structure!
        final pil = Paint()
          ..color = const Color(0xFFD4A017)
          ..strokeWidth = 2.2 * z;
        canvas.drawLine(along(0.04, 0.0), along(0.04, 0.94), pil);
        canvas.drawLine(along(0.96, 0.0), along(0.96, 0.94), pil);
      }
    }

    if (b.type == BuildingType.townCenter) {
      final isClassical = owner.age.index >= AgeLevel.classical.index;
      final isMythic = owner.age == AgeLevel.mythic;

      if (dir == _WallDir.south) {
        // PERMANENT FRONT ENTRANCE: grand arched palace doorway + marble pillars + Mythic braziers!
        if (isClassical) {
          final pillarPaint = Paint()
            ..color = isMythic ? const Color(0xFFFFF8E1) : const Color(0xFFFAF6EE)
            ..strokeWidth = 3.2 * z;
          for (final t in const [0.22, 0.78]) {
            canvas.drawLine(along(t, 0.0), along(t, 0.92), pillarPaint);
          }
        }
        final doorPos = along(0.5, 0.24);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromCenter(
              center: doorPos,
              width: math.min(faceWidth * 0.28, 12 * z),
              height: wallH * 0.44,
            ),
            topLeft: Radius.circular(6 * z),
            topRight: Radius.circular(6 * z),
          ),
          Paint()..color = const Color(0xFF3E2723),
        );
        if (isMythic) {
          _drawFlameBrazier(canvas, along(0.16, 0.12), z, b.id);
          _drawFlameBrazier(canvas, along(0.84, 0.12), z, b.id + 5);
        }
      } else {
        // Side & back walls: arched stone palace windows (so back looks clearly distinct from front!)
        for (final t in const [0.32, 0.68]) {
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromCenter(
                center: along(t, 0.56),
                width: math.min(faceWidth * 0.14, 6 * z),
                height: wallH * 0.26,
              ),
              topLeft: Radius.circular(3 * z),
              topRight: Radius.circular(3 * z),
            ),
            Paint()..color = const Color(0xFF3E2F24),
          );
        }
      }
    } else if (b.type == BuildingType.house) {
      if (dir == _WallDir.south) {
        // Fixed front door + team-colored awning stripe
        canvas.drawLine(
          along(0.05, 0.78),
          along(0.95, 0.78),
          Paint()
            ..color = teamColor
            ..strokeWidth = 3.2 * z,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromCenter(
              center: along(0.5, 0.25),
              width: math.min(faceWidth * 0.26, 8 * z),
              height: wallH * 0.48,
            ),
            topLeft: Radius.circular(4 * z),
            topRight: Radius.circular(4 * z),
          ),
          Paint()..color = const Color(0xFF4E342E),
        );
      } else {
        // Side/back wooden shuttered window
        canvas.drawRect(
          Rect.fromCenter(
            center: along(0.5, 0.55),
            width: math.min(faceWidth * 0.2, 6 * z),
            height: 6 * z,
          ),
          Paint()..color = const Color(0xFF4E342E),
        );
      }
    } else if (b.type == BuildingType.barracks) {
      if (dir == _WallDir.south) {
        if (owner.age.index >= AgeLevel.classical.index) {
          // Classical/Mythic marble columns flanking Barracks gate!
          final colPaint = Paint()
            ..color = owner.age == AgeLevel.mythic
                ? const Color(0xFFFFF8E1)
                : const Color(0xFFECE6DA)
            ..strokeWidth = 2.6 * z;
          canvas.drawLine(along(0.24, 0.0), along(0.24, 0.9), colPaint);
          canvas.drawLine(along(0.76, 0.0), along(0.76, 0.9), colPaint);
        }
        canvas.drawRect(
          Rect.fromCenter(
            center: along(0.5, 0.24),
            width: math.min(faceWidth * 0.3, 12 * z),
            height: wallH * 0.45,
          ),
          Paint()..color = const Color(0xFF3B2418),
        );
        final shieldPos = along(0.5, 0.68);
        canvas.drawCircle(
          shieldPos,
          (owner.age == AgeLevel.mythic ? 7.4 : 6.2) * z,
          Paint()..color = const Color(0xFFFFD54F),
        );
        canvas.drawCircle(shieldPos, 4.2 * z, Paint()..color = teamColor);
        if (owner.age == AgeLevel.mythic) {
          _drawFlameBrazier(canvas, along(0.16, 0.14), z * 0.9, b.id);
          _drawFlameBrazier(canvas, along(0.84, 0.14), z * 0.9, b.id + 7);
        }
      } else {
        canvas.drawRect(
          Rect.fromCenter(
            center: along(0.5, 0.56),
            width: 3 * z,
            height: 9 * z,
          ),
          Paint()..color = const Color(0xFF231F1C),
        );
      }
    } else if (b.type == BuildingType.archeryRange) {
      if (dir == _WallDir.south) {
        // Fixed front pavilion opening
        canvas.drawRect(
          Rect.fromCenter(
            center: along(0.5, 0.26),
            width: math.min(faceWidth * 0.4, 14 * z),
            height: wallH * 0.5,
          ),
          Paint()..color = const Color(0xFF3E291A),
        );
      } else if (dir == _WallDir.east) {
        // Fixed painted bullseye archery target on East side wall!
        final targetPos = along(0.5, 0.48);
        canvas.drawCircle(targetPos, 6 * z, Paint()..color = const Color(0xFFF5EFE0));
        canvas.drawCircle(targetPos, 4 * z, Paint()..color = const Color(0xFFC62828));
        canvas.drawCircle(targetPos, 1.8 * z, Paint()..color = const Color(0xFFFFD54F));
      }
    } else if (b.type == BuildingType.blacksmith) {
      if (dir == _WallDir.south) {
        // Fixed glowing orange forge hearth on South front wall!
        final glow = 0.7 + 0.3 * math.sin(animClock * 6.0 + b.id);
        canvas.drawCircle(
          along(0.5, 0.34),
          5.5 * z,
          Paint()
            ..color = Color.lerp(
              const Color(0xFFE65100),
              const Color(0xFFFFD54F),
              glow,
            )!,
        );
      }
    } else if (b.type == BuildingType.tower) {
      final towerLv = owner.towerLevel;
      if (towerLv >= 1) {
        // Golden battlement cornice on all visible faces
        canvas.drawLine(
          along(0.0, 0.96),
          along(1.0, 0.96),
          Paint()
            ..color = const Color(0xFFD4A017)
            ..strokeWidth = 3.0 * z,
        );
      }
      // Arrow slit centered on every tower face
      canvas.drawRect(
        Rect.fromCenter(
          center: along(0.5, 0.58),
          width: 3 * z,
          height: 10 * z,
        ),
        Paint()..color = const Color(0xFF231F1C),
      );
      if (dir == _WallDir.south) {
        // Fixed small guard door at base of South face only
        canvas.drawRect(
          Rect.fromCenter(
            center: along(0.5, 0.14),
            width: 5.5 * z,
            height: 9 * z,
          ),
          Paint()..color = const Color(0xFF3E2723),
        );
      }
    }
  }

  void _drawFlameBrazier(Canvas canvas, Offset pos, double z, int seed) {
    final flicker = 0.8 + 0.25 * math.sin(animClock * 9.0 + seed);
    canvas.drawCircle(
      pos,
      7.5 * z * flicker,
      Paint()..color = const Color(0x55FF9800),
    );
    canvas.drawCircle(
      Offset(pos.dx, pos.dy - 2 * z),
      4.2 * z * flicker,
      Paint()..color = const Color(0xFFFF6D00),
    );
    canvas.drawCircle(
      Offset(pos.dx, pos.dy - 3 * z),
      2.2 * z * flicker,
      Paint()..color = const Color(0xFFFFF59D),
    );
  }

  static double _buildingWallHeight(BuildingType type, {int towerLevel = 0}) =>
      switch (type) {
        BuildingType.townCenter => 42.0,
        BuildingType.tower => 54.0 + towerLevel * 14.0,
        BuildingType.barracks => 34.0,
        BuildingType.archeryRange => 28.0,
        BuildingType.blacksmith => 26.0,
        BuildingType.house => 24.0,
        BuildingType.wall => 22.0,
      };

  static double _buildingRoofHeight(BuildingType type, {int towerLevel = 0}) =>
      switch (type) {
        BuildingType.townCenter => 24.0,
        BuildingType.tower => towerLevel >= 2 ? 28.0 : 24.0,
        BuildingType.barracks => 16.0,
        BuildingType.wall => 0.0,
        _ => 14.0,
      };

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

  // ==================== OCCLUDED ALLIED UNIT HINTS ====================

  void _drawOccludedAllyHints(
    Canvas canvas,
    Size size,
    ({int minX, int maxX, int minY, int maxY}) bounds,
  ) {
    final localId = sim.config.localPlayerId;
    final z = camera.zoom;
    for (final u in sim.units) {
      if (u.playerId != localId || !u.isAlive) continue;
      if (u.x < bounds.minX - 1 ||
          u.x > bounds.maxX + 1 ||
          u.y < bounds.minY - 1 ||
          u.y > bounds.maxY + 1) {
        continue;
      }
      final uDepth = camera.depthOf(u.x, u.y);
      final uScreen = camera.worldToScreen(u.x, u.y, size);
      bool occluded = false;

      for (final b in sim.buildings) {
        if (!b.isAlive) continue;
        final bDepth = camera.depthOf(b.centerX, b.centerY) + b.tileSize * 0.2;
        if (bDepth <= uDepth) continue;
        final bScreen = camera.worldToScreen(b.centerX, b.centerY, size);
        final rad = (b.tileSize * 20 + 18) * z;
        final bOwner = sim.players[b.playerId];
        final wallH = _buildingWallHeight(
          b.type,
          towerLevel: b.type == BuildingType.tower ? (bOwner?.towerLevel ?? 0) : 0,
        );
        if ((uScreen.dx - bScreen.dx).abs() < rad &&
            uScreen.dy <= bScreen.dy + 8 * z &&
            uScreen.dy >= bScreen.dy - (wallH + 28) * z) {
          occluded = true;
          break;
        }
      }

      if (!occluded) {
        for (final r in sim.resources) {
          if (r.isDepleted || r.type != ResourceType.wood) continue;
          final rDepth = camera.depthOf(r.x, r.y);
          if (rDepth <= uDepth) continue;
          final rScreen = camera.worldToScreen(r.x, r.y, size);
          if ((uScreen.dx - rScreen.dx).abs() < 16 * z &&
              uScreen.dy <= rScreen.dy + 4 * z &&
              uScreen.dy >= rScreen.dy - 36 * z) {
            occluded = true;
            break;
          }
        }
      }

      if (occluded) {
        final selected = selectedUnitIds.contains(u.id);
        final haloColor =
            selected ? const Color(0xDD69F0AE) : const Color(0xBBFFD54F);
        canvas.drawCircle(
          Offset(uScreen.dx, uScreen.dy - 12 * z),
          9 * z,
          Paint()
            ..color = haloColor.withValues(alpha: 0.28)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          Offset(uScreen.dx, uScreen.dy - 12 * z),
          9 * z,
          Paint()
            ..color = haloColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }
    }
  }

  // ==================== UNITS (VISIBLE UPGRADE GEAR & AGE ARMOR) ====================

  void _drawUnit(
    Canvas canvas,
    Size size,
    UnitEntity u, {
    required bool selected,
  }) {
    final pos = camera.worldToScreen(u.x, u.y, size);
    final z = camera.zoom;
    final owner = sim.players[u.playerId]!;
    final palette =
        kPlayerColors[owner.config.colorIndex % kPlayerColors.length];
    final teamColor =
        u.hitFlashTimer > 0 ? const Color(0xFFFFFFFF) : Color(palette.primaryArgb);
    final teamAccent = Color(palette.accentArgb);

    final isMythic = u.type == UnitType.mythic;
    final isCav = u.type == UnitType.cavalry;
    final scale = isMythic ? 1.38 * z : (isCav ? 1.15 * z : 1.0 * z);

    double alpha = 1.0;
    double fallOffset = 0.0;
    if (u.animState == UnitAnimState.dying) {
      alpha = (u.deathTimer / 0.6).clamp(0.0, 1.0);
      fallOffset = (1.0 - alpha) * 8 * z;
    }

    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(pos.dx, pos.dy + 2 * z),
        width: (isCav ? 24 : 18) * scale,
        height: 9 * scale,
      ),
      Paint()..color = Color.fromARGB((95 * alpha).round(), 12, 14, 10),
    );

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

    final walkBob = u.animState == UnitAnimState.move
        ? (math.sin(u.animTime * 12.0).abs() * -3.5 * scale)
        : 0.0;
    final actionSwing = (u.animState == UnitAnimState.attack ||
            u.animState == UnitAnimState.gather ||
            u.animState == UnitAnimState.build)
        ? math.sin(u.animTime * 11.0)
        : 0.0;

    // Project unit's world facing vector into current camera view so units face the right way as you orbit!
    final f0 = camera.worldToScreen(u.x, u.y, size);
    final f1 = camera.worldToScreen(u.x + u.facingX, u.y + u.facingY, size);
    final dir = (f1.dx - f0.dx) >= 0 ? 1.0 : -1.0;

    final bodyBase = Offset(pos.dx, pos.dy + walkBob + fallOffset);

    if (isCav) {
      _drawCavalryUnit(
          canvas, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha, owner);
    } else if (isMythic) {
      _drawMinotaurUnit(
          canvas, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha, owner);
    } else {
      _drawHumanoidUnit(
          canvas, u, bodyBase, scale, dir, teamColor, teamAccent, actionSwing, alpha, owner);
    }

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
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);
    final hasTools = owner.completedUpgrades.contains(UpgradeType.gatheringTools);
    final hasFire = owner.completedUpgrades.contains(UpgradeType.fireArrows);

    final legSpread = u.animState == UnitAnimState.move
        ? math.sin(u.animTime * 12.0) * 3.0 * s
        : 0.0;
    final legPaint = Paint()
      ..color = a(hasShields ? const Color(0xFF78909C) : const Color(0xFF4E342E))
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
    if (hasShields && u.type != UnitType.villager) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(base.dx, base.dy - 13 * s),
            width: 11.2 * s,
            height: 4.5 * s,
          ),
          Radius.circular(2 * s),
        ),
        Paint()..color = a(const Color(0xFFCFD8DC)),
      );
    }

    canvas.drawCircle(
      Offset(base.dx, base.dy - 19 * s),
      4.2 * s,
      Paint()..color = a(const Color(0xFFEBC09C)),
    );

    if (u.type == UnitType.villager) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 21.5 * s),
          width: 11 * s,
          height: 4 * s,
        ),
        Paint()
          ..color = a(hasTools ? const Color(0xFFFFD54F) : const Color(0xFFD7B377)),
      );
      final toolEnd = Offset(
        base.dx + dir * (9 + swing * 3) * s,
        base.dy - (16 - swing * 5) * s,
      );
      canvas.drawLine(
        Offset(base.dx + dir * 3 * s, base.dy - 12 * s),
        toolEnd,
        Paint()
          ..color = a(const Color(0xFF6D4C41))
          ..strokeWidth = 2.0 * s,
      );
      if (hasTools) {
        canvas.drawCircle(toolEnd, 3.0 * s, Paint()..color = a(const Color(0xFFFFE082)));
      }
      if (u.carryingAmount > 0 && u.carryingType != null) {
        final bundleColor = switch (u.carryingType!) {
          ResourceType.wood => const Color(0xFF795548),
          ResourceType.food => const Color(0xFFE53935),
          ResourceType.gold => const Color(0xFFFFD54F),
        };
        canvas.drawCircle(
          Offset(base.dx - dir * 5 * s, base.dy - 14 * s),
          (hasTools ? 4.6 : 3.8) * s,
          Paint()..color = a(bundleColor),
        );
      }
    } else if (u.type == UnitType.infantry) {
      final helmColor = switch (owner.age) {
        AgeLevel.archaic => const Color(0xFFC59632),
        AgeLevel.classical => const Color(0xFFE0E6EC),
        AgeLevel.mythic => const Color(0xFFFFD54F),
      };
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 19.5 * s),
          width: 9.8 * s,
          height: 9.2 * s,
        ),
        math.pi,
        math.pi,
        true,
        Paint()..color = a(helmColor),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(base.dx - dir * 1 * s, base.dy - 24.8 * s),
          width: (owner.age == AgeLevel.mythic ? 9.5 : 7.0) * s,
          height: (owner.age == AgeLevel.mythic ? 4.8 : 3.5) * s,
        ),
        Paint()
          ..color = a(owner.age == AgeLevel.mythic
              ? const Color(0xFFFFD54F)
              : teamAccent),
      );
      final shieldR = hasShields ? 6.6 * s : 5.2 * s;
      canvas.drawCircle(
        Offset(base.dx - dir * 5.2 * s, base.dy - 11.5 * s),
        shieldR,
        Paint()
          ..color = a(hasShields
              ? const Color(0xFFFFD54F)
              : const Color(0xFFC59632)),
      );
      canvas.drawCircle(
        Offset(base.dx - dir * 5.2 * s, base.dy - 11.5 * s),
        shieldR * 0.64,
        Paint()..color = a(teamColor),
      );
      if (hasShields) {
        canvas.drawCircle(
          Offset(base.dx - dir * 5.2 * s, base.dy - 11.5 * s),
          1.8 * s,
          Paint()..color = a(const Color(0xFFFFF8E1)),
        );
      }
      final thrust = swing * 4.5 * s;
      final spearEnd = Offset(base.dx + dir * (13 * s + thrust), base.dy - 17 * s);
      canvas.drawLine(
        Offset(base.dx + dir * 2 * s, base.dy - 11 * s),
        spearEnd,
        Paint()
          ..color = a(hasForging
              ? const Color(0xFFFFD54F)
              : const Color(0xFFE0E0E0))
          ..strokeWidth = (hasForging ? 2.6 : 2.0) * s,
      );
      if (hasForging) {
        canvas.drawCircle(
          spearEnd,
          2.6 * s,
          Paint()..color = a(const Color(0xFFFFF59D)),
        );
      }
    } else if (u.type == UnitType.archer) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(base.dx, base.dy - 19.5 * s),
          width: 9.5 * s,
          height: 9.5 * s,
        ),
        math.pi * 0.9,
        math.pi * 1.2,
        true,
        Paint()
          ..color = a(owner.age == AgeLevel.mythic
              ? const Color(0xFFD4A017)
              : _adjustBrightness(teamColor, -0.15)),
      );
      if (hasShields) {
        canvas.drawCircle(
          Offset(base.dx - dir * 4.5 * s, base.dy - 11 * s),
          3.4 * s,
          Paint()..color = a(const Color(0xFFFFD54F)),
        );
      }
      final bowCenter = Offset(base.dx + dir * 6.5 * s, base.dy - 13 * s);
      canvas.drawArc(
        Rect.fromCenter(center: bowCenter, width: 7 * s, height: 13 * s),
        dir > 0 ? -math.pi * 0.45 : math.pi * 0.55,
        math.pi * 0.9,
        false,
        Paint()
          ..color = a(hasFire ? const Color(0xFFFFB74D) : const Color(0xFF8D5B2D))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2 * s,
      );
      if (hasFire) {
        final tip = Offset(base.dx + dir * 10.5 * s, base.dy - 13 * s);
        canvas.drawCircle(tip, 3.6 * s, Paint()..color = a(const Color(0x66FF9800)));
        canvas.drawCircle(tip, 2.2 * s, Paint()..color = a(const Color(0xFFFF6D00)));
        canvas.drawCircle(tip, 1.1 * s, Paint()..color = a(const Color(0xFFFFF59D)));
      }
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
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);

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
    if (hasShields) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(base.dx + dir * 2 * s, base.dy - 9.5 * s),
            width: 15 * s,
            height: 6.5 * s,
          ),
          Radius.circular(3 * s),
        ),
        Paint()..color = a(const Color(0xFFCFD8DC)),
      );
    }
    canvas.drawLine(
      Offset(base.dx + dir * 7 * s, base.dy - 11 * s),
      Offset(base.dx + dir * 11 * s, base.dy - 17 * s),
      Paint()
        ..color = a(const Color(0xFF75431C))
        ..strokeWidth = 4.2 * s
        ..strokeCap = StrokeCap.round,
    );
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
    canvas.drawCircle(
      Offset(base.dx - dir * 1 * s, base.dy - 23.5 * s),
      3.8 * s,
      Paint()
        ..color = a(owner.age == AgeLevel.mythic
            ? const Color(0xFFFFD54F)
            : const Color(0xFFD9D9D9)),
    );
    final lanceEnd =
        Offset(base.dx + dir * (17 + swing * 4) * s, base.dy - 22 * s);
    canvas.drawLine(
      Offset(base.dx - dir * 3 * s, base.dy - 16 * s),
      lanceEnd,
      Paint()
        ..color = a(hasForging ? const Color(0xFFFFD54F) : const Color(0xFFECEFF1))
        ..strokeWidth = (hasForging ? 2.8 : 2.2) * s,
    );
    if (hasForging) {
      canvas.drawCircle(lanceEnd, 2.5 * s, Paint()..color = a(const Color(0xFFFFF59D)));
    }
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
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);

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
    if (hasShields) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(base.dx, base.dy - 15 * s),
            width: 12 * s,
            height: 7.5 * s,
          ),
          Radius.circular(3 * s),
        ),
        Paint()..color = a(const Color(0xFFFFD54F)),
      );
    }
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
    if (hasForging) {
      canvas.drawCircle(axeEnd, 7.2 * s, Paint()..color = a(const Color(0x66FFAB00)));
    }
    canvas.drawCircle(
      axeEnd,
      (hasForging ? 5.2 : 4.5) * s,
      Paint()..color = a(const Color(0xFFFFD54F)),
    );
    canvas.drawCircle(
      axeEnd,
      2.6 * s,
      Paint()..color = a(hasForging ? const Color(0xFFFFF8E1) : teamAccent),
    );
  }

  // ==================== PROJECTILES, VFX, FOG & 3D GHOST PREVIEW ====================

  void _drawProjectiles(Canvas canvas, Size size) {
    final z = camera.zoom;
    for (final p in sim.projectiles) {
      final pos = camera.worldToScreen(p.x, p.y, size);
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

  void _drawPlannedBlueprints(Canvas canvas, Size size) {
    final localId = sim.config.localPlayerId;
    final z = camera.zoom;
    final pulse = 0.72 + 0.28 * math.sin(animClock * 4.5);

    for (final plan in sim.plannedBuildings) {
      if (plan.playerId != localId) continue;
      final c = _worldCorners(
        plan.tileX.toDouble(),
        plan.tileY.toDouble(),
        (plan.tileX + plan.tileSize).toDouble(),
        (plan.tileY + plan.tileSize).toDouble(),
        size,
      );
      final center = Offset(
        (c[0].dx + c[1].dx + c[2].dx + c[3].dx) * 0.25,
        (c[0].dy + c[1].dy + c[2].dy + c[3].dy) * 0.25,
      );

      final base = Path()
        ..moveTo(c[0].dx, c[0].dy)
        ..lineTo(c[1].dx, c[1].dy)
        ..lineTo(c[2].dx, c[2].dy)
        ..lineTo(c[3].dx, c[3].dy)
        ..close();

      canvas.drawPath(
        base,
        Paint()..color = Color.fromARGB((95 * pulse).round(), 255, 193, 7),
      );
      canvas.drawPath(
        base,
        Paint()
          ..color = const Color(0xEEFFD54F)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );

      final wallH = _buildingWallHeight(plan.type) * z * 0.7;
      final wallDefs = [
        (a: c[0], b: c[1], nx: 0.0, ny: -1.0),
        (a: c[1], b: c[2], nx: 1.0, ny: 0.0),
        (a: c[2], b: c[3], nx: 0.0, ny: 1.0),
        (a: c[3], b: c[0], nx: -1.0, ny: 0.0),
      ];
      for (final w in wallDefs) {
        if (_faceFacing(w.nx, w.ny) <= 0.001) continue;
        final p = Path()
          ..moveTo(w.a.dx, w.a.dy)
          ..lineTo(w.b.dx, w.b.dy)
          ..lineTo(w.b.dx, w.b.dy - wallH)
          ..lineTo(w.a.dx, w.a.dy - wallH)
          ..close();
        canvas.drawPath(
          p,
          Paint()..color = Color.fromARGB((80 * pulse).round(), 255, 213, 79),
        );
        canvas.drawPath(
          p,
          Paint()
            ..color = const Color(0xAAFFE082)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }

      final tp = TextPainter(
        text: TextSpan(
          text: '⏳ ${plan.spec.nameEs} (${plan.spec.cost.shortLabel()})',
          style: const TextStyle(
            color: Color(0xFFFFECB3),
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            shadows: [Shadow(color: Colors.black, blurRadius: 4)],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final lPos = Offset(center.dx - tp.width * 0.5, center.dy - wallH - 16 * z);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(lPos.dx - 6, lPos.dy - 2, tp.width + 12, tp.height + 4),
          const Radius.circular(6),
        ),
        Paint()..color = const Color(0xCC1C150C),
      );
      tp.paint(canvas, lPos);
    }
  }

  void _drawPlacementPreview(
    Canvas canvas,
    Size size,
    BuildingType type,
    (int, int) tile,
  ) {
    final spec = kBuildingSpecs[type]!;
    final canAfford = sim.localPlayer.resources.canAfford(spec.cost);
    final terrainOk = sim.map.canPlaceBuilding(tile.$1, tile.$2, spec.tileSize);
    final isPlanMode = terrainOk && !canAfford;
    final z = camera.zoom;

    for (int dy = 0; dy < spec.tileSize; dy++) {
      for (int dx = 0; dx < spec.tileSize; dx++) {
        final tx = tile.$1 + dx;
        final ty = tile.$2 + dy;
        final cellTerrainOk = sim.map.canPlaceBuilding(tx, ty, 1);
        final pts = _worldCorners(
          tx.toDouble(),
          ty.toDouble(),
          tx + 1.0,
          ty + 1.0,
          size,
        );
        final cellPath = Path()
          ..moveTo(pts[0].dx, pts[0].dy)
          ..lineTo(pts[1].dx, pts[1].dy)
          ..lineTo(pts[2].dx, pts[2].dy)
          ..lineTo(pts[3].dx, pts[3].dy)
          ..close();
        canvas.drawPath(
          cellPath,
          Paint()
            ..color = !cellTerrainOk
                ? const Color(0x88E74C3C)
                : (canAfford
                    ? const Color(0x702ECC71)
                    : const Color(0x78FFA000)),
        );
        canvas.drawPath(
          cellPath,
          Paint()
            ..color = !cellTerrainOk
                ? const Color(0xEEFF5252)
                : (canAfford
                    ? const Color(0xCC69F0AE)
                    : const Color(0xEEFFD54F))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }

    final c = _worldCorners(
      tile.$1.toDouble(),
      tile.$2.toDouble(),
      (tile.$1 + spec.tileSize).toDouble(),
      (tile.$2 + spec.tileSize).toDouble(),
      size,
    );
    final center = Offset(
      (c[0].dx + c[1].dx + c[2].dx + c[3].dx) * 0.25,
      (c[0].dy + c[1].dy + c[2].dy + c[3].dy) * 0.25,
    );

    final pulse = 0.85 + 0.15 * math.sin(animClock * 6.0);
    final wallH = _buildingWallHeight(type) * z;
    final roofH = _buildingRoofHeight(type) * z;
    final inset = type == BuildingType.wall ? 0.08 : 0.14;
    Offset lerpPt(Offset a, Offset target, double t) =>
        Offset(a.dx + (target.dx - a.dx) * t, a.dy + (target.dy - a.dy) * t);

    final ic = [
      lerpPt(c[0], center, inset),
      lerpPt(c[1], center, inset),
      lerpPt(c[2], center, inset),
      lerpPt(c[3], center, inset),
    ];
    final rc = ic.map((p) => Offset(p.dx, p.dy - wallH)).toList();

    final ghostPrimary = !terrainOk
        ? Color.fromARGB((160 * pulse).round(), 239, 83, 80)
        : (canAfford
            ? Color.fromARGB((150 * pulse).round(), 76, 220, 128)
            : Color.fromARGB((150 * pulse).round(), 255, 193, 7));
    final ghostDark = !terrainOk
        ? Color.fromARGB((160 * pulse).round(), 183, 28, 28)
        : (canAfford
            ? Color.fromARGB((150 * pulse).round(), 38, 166, 91)
            : Color.fromARGB((150 * pulse).round(), 210, 140, 0));
    final ghostRoof = !terrainOk
        ? Color.fromARGB((175 * pulse).round(), 255, 118, 117)
        : (canAfford
            ? Color.fromARGB((175 * pulse).round(), 115, 245, 165)
            : Color.fromARGB((175 * pulse).round(), 255, 224, 130));
    final outlineColor = !terrainOk
        ? const Color(0xFFFF5252)
        : (canAfford ? const Color(0xFF69F0AE) : const Color(0xFFFFD54F));

    final wallDefs = [
      (dir: _WallDir.north, a: ic[0], b: ic[1], nx: 0.0, ny: -1.0),
      (dir: _WallDir.east, a: ic[1], b: ic[2], nx: 1.0, ny: 0.0),
      (dir: _WallDir.south, a: ic[2], b: ic[3], nx: 0.0, ny: 1.0),
      (dir: _WallDir.west, a: ic[3], b: ic[0], nx: -1.0, ny: 0.0),
    ];
    for (final w in wallDefs) {
      if (_faceFacing(w.nx, w.ny) <= 0.001) continue;
      final p = Path()
        ..moveTo(w.a.dx, w.a.dy)
        ..lineTo(w.b.dx, w.b.dy)
        ..lineTo(w.b.dx, w.b.dy - wallH)
        ..lineTo(w.a.dx, w.a.dy - wallH)
        ..close();
      canvas.drawPath(
        p,
        Paint()..color = w.dir == _WallDir.south ? ghostPrimary : ghostDark,
      );
    }

    if (roofH > 0) {
      final apex = Offset(center.dx, center.dy - wallH - roofH);
      for (int i = 0; i < 4; i++) {
        final sl = Path()
          ..moveTo(rc[i].dx, rc[i].dy)
          ..lineTo(rc[(i + 1) & 3].dx, rc[(i + 1) & 3].dy)
          ..lineTo(apex.dx, apex.dy)
          ..close();
        canvas.drawPath(sl, Paint()..color = i.isEven ? ghostRoof : ghostPrimary);
      }
    } else {
      final cap = Path()
        ..moveTo(rc[0].dx, rc[0].dy)
        ..lineTo(rc[1].dx, rc[1].dy)
        ..lineTo(rc[2].dx, rc[2].dy)
        ..lineTo(rc[3].dx, rc[3].dy)
        ..close();
      canvas.drawPath(cap, Paint()..color = ghostRoof);
    }

    final outer = Path()
      ..moveTo(c[0].dx, c[0].dy)
      ..lineTo(c[1].dx, c[1].dy)
      ..lineTo(c[2].dx, c[2].dy)
      ..lineTo(c[3].dx, c[3].dy)
      ..close();
    canvas.drawPath(
      outer,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );

    final statusText = !terrainOk
        ? 'Terreno bloqueado'
        : (isPlanMode
            ? '${spec.nameEs} • Planear (espera recursos)'
            : '${spec.nameEs} ✓');
    final tp = TextPainter(
      text: TextSpan(
        text: statusText,
        style: TextStyle(
          color: !terrainOk
              ? const Color(0xFFFFCDD2)
              : (isPlanMode
                  ? const Color(0xFFFFECB3)
                  : const Color(0xFFB9F6CA)),
          fontSize: 11.5,
          fontWeight: FontWeight.w900,
          shadows: const [Shadow(color: Colors.black, blurRadius: 5)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelPos = Offset(
      center.dx - tp.width * 0.5,
      center.dy - wallH - roofH - 22 * z,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          labelPos.dx - 7,
          labelPos.dy - 3,
          tp.width + 14,
          tp.height + 6,
        ),
        const Radius.circular(8),
      ),
      Paint()..color = const Color(0xCC12100C),
    );
    tp.paint(canvas, labelPos);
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
        final pts = _worldCorners(
          tx.toDouble(),
          ty.toDouble(),
          tx + 1.0,
          ty + 1.0,
          size,
        );
        final path = Path()
          ..moveTo(pts[0].dx, pts[0].dy)
          ..lineTo(pts[1].dx, pts[1].dy)
          ..lineTo(pts[2].dx, pts[2].dy)
          ..lineTo(pts[3].dx, pts[3].dy)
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

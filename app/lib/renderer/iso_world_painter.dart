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
import 'unit_painter.dart';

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

  // ==================== PHOTOREALISTIC 3D RESOURCES ====================

  void _drawResource(
    Canvas canvas,
    Size size,
    ResourceNode r, {
    required bool dimmed,
  }) {
    final pos = camera.worldToScreen(r.x, r.y, size);
    final z = camera.zoom;
    final fullness = (r.remaining / r.maxAmount).clamp(0.38, 1.0);
    final s = z * (0.76 + 0.24 * fullness);
    final tex = GameTextures.instance;

    final spritePaint = Paint()..filterQuality = FilterQuality.medium;
    if (dimmed) {
      spritePaint.colorFilter = const ColorFilter.mode(
        Color(0x660B111C),
        BlendMode.srcATop,
      );
    }

    switch (r.type) {
      case ResourceType.wood:
        final treeIdx = (r.id + r.variant) % tex.treeSprites.length;
        final treeImg = tex.treeSprites[treeIdx];
        if (treeImg != null) {
          // 3D Blender trees already contain soft baked directional cast shadows!
          // Add gentle organic wind sway anchored at the trunk base so forests feel alive.
          final aspect = treeImg.width / treeImg.height;
          final targetH = 88.0 * s;
          final targetW = targetH * aspect;
          final bottomY = pos.dy + 13.0 * s;
          final dst = Rect.fromLTWH(
            pos.dx - targetW * 0.5,
            bottomY - targetH,
            targetW,
            targetH,
          );
          final src = Rect.fromLTWH(
            0,
            0,
            treeImg.width.toDouble(),
            treeImg.height.toDouble(),
          );
          final windSkew =
              math.sin(animClock * 1.45 + r.x * 0.45 + r.y * 0.35) * 0.032;
          canvas.save();
          canvas.translate(pos.dx, bottomY);
          canvas.skew(windSkew, 0);
          if (r.id.isOdd) {
            canvas.scale(-1, 1);
          }
          canvas.translate(-pos.dx, -bottomY);
          canvas.drawImageRect(treeImg, src, dst, spritePaint);
          canvas.restore();
          return;
        }

        // Procedural fallback for headless tests
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx + 4 * s, pos.dy + 3 * s),
            width: 28 * s,
            height: 14 * s,
          ),
          Paint()..color = const Color(0x5512140D),
        );
        final trunkRect = Rect.fromCenter(
          center: Offset(pos.dx, pos.dy - 8 * s),
          width: 6.8 * s,
          height: 18 * s,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(trunkRect, Radius.circular(2 * s)),
          Paint()..color = const Color(0xFF5D3E26),
        );
        canvas.drawCircle(
          Offset(pos.dx, pos.dy - 24 * s),
          14 * s,
          Paint()..color = const Color(0xFF347330),
        );

      case ResourceType.food:
        final bushImg = tex.bushSprite;
        if (bushImg != null) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(pos.dx + 2 * s, pos.dy + 4 * s),
              width: 36 * s,
              height: 15 * s,
            ),
            Paint()..color = const Color(0x5A10140A),
          );
          final targetW = 46.0 * s;
          final targetH = targetW * (bushImg.height / bushImg.width);
          final dst = Rect.fromLTWH(
            pos.dx - targetW * 0.5,
            pos.dy + 9.0 * s - targetH,
            targetW,
            targetH,
          );
          final src = Rect.fromLTWH(
            0,
            0,
            bushImg.width.toDouble(),
            bushImg.height.toDouble(),
          );
          canvas.drawImageRect(bushImg, src, dst, spritePaint);

          // Glossy crimson/ruby berries nestled into the 3D foliage so food nodes pop clearly
          final berryPaint = Paint()
            ..color = dimmed ? const Color(0xFF8E2424) : const Color(0xFFE53935);
          final berryHi = Paint()
            ..color = dimmed ? const Color(0xFF9E7B42) : const Color(0xFFFFD54F);
          for (final off in const [
            [-10.0, -7.5],
            [-3.5, -12.0],
            [4.0, -10.5],
            [11.0, -5.5],
            [-6.0, -2.5],
            [2.5, -4.0],
            [8.5, -10.0],
          ]) {
            canvas.drawCircle(
              Offset(pos.dx + off[0] * s, pos.dy + off[1] * s),
              2.1 * s,
              berryPaint,
            );
            canvas.drawCircle(
              Offset(pos.dx + (off[0] - 0.5) * s, pos.dy + (off[1] - 0.5) * s),
              0.75 * s,
              berryHi,
            );
          }
          return;
        }

        // Procedural fallback
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(pos.dx, pos.dy - 5 * s),
            width: 24 * s,
            height: 15 * s,
          ),
          Paint()..color = const Color(0xFF2D662A),
        );

      case ResourceType.gold:
        final goldImg = tex.goldRockSprite;
        if (goldImg != null) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(pos.dx + 3 * s, pos.dy + 6 * s),
              width: 54 * s,
              height: 22 * s,
            ),
            Paint()..color = const Color(0x6612100A),
          );
          final targetW = 60.0 * s;
          final targetH = targetW * (goldImg.height / goldImg.width);
          final dst = Rect.fromLTWH(
            pos.dx - targetW * 0.5,
            pos.dy + 11.0 * s - targetH,
            targetW,
            targetH,
          );
          final src = Rect.fromLTWH(
            0,
            0,
            goldImg.width.toDouble(),
            goldImg.height.toDouble(),
          );
          if (r.id.isOdd) {
            canvas.save();
            canvas.translate(pos.dx, 0);
            canvas.scale(-1, 1);
            canvas.translate(-pos.dx, 0);
            canvas.drawImageRect(goldImg, src, dst, spritePaint);
            canvas.restore();
          } else {
            canvas.drawImageRect(goldImg, src, dst, spritePaint);
          }

          // Subtle animated metallic gold glint stars when visible
          if (!dimmed) {
            final shimmer = 0.5 + 0.5 * math.sin(animClock * 3.4 + r.id * 1.7);
            if (shimmer > 0.55) {
              final alpha = ((shimmer - 0.55) / 0.45 * 210).round().clamp(0, 210);
              final glintPos = Offset(
                pos.dx + (r.id.isOdd ? -6.0 : 5.0) * s,
                pos.dy - 12.0 * s,
              );
              final glintPaint = Paint()
                ..color = Color.fromARGB(alpha, 255, 248, 180)
                ..strokeWidth = 1.4 * s
                ..strokeCap = StrokeCap.round;
              final arm = 4.2 * s * shimmer;
              canvas.drawLine(
                Offset(glintPos.dx - arm, glintPos.dy),
                Offset(glintPos.dx + arm, glintPos.dy),
                glintPaint,
              );
              canvas.drawLine(
                Offset(glintPos.dx, glintPos.dy - arm),
                Offset(glintPos.dx, glintPos.dy + arm),
                glintPaint,
              );
            }
          }
          return;
        }

        // Procedural fallback
        canvas.drawCircle(
          Offset(pos.dx, pos.dy - 8 * s),
          14 * s,
          Paint()..color = const Color(0xFFD4A017),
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

  // ==================== 3D SPRITE & TEXTURED BUILDINGS ====================

  /// Current 90° camera quadrant (0=N/SE-front, 1=E/SW-front, 2=S/NW-front, 3=W/NE-front).
  int get _cameraQuadrant {
    const twoPi = math.pi * 2;
    final norm = ((camera.yaw % twoPi) + twoPi) % twoPi;
    return (norm / (math.pi * 0.5)).round() & 3;
  }

  ({ui.Image? img, bool flipX}) _buildingSpriteFor(
    BuildingType type,
    AgeLevel age,
    int towerLevel,
    GameTextures tex,
    int viewQuad,
  ) {
    final mirrorAlt = viewQuad == 1 || viewQuad == 2;
    return switch (type) {
      BuildingType.townCenter => switch (age) {
          AgeLevel.archaic => (img: tex.tcArchaicAngles[viewQuad], flipX: false),
          AgeLevel.classical => (img: tex.tcClassicalAngles[viewQuad], flipX: false),
          AgeLevel.mythic => (img: tex.tcCastle, flipX: mirrorAlt),
        },
      BuildingType.house => age == AgeLevel.archaic
          ? (img: tex.houseAngles[viewQuad], flipX: false)
          : (img: tex.houseUpgAngles[viewQuad], flipX: false),
      BuildingType.barracks => (img: tex.barracksSprite, flipX: mirrorAlt),
      BuildingType.archeryRange => (img: tex.archerySprite, flipX: mirrorAlt),
      BuildingType.blacksmith => (img: tex.blacksmithSprite, flipX: mirrorAlt),
      BuildingType.tower => (
          img: towerLevel >= 1 ? tex.towerStoneSprite : tex.towerWoodSprite,
          flipX: mirrorAlt,
        ),
      BuildingType.wall => (img: null, flipX: false),
    };
  }

  double _buildingSpriteWidthScale(BuildingType type, AgeLevel age) {
    return switch (type) {
      BuildingType.townCenter => switch (age) {
          AgeLevel.archaic => 0.94,
          AgeLevel.classical => 1.00,
          AgeLevel.mythic => 1.06,
        },
      BuildingType.house => age == AgeLevel.archaic ? 0.88 : 0.92,
      BuildingType.barracks => 1.02,
      BuildingType.archeryRange => 1.02,
      BuildingType.blacksmith => 0.96,
      BuildingType.tower => 0.72,
      BuildingType.wall => 1.0,
    };
  }

  void _drawChimneySmoke(
    Canvas canvas,
    Offset origin,
    double z,
    int seed, {
    required bool active,
    int puffs = 3,
  }) {
    final speed = active ? 0.58 : 0.34;
    for (int i = 0; i < puffs; i++) {
      final t = (animClock * speed + seed * 0.23 + i / puffs) % 1.0;
      final driftX = t * 14.0 * z + math.sin(animClock * 1.8 + i * 2.1 + seed) * 3.0 * z;
      final riseY = -t * (active ? 32.0 : 22.0) * z;
      final radius = (2.8 + t * (active ? 6.2 : 4.4)) * z;
      final maxAlpha = active ? 135 : 80;
      final alpha = ((1.0 - t) * math.min(1.0, t * 4.5) * maxAlpha).round().clamp(0, 255);
      final tint = active ? 230 : 210;
      canvas.drawCircle(
        Offset(origin.dx + driftX, origin.dy + riseY),
        radius,
        Paint()..color = Color.fromARGB(alpha, tint, tint - 6, tint - 16),
      );
    }
  }

  void _drawWorkingSparks(
    Canvas canvas,
    Offset origin,
    double z,
    int seed, {
    required Color sparkColor,
    int count = 5,
    double spreadX = 16.0,
    double height = 28.0,
  }) {
    for (int i = 0; i < count; i++) {
      final t = (animClock * 1.15 + seed * 0.37 + i / count) % 1.0;
      final angle = (i * 2.39996) + seed;
      final dx = math.cos(angle) * spreadX * (0.4 + 0.6 * t) * z;
      final dy = -t * height * z;
      final alpha = ((1.0 - t) * 235).round().clamp(0, 255);
      final r = (1.9 * (1.0 - t * 0.5)) * z;
      canvas.drawCircle(
        Offset(origin.dx + dx, origin.dy + dy),
        r,
        Paint()..color = sparkColor.withAlpha(alpha),
      );
    }
  }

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

    final towerLv = b.type == BuildingType.tower ? owner.towerLevel : 0;
    final viewQuad = _cameraQuadrant;
    final spritePick = _buildingSpriteFor(b.type, owner.age, towerLv, tex, viewQuad);
    final buildingImg = spritePick.img;

    // ===== PHOTOREALISTIC 3D ISOMETRIC BUILDING SPRITE PATH =====
    if (buildingImg != null) {
      final footBottom = math.max(
        math.max(c[0].dy, c[1].dy),
        math.max(c[2].dy, c[3].dy),
      );
      final footSpanW = (b.tileSize * 64.0) * z;
      final drawW = footSpanW * _buildingSpriteWidthScale(b.type, owner.age);
      final drawH = drawW * (buildingImg.height / buildingImg.width);
      final spriteBottom = footBottom + (b.type == BuildingType.tower ? 2.5 * z : 2.0 * z);
      final dst = Rect.fromLTWH(
        center.dx - drawW * 0.5,
        spriteBottom - drawH,
        drawW,
        drawH,
      );
      final src = Rect.fromLTWH(
        0,
        0,
        buildingImg.width.toDouble(),
        buildingImg.height.toDouble(),
      );

      final isTraining = b.isComplete && b.trainQueue.isNotEmpty;
      final isResearching = b.isComplete && b.activeResearch != null;
      final isWorking = isTraining || isResearching;

      // Grounding courtyard shadow & subtle team-colored footprint rim
      canvas.drawPath(
        basePath.shift(Offset(4 * z, 4 * z)),
        Paint()..color = const Color(0x4A0C0F08),
      );
      if (!b.isComplete) {
        // Packed earth construction foundation pad
        canvas.drawPath(
          basePath,
          Paint()..color = const Color(0x777A6243),
        );
      } else {
        // Soft natural earth/cobble grounding blend under the 3D building
        canvas.drawPath(
          basePath,
          Paint()..color = const Color(0x28382F22),
        );
      }

      // Warm glowing hearth/courtyard aura when actively training units or researching!
      if (isWorking && !dimmed) {
        final workPulse = 0.55 + 0.45 * math.sin(animClock * 5.2 + b.id);
        final auraColor = isResearching
            ? const Color(0xFFFFD54F)
            : const Color(0xFFFFB74D);
        canvas.drawPath(
          basePath,
          Paint()..color = auraColor.withValues(alpha: 0.14 + 0.12 * workPulse),
        );
      }

      canvas.drawPath(
        basePath,
        Paint()
          ..color = selected
              ? const Color(0xFF69F0AE)
              : (isWorking && !dimmed
                  ? const Color(0xBBFFD54F)
                  : teamColor.withValues(alpha: 0.44))
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.8 : (isWorking ? 1.9 : 1.4),
      );

      // Paint 3D building sprite (with construction clip-rise, 4-angle orientation & working breathing!)
      final imgPaint = Paint()..filterQuality = FilterQuality.medium;
      if (dimmed) {
        imgPaint.colorFilter = const ColorFilter.mode(
          Color(0x6B0B101C),
          BlendMode.srcATop,
        );
      } else if (owner.age == AgeLevel.mythic &&
          b.type != BuildingType.house) {
        // Subtle sunlit golden mythic sheen in Age III
        imgPaint.colorFilter = const ColorFilter.mode(
          Color(0x16FFD54F),
          BlendMode.srcATop,
        );
      }

      // Subtle animated working squash-and-stretch while producing villagers/soldiers or researching!
      double workScaleX = 1.0;
      double workScaleY = 1.0;
      if (isWorking && !dimmed) {
        final beat = math.sin(animClock * 6.8 + b.id * 0.9);
        workScaleY = 1.0 + 0.017 * beat;
        workScaleX = 1.0 - 0.010 * beat;
      }

      void paintBuildingImg() {
        canvas.save();
        canvas.translate(center.dx, spriteBottom);
        canvas.scale(
          (spritePick.flipX ? -1.0 : 1.0) * workScaleX,
          workScaleY,
        );
        canvas.translate(-center.dx, -spriteBottom);
        canvas.drawImageRect(buildingImg, src, dst, imgPaint);
        canvas.restore();
      }

      if (!b.isComplete) {
        final rise = (0.20 + 0.80 * b.buildProgress).clamp(0.20, 1.0);
        final visibleTop = dst.bottom - drawH * rise;
        canvas.save();
        canvas.clipRect(
          Rect.fromLTRB(dst.left - 4, visibleTop, dst.right + 4, dst.bottom + 4),
        );
        paintBuildingImg();
        canvas.restore();

        // Timber construction scaffolding poles & crossbars around footprint
        final scafPaint = Paint()
          ..color = const Color(0xFF795548)
          ..strokeWidth = 2.0 * z;
        final scafH = drawH * 0.48;
        for (final corner in c) {
          canvas.drawLine(
            corner,
            Offset(corner.dx, corner.dy - scafH),
            scafPaint,
          );
        }
        canvas.drawLine(
          Offset(c[3].dx, c[3].dy - scafH * 0.6),
          Offset(c[2].dx, c[2].dy - scafH * 0.6),
          scafPaint..strokeWidth = 1.4 * z,
        );
        // Active building dust/hammer sparks
        if (!dimmed) {
          _drawWorkingSparks(
            canvas,
            Offset(center.dx, visibleTop + 8 * z),
            z,
            b.id,
            sparkColor: const Color(0xFFFFE082),
            count: 3,
            spreadX: drawW * 0.25,
            height: 16.0,
          );
        }
      } else {
        paintBuildingImg();
      }

      // ===== LIVING BUILDING ANIMATIONS, SMOKE, LANTERN GLOW & BANNERS =====
      final topAnchor = Offset(center.dx, dst.top + drawH * 0.10);
      if (b.isComplete && !dimmed) {
        if (b.type == BuildingType.tower && towerLv >= 2) {
          _drawFlameBrazier(
            canvas,
            Offset(center.dx, dst.top + 3 * z),
            z * 1.25,
            b.id,
          );
          _drawBanner(
            canvas,
            Offset(center.dx + 10 * z, dst.top + 14 * z),
            z * 0.85,
            teamColor,
            teamAccent,
          );
        } else if (b.type == BuildingType.townCenter) {
          // Animated waving faction banner at the crown of the Town Center
          _drawBanner(
            canvas,
            Offset(center.dx, dst.top + 4 * z),
            z * 1.15,
            teamColor,
            teamAccent,
          );

          // Living chimney smoke rising from Town Center (boosted when training villagers!)
          final chimOffsetX = switch (viewQuad) {
            0 => drawW * 0.18,
            1 => drawW * 0.24,
            2 => -drawW * 0.08,
            _ => -drawW * 0.24,
          };
          _drawChimneySmoke(
            canvas,
            Offset(center.dx + chimOffsetX, dst.top + drawH * 0.20),
            z,
            b.id,
            active: isWorking,
            puffs: isWorking ? 4 : 2,
          );

          // Warm doorway/courtyard lantern glow + rising golden craft sparks when training Villagers!
          if (isWorking) {
            final doorGlow = 0.65 + 0.35 * math.sin(animClock * 7.0 + b.id);
            final doorPos = Offset(
              center.dx + (viewQuad == 1 ? -drawW * 0.14 : drawW * 0.10),
              footBottom - drawH * 0.22,
            );
            canvas.drawCircle(
              doorPos,
              (16.0 * doorGlow) * z,
              Paint()
                ..color = const Color(0x55FFB300)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
            );
            _drawWorkingSparks(
              canvas,
              doorPos,
              z,
              b.id,
              sparkColor: isResearching
                  ? const Color(0xFFFFF176)
                  : const Color(0xFFFFD54F),
              count: isResearching ? 7 : 5,
              spreadX: drawW * 0.24,
              height: drawH * 0.55,
            );
          }

          // Shimmering golden Age-Advance Pillar of Light while researching next Age!
          if (isResearching) {
            final beamPulse = 0.6 + 0.4 * math.sin(animClock * 4.5);
            final beamRect = Rect.fromLTRB(
              center.dx - drawW * 0.26,
              dst.top - 48 * z,
              center.dx + drawW * 0.26,
              footBottom - 8 * z,
            );
            canvas.drawRect(
              beamRect,
              Paint()
                ..shader = ui.Gradient.linear(
                  Offset(center.dx, beamRect.bottom),
                  Offset(center.dx, beamRect.top),
                  [
                    Color.fromARGB((95 * beamPulse).round(), 255, 224, 102),
                    Color.fromARGB((35 * beamPulse).round(), 255, 245, 157),
                    const Color(0x00FFF59D),
                  ],
                  const [0.0, 0.55, 1.0],
                ),
            );
          }

          if (owner.age == AgeLevel.mythic) {
            // Blazing golden Mythic Age braziers flanking the Castle entrance!
            _drawFlameBrazier(
              canvas,
              Offset(center.dx - drawW * 0.19, footBottom - 16 * z),
              z * 1.05,
              b.id,
            );
            _drawFlameBrazier(
              canvas,
              Offset(center.dx + drawW * 0.19, footBottom - 16 * z),
              z * 1.05,
              b.id + 5,
            );
          }
        } else if (b.type == BuildingType.barracks) {
          _drawBanner(
            canvas,
            Offset(center.dx - drawW * 0.12, dst.top + 8 * z),
            z * 0.95,
            teamColor,
            teamAccent,
          );
          if (isWorking) {
            _drawWorkingSparks(
              canvas,
              Offset(center.dx, footBottom - drawH * 0.25),
              z,
              b.id,
              sparkColor: const Color(0xFFFFCA28),
              count: 4,
              spreadX: drawW * 0.22,
              height: 28.0,
            );
          }
          if (owner.age == AgeLevel.mythic) {
            _drawFlameBrazier(
              canvas,
              Offset(center.dx + drawW * 0.16, footBottom - 14 * z),
              z * 0.9,
              b.id + 3,
            );
          }
        } else if (b.type == BuildingType.archeryRange) {
          _drawBanner(
            canvas,
            Offset(center.dx, dst.top + 4 * z),
            z * 0.9,
            teamColor,
            teamAccent,
          );
          if (isWorking) {
            _drawWorkingSparks(
              canvas,
              Offset(center.dx, footBottom - drawH * 0.28),
              z,
              b.id,
              sparkColor: const Color(0xFFAED581),
              count: 4,
              spreadX: drawW * 0.22,
              height: 24.0,
            );
          }
        } else if (b.type == BuildingType.tower) {
          _drawBanner(
            canvas,
            Offset(center.dx, dst.top + 4 * z),
            z * 0.9,
            teamColor,
            teamAccent,
          );
          // Warm watchfire ember atop watchtower
          _drawFlameBrazier(
            canvas,
            Offset(center.dx - 7 * z, dst.top + 16 * z),
            z * 0.58,
            b.id,
          );
        } else if (b.type == BuildingType.blacksmith) {
          _drawBanner(
            canvas,
            Offset(center.dx - drawW * 0.16, dst.top + 12 * z),
            z * 0.8,
            teamColor,
            teamAccent,
          );
          // Continuous forge chimney smoke + glowing anvil sparks!
          _drawChimneySmoke(
            canvas,
            Offset(
              center.dx + (spritePick.flipX ? -drawW * 0.14 : drawW * 0.14),
              dst.top + drawH * 0.18,
            ),
            z,
            b.id,
            active: true,
            puffs: 3,
          );
          final anvilPos = Offset(
            center.dx + (spritePick.flipX ? drawW * 0.08 : -drawW * 0.08),
            footBottom - drawH * 0.24,
          );
          final forgeFlicker = 0.65 + 0.35 * math.sin(animClock * 9.5 + b.id);
          canvas.drawCircle(
            anvilPos,
            10.5 * z * forgeFlicker,
            Paint()
              ..color = const Color(0x55FF6D00)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
          );
          _drawWorkingSparks(
            canvas,
            anvilPos,
            z,
            b.id + 11,
            sparkColor: const Color(0xFFFFAB40),
            count: isWorking ? 6 : 3,
            spreadX: 12.0,
            height: 22.0,
          );
        } else if (b.type == BuildingType.house) {
          // Small team-colored house pennant + cozy gentle hearth smoke
          _drawBanner(
            canvas,
            Offset(center.dx, dst.top + 8 * z),
            z * 0.72,
            teamColor,
            teamAccent,
          );
          _drawChimneySmoke(
            canvas,
            Offset(
              center.dx + (viewQuad.isEven ? -drawW * 0.12 : drawW * 0.12),
              dst.top + drawH * 0.14,
            ),
            z * 0.8,
            b.id,
            active: false,
            puffs: 2,
          );
        }
      }

      // Construction / Training / Health bars positioned cleanly above the 3D sprite roof
      final barY = (b.isComplete ? dst.top : topAnchor.dy) - 10 * z;
      if (!b.isComplete) {
        _drawProgressBar(
          canvas,
          Offset(center.dx, barY),
          38 * z,
          b.buildProgress,
          const Color(0xFF40C4FF),
        );
      } else if (b.playerId == sim.config.localPlayerId &&
          (b.trainQueue.isNotEmpty || b.activeResearch != null)) {
        final prog = b.trainQueue.isNotEmpty
            ? b.trainQueue.first.progress
            : b.activeResearch!.progress;
        _drawProgressBar(
          canvas,
          Offset(center.dx, barY - 8 * z),
          36 * z,
          prog,
          const Color(0xFFFFD54F),
        );
      }

      if (selected || b.hp < b.maxHp) {
        _drawHealthBar(
          canvas,
          Offset(center.dx, barY),
          42 * z,
          (b.hp / b.maxHp).clamp(0.0, 1.0),
          teamColor,
        );
      }
      return;
    }

    // ===== CONNECTED 3D STONE/MARBLE WALLS & PROCEDURAL FALLBACK =====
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
    final poleTop = Offset(base.dx, base.dy - 17 * z);
    canvas.drawLine(
      base,
      poleTop,
      Paint()
        ..color = const Color(0xFFD7C299)
        ..strokeWidth = 1.7 * z
        ..strokeCap = StrokeCap.round,
    );
    // Golden finial ball atop banner mast
    canvas.drawCircle(poleTop, 1.8 * z, Paint()..color = const Color(0xFFFFD54F));

    // Smoothly rippling multi-segment cloth pennant waving in the wind!
    final phase = animClock * 5.8 + base.dx * 0.04;
    final w1 = math.sin(phase) * 1.9 * z;
    final w2 = math.sin(phase - 1.4) * 3.1 * z;
    final w3 = math.sin(phase - 2.6) * 3.6 * z;
    final flag = Path()
      ..moveTo(poleTop.dx, poleTop.dy + 0.5 * z)
      ..quadraticBezierTo(
        poleTop.dx + 6.5 * z,
        poleTop.dy + 0.8 * z + w1,
        poleTop.dx + 14.5 * z,
        poleTop.dy + 2.5 * z + w2,
      )
      ..lineTo(poleTop.dx + 11.5 * z, poleTop.dy + 5.5 * z + w3 * 0.8)
      ..lineTo(poleTop.dx + 14.5 * z, poleTop.dy + 8.0 * z + w2)
      ..quadraticBezierTo(
        poleTop.dx + 6.5 * z,
        poleTop.dy + 7.5 * z + w1,
        poleTop.dx,
        poleTop.dy + 9.0 * z,
      )
      ..close();
    canvas.drawPath(flag, Paint()..color = primary);
    canvas.drawCircle(
      Offset(poleTop.dx + 5.0 * z, poleTop.dy + 4.8 * z + w1 * 0.6),
      1.8 * z,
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

  // ==================== UNITS (SCULPTED 2.5D MINIATURES + IDLE PIN) ====================

  void _drawUnit(
    Canvas canvas,
    Size size,
    UnitEntity u, {
    required bool selected,
  }) {
    final pos = camera.worldToScreen(u.x, u.y, size);
    final owner = sim.players[u.playerId]!;

    // Project unit's world facing vector into current camera view so 8-direction 3D sprites
    // rotate accurately in real time as you orbit 360°!
    final f0 = camera.worldToScreen(u.x, u.y, size);
    final f1 = camera.worldToScreen(u.x + u.facingX, u.y + u.facingY, size);

    final isIdleLocalVillager = u.playerId == sim.config.localPlayerId &&
        u.isAlive &&
        u.type == UnitType.villager &&
        u.targetResourceId < 0 &&
        u.buildTargetId < 0 &&
        !u.hasMoveOrder &&
        !u.returningToDropOff;

    UnitPainter.drawUnit(
      canvas: canvas,
      u: u,
      pos: pos,
      zoom: camera.zoom,
      screenFacingDx: f1.dx - f0.dx,
      screenFacingDy: f1.dy - f0.dy,
      animClock: animClock,
      selected: selected,
      isIdleLocalVillager: isIdleLocalVillager,
      owner: owner,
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

    final localPlayer = sim.players[sim.config.localPlayerId];
    final ghostAge = localPlayer?.age ?? AgeLevel.archaic;
    final ghostTowerLv = localPlayer?.towerLevel ?? 0;
    final ghostPick = _buildingSpriteFor(
      type,
      ghostAge,
      ghostTowerLv,
      GameTextures.instance,
      _cameraQuadrant,
    );
    final ghostSprite = ghostPick.img;

    final outer = Path()
      ..moveTo(c[0].dx, c[0].dy)
      ..lineTo(c[1].dx, c[1].dy)
      ..lineTo(c[2].dx, c[2].dy)
      ..lineTo(c[3].dx, c[3].dy)
      ..close();

    double labelTopY = center.dy - wallH - roofH - 22 * z;

    if (ghostSprite != null) {
      canvas.drawPath(
        outer,
        Paint()..color = outlineColor.withValues(alpha: 0.24 * pulse),
      );
      canvas.drawPath(
        outer,
        Paint()
          ..color = outlineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
      final footBottom = math.max(
        math.max(c[0].dy, c[1].dy),
        math.max(c[2].dy, c[3].dy),
      );
      final footSpanW = (spec.tileSize * 64.0) * z;
      final drawW = footSpanW * _buildingSpriteWidthScale(type, ghostAge);
      final drawH = drawW * (ghostSprite.height / ghostSprite.width);
      final dst = Rect.fromLTWH(
        center.dx - drawW * 0.5,
        footBottom + 2.0 * z - drawH,
        drawW,
        drawH,
      );
      final src = Rect.fromLTWH(
        0,
        0,
        ghostSprite.width.toDouble(),
        ghostSprite.height.toDouble(),
      );
      canvas.saveLayer(
        dst.inflate(4),
        Paint()..color = Color.fromARGB((185 * pulse).round(), 255, 255, 255),
      );
      if (ghostPick.flipX) {
        canvas.translate(center.dx, 0);
        canvas.scale(-1, 1);
        canvas.translate(-center.dx, 0);
      }
      canvas.drawImageRect(
        ghostSprite,
        src,
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..colorFilter = ColorFilter.mode(
            outlineColor.withValues(alpha: 0.42),
            BlendMode.srcATop,
          ),
      );
      canvas.restore();
      labelTopY = dst.top - 16 * z;
    } else {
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

      canvas.drawPath(
        outer,
        Paint()
          ..color = outlineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
    }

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
      labelTopY,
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

  @override
  bool shouldRepaint(covariant IsoWorldPainter oldDelegate) => true;
}

class _DrawableItem {
  final double depth;
  final void Function(Canvas canvas) draw;
  _DrawableItem({required this.depth, required this.draw});
}

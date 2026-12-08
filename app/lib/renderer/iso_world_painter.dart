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

enum _RoofStyle { flat, pyramid, gableX, battlements }

class IsoWorldPainter extends CustomPainter {
  final RtsSimulation sim;
  final IsoCamera camera;
  final Set<int> selectedUnitIds;
  final int? Function() getSelectedBuildingId;
  final Rect? Function() getSelectionBox;
  final BuildingType? Function() getPlacementMode;
  final (int, int)? Function() getPlacementTile;
  final double Function() getAnimClock;

  IsoWorldPainter({
    required this.sim,
    required this.camera,
    required this.selectedUnitIds,
    required this.getSelectedBuildingId,
    required this.getSelectionBox,
    required this.getPlacementMode,
    required this.getPlacementTile,
    required this.getAnimClock,
    super.repaint,
  });

  // Per-frame live snapshots & disposable native GPU ImageShader cache (ZERO leaks!)
  double _clock = 0.0;
  final Map<ui.Image, ui.ImageShader> _buildingShaders = <ui.Image, ui.ImageShader>{};
  final List<ui.ImageShader> _frameShaders = <ui.ImageShader>[];

  double get animClock => _clock;

  ui.ImageShader _trackShader(ui.Image img, Float64List m) {
    final s = GameTextures.shaderFor(img, m);
    _frameShaders.add(s);
    return s;
  }

  /// Returns a per-frame shared world-locked ImageShader for building PBR textures
  /// (at most ~6 native shaders total per frame instead of 250+, all disposed cleanly!).
  ui.ImageShader _buildingShaderFor(ui.Image img, Float64List buildingMat) {
    return _buildingShaders.putIfAbsent(img, () => _trackShader(img, buildingMat));
  }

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
    _clock = getAnimClock();
    final selectedBuildingId = getSelectedBuildingId();
    final selectionBox = getSelectionBox();
    final placementMode = getPlacementMode();
    final placementTile = getPlacementTile();

    _frameShaders.clear();
    _buildingShaders.clear();

    try {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xFF141820),
      );

      final bounds = camera.visibleTileBounds(size);
      final fog = sim.fogForTeam(sim.localTeam);

      // Precompute ONE shared world-locked matrix for all 3D building PBR textures this frame
      final buildingTexMat = camera.terrainShaderMatrix(size, texelsPerTile: 34.0);

      // 1. Batched world-locked textured isometric terrain layer (7 draw calls total!)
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
            buildingTexMat: buildingTexMat,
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
        _drawPlacementPreview(canvas, size, placementMode, placementTile);
      }

      // 6. Batched Fog of war shroud overlay (1 draw call!)
      _drawFogOverlay(canvas, size, bounds, fog);

      // 7. Rally point line
      if (selectedBuildingId != null) {
        final b = sim.findBuildingById(selectedBuildingId);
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
          selectionBox,
          Paint()..color = const Color(0x33FFD54F),
        );
        canvas.drawRect(
          selectionBox,
          Paint()
            ..color = const Color(0xEEFFD54F)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }
    } finally {
      // Explicitly free every native Skia/WebGL ImageShader allocated this frame -> ZERO memory leak!
      for (final s in _frameShaders) {
        s.dispose();
      }
      _frameShaders.clear();
      _buildingShaders.clear();
    }
  }

  // ==================== BATCHED WORLD-LOCKED TEXTURED TERRAIN ====================

  void _addExpandedQuad(Path path, List<Offset> pts, double pad) {
    final cx = (pts[0].dx + pts[2].dx) * 0.5;
    final cy = (pts[0].dy + pts[2].dy) * 0.5;
    double ex(Offset p) => p.dx + (p.dx >= cx ? pad : -pad);
    double ey(Offset p) => p.dy + (p.dy >= cy ? pad : -pad);
    path
      ..moveTo(ex(pts[0]), ey(pts[0]))
      ..lineTo(ex(pts[1]), ey(pts[1]))
      ..lineTo(ex(pts[2]), ey(pts[2]))
      ..lineTo(ex(pts[3]), ey(pts[3]))
      ..close();
  }

  void _drawTerrain(
    Canvas canvas,
    Size size,
    ({int minX, int maxX, int minY, int maxY}) bounds,
    List<int> fog,
  ) {
    final tex = GameTextures.instance;
    final z = camera.zoom;

    // Precompute world-locked ImageShaders ONCE per frame (tracked & disposed in paint())
    final landMat = camera.terrainShaderMatrix(size, texelsPerTile: 44.0);
    final waterMat = camera.terrainShaderMatrix(
      size,
      texelsPerTile: 40.0,
      worldOffsetX: (animClock * 0.14) % 4.0,
      worldOffsetY: (animClock * 0.08) % 4.0,
    );

    final terrainPaints = <TerrainType, Paint>{};
    final terrainPaths = <TerrainType, Path>{};
    void regTerrain(TerrainType t, ui.Image? img, Color fallback, Float64List m) {
      final p = Paint()..style = PaintingStyle.fill;
      if (img != null) {
        p.shader = _trackShader(img, m);
      } else {
        p.color = fallback;
      }
      terrainPaints[t] = p;
      terrainPaths[t] = Path();
    }

    regTerrain(TerrainType.grass, tex.grass, const Color(0xFF6F8442), landMat);
    regTerrain(
        TerrainType.grassLush, tex.grassLush, const Color(0xFF546D33), landMat);
    regTerrain(TerrainType.dirt, tex.dirt, const Color(0xFFB39463), landMat);
    regTerrain(TerrainType.sand, tex.sand, const Color(0xFFD9C086), landMat);
    regTerrain(TerrainType.shallowWater, tex.shallowWater,
        const Color(0xFF3E95B5), waterMat);
    regTerrain(TerrainType.water, tex.water, const Color(0xFF1E648F), waterMat);
    regTerrain(
        TerrainType.cliff, tex.cliffRock, const Color(0xFF6A6258), landMat);

    final elevLightPath = Path();
    final elevDarkPath = Path();
    final cliffPeakPath = Path();
    final waveSpecs = <Offset>[];
    final flowerSpecs = <Offset>[];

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

        // 0.6px outward pad eliminates sub-pixel rotation gaps with ZERO stroke draw calls!
        _addExpandedQuad(terrainPaths[terrain]!, pts, 0.6);

        final elevDelta = (elev - 0.5) * 0.22;
        if (terrain != TerrainType.water && elevDelta > 0.04) {
          _addExpandedQuad(elevLightPath, pts, 0.3);
        } else if (terrain != TerrainType.water && elevDelta < -0.04) {
          _addExpandedQuad(elevDarkPath, pts, 0.3);
        }

        final cx = (pts[0].dx + pts[2].dx) * 0.5;
        final cy = (pts[0].dy + pts[2].dy) * 0.5;

        if (terrain == TerrainType.water || terrain == TerrainType.shallowWater) {
          final wavePhase = math.sin(animClock * 2.4 + tx * 0.7 + ty * 0.5);
          if (wavePhase > 0.35) {
            waveSpecs.add(Offset(cx + wavePhase * 5 * z, cy));
          }
        } else if (terrain == TerrainType.cliff) {
          final peak = Offset(cx, cy - 16 * z);
          cliffPeakPath
            ..moveTo(pts[0].dx, pts[0].dy)
            ..lineTo(peak.dx, peak.dy)
            ..lineTo(pts[2].dx, pts[2].dy)
            ..lineTo(pts[3].dx, pts[3].dy)
            ..close();
        } else if (z > 0.80 && sim.map.tileDecor[idx] == 2) {
          flowerSpecs.add(Offset(cx, cy));
        }
      }
    }

    // Draw all 7 terrain layers in ONLY 7 batched GPU draw calls!
    for (final t in TerrainType.values) {
      final path = terrainPaths[t];
      if (path != null) {
        canvas.drawPath(path, terrainPaints[t]!);
      }
    }

    // 2 batched elevation shading passes
    canvas.drawPath(elevLightPath, Paint()..color = const Color(0x16FFFFFF));
    canvas.drawPath(elevDarkPath, Paint()..color = const Color(0x1C000000));

    // Batched cliff peaks
    canvas.drawPath(cliffPeakPath, terrainPaints[TerrainType.cliff]!);
    canvas.drawPath(
      cliffPeakPath,
      Paint()
        ..color = const Color(0x44221C16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1 * z,
    );

    // Water caustic glints
    if (waveSpecs.isNotEmpty) {
      final wp = Paint()..color = const Color(0x55D8F8FF);
      for (final w in waveSpecs) {
        canvas.drawOval(
          Rect.fromCenter(center: w, width: 14 * z, height: 3.0 * z),
          wp,
        );
      }
    }

    // Tiny sunlit wildflower flecks when zoomed in
    if (flowerSpecs.isNotEmpty) {
      final flA = Paint()..color = const Color(0xCCFFE082);
      final flB = Paint()..color = const Color(0xCCFFFFFF);
      for (final fl in flowerSpecs) {
        canvas.drawCircle(Offset(fl.dx + 4 * z, fl.dy - 1 * z), 1.5 * z, flA);
        canvas.drawCircle(Offset(fl.dx - 3 * z, fl.dy + 3 * z), 1.2 * z, flB);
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

    final spritePaint = Paint()..filterQuality = FilterQuality.low;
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
          if (z > 0.78) {
            final windSkew =
                math.sin(animClock * 1.45 + r.x * 0.45 + r.y * 0.35) * 0.026;
            canvas.save();
            canvas.translate(pos.dx, bottomY);
            canvas.skew(windSkew, 0);
            canvas.translate(-pos.dx, -bottomY);
            canvas.drawImageRect(treeImg, src, dst, spritePaint);
            canvas.restore();
          } else {
            canvas.drawImageRect(treeImg, src, dst, spritePaint);
          }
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

  // ==================== TRUE 360° MULTI-PART 3D PBR BUILDINGS ====================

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

  /// Renders a true 360° 3D world-space architectural prism (walls + roof/battlements)
  /// with genuine backface culling, real PBR textures, and fixed directional lighting.
  void _draw3dPrism(
    Canvas canvas,
    Size size, {
    required double x0,
    required double y0,
    required double x1,
    required double y1,
    required double z0,
    required double wallH,
    required double roofH,
    required _RoofStyle roofStyle,
    required double z,
    required Float64List buildingTexMat,
    ui.Image? wallTex,
    required Color fallbackWall,
    ui.Image? roofTex,
    Color roofTint = const Color(0x00000000),
    Color? corniceColor,
    bool goldPilasters = false,
    void Function(_WallDir dir, Offset a, Offset b, double h)? onWallFace,
  }) {
    final baseCorners = _worldCorners(x0, y0, x1, y1, size);
    final bc = baseCorners.map((p) => Offset(p.dx, p.dy - z0)).toList();
    final rc = bc.map((p) => Offset(p.dx, p.dy - wallH)).toList();

    final ui.ImageShader? wallShader =
        wallTex != null ? _buildingShaderFor(wallTex, buildingTexMat) : null;
    final ui.ImageShader? roofShader =
        roofTex != null ? _buildingShaderFor(roofTex, buildingTexMat) : null;

    // 4 world-locked walls: N(0->1), E(1->2), S(2->3), W(3->0)
    final wallDefs = [
      (dir: _WallDir.north, a: bc[0], b: bc[1], nx: 0.0, ny: -1.0),
      (dir: _WallDir.east, a: bc[1], b: bc[2], nx: 1.0, ny: 0.0),
      (dir: _WallDir.south, a: bc[2], b: bc[3], nx: 0.0, ny: 1.0),
      (dir: _WallDir.west, a: bc[3], b: bc[0], nx: -1.0, ny: 0.0),
    ];

    for (final w in wallDefs) {
      if (_faceFacing(w.nx, w.ny) <= 0.001) continue;
      if (wallH <= 0.5) continue;

      final wallPath = Path()
        ..moveTo(w.a.dx, w.a.dy)
        ..lineTo(w.b.dx, w.b.dy)
        ..lineTo(w.b.dx, w.b.dy - wallH)
        ..lineTo(w.a.dx, w.a.dy - wallH)
        ..close();

      final wp = Paint();
      if (wallShader != null) {
        wp.shader = wallShader;
      } else {
        wp.color = fallbackWall;
      }
      canvas.drawPath(wallPath, wp);

      // Fixed world directional sun lighting veil
      final shade = _worldSunShade(w.dir);
      if (shade < 0) {
        canvas.drawPath(
          wallPath,
          Paint()..color = Colors.black.withValues(alpha: (-shade).clamp(0.0, 0.36)),
        );
      } else if (shade > 0) {
        canvas.drawPath(
          wallPath,
          Paint()..color = const Color(0xFFFFF5D6).withValues(alpha: (shade * 0.35).clamp(0.0, 0.12)),
        );
      }

      // Subtle architectural mortar/timber corner outline
      canvas.drawPath(
        wallPath,
        Paint()
          ..color = const Color(0x70261D15)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9 * z,
      );

      if (corniceColor != null) {
        canvas.drawLine(
          Offset(w.a.dx, w.a.dy - wallH + 1.2 * z),
          Offset(w.b.dx, w.b.dy - wallH + 1.2 * z),
          Paint()
            ..color = corniceColor
            ..strokeWidth = 2.0 * z,
        );
      }
      if (goldPilasters) {
        final pil = Paint()
          ..color = const Color(0xFFD4A017)
          ..strokeWidth = 2.0 * z;
        final lBase = Offset.lerp(w.a, w.b, 0.05)!;
        final rBase = Offset.lerp(w.a, w.b, 0.95)!;
        canvas.drawLine(lBase, Offset(lBase.dx, lBase.dy - wallH), pil);
        canvas.drawLine(rBase, Offset(rBase.dx, rBase.dy - wallH), pil);
      }

      onWallFace?.call(w.dir, w.a, w.b, wallH);
    }

    // ===== TRUE 3D ROOFS =====
    final roofCenter = Offset(
      (rc[0].dx + rc[1].dx + rc[2].dx + rc[3].dx) * 0.25,
      (rc[0].dy + rc[1].dy + rc[2].dy + rc[3].dy) * 0.25,
    );

    if (roofStyle == _RoofStyle.flat || roofStyle == _RoofStyle.battlements) {
      final cap = Path()
        ..moveTo(rc[0].dx, rc[0].dy)
        ..lineTo(rc[1].dx, rc[1].dy)
        ..lineTo(rc[2].dx, rc[2].dy)
        ..lineTo(rc[3].dx, rc[3].dy)
        ..close();
      final cp = Paint();
      if (wallShader != null) {
        cp.shader = wallShader;
      } else {
        cp.color = fallbackWall;
      }
      canvas.drawPath(cap, cp);
      canvas.drawPath(cap, Paint()..color = const Color(0x24000000));
      canvas.drawPath(
        cap,
        Paint()
          ..color = const Color(0x88322820)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 * z,
      );

      if (roofStyle == _RoofStyle.battlements) {
        final merlonPts = [
          (pt: rc[0], d: camera.depthOf(x0, y0)),
          (pt: rc[1], d: camera.depthOf(x1, y0)),
          (pt: rc[2], d: camera.depthOf(x1, y1)),
          (pt: rc[3], d: camera.depthOf(x0, y1)),
          (pt: Offset.lerp(rc[0], rc[1], 0.5)!, d: camera.depthOf((x0 + x1) * 0.5, y0)),
          (pt: Offset.lerp(rc[1], rc[2], 0.5)!, d: camera.depthOf(x1, (y0 + y1) * 0.5)),
          (pt: Offset.lerp(rc[2], rc[3], 0.5)!, d: camera.depthOf((x0 + x1) * 0.5, y1)),
          (pt: Offset.lerp(rc[3], rc[0], 0.5)!, d: camera.depthOf(x0, (y0 + y1) * 0.5)),
        ]..sort((a, b) => a.d.compareTo(b.d));
        final merlonColor = corniceColor ?? const Color(0xFF9C9385);
        final mp = Paint()..color = merlonColor;
        final ms = Paint()
          ..color = const Color(0x882E261E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 * z;
        for (final m in merlonPts) {
          final rect = Rect.fromCenter(
            center: Offset(m.pt.dx, m.pt.dy - 2.6 * z),
            width: 5.2 * z,
            height: 5.2 * z,
          );
          canvas.drawRect(rect, mp);
          canvas.drawRect(rect, ms);
        }
      }
    } else if (roofStyle == _RoofStyle.pyramid && roofH > 0.5) {
      final eaves = rc
          .map((p) => Offset(
                roofCenter.dx + (p.dx - roofCenter.dx) * 1.07,
                roofCenter.dy + (p.dy - roofCenter.dy) * 1.07,
              ))
          .toList();
      final apex = Offset(roofCenter.dx, roofCenter.dy - roofH);
      final slopes = [
        (dir: _WallDir.north, a: eaves[0], b: eaves[1], facing: _faceFacing(0, -1)),
        (dir: _WallDir.east, a: eaves[1], b: eaves[2], facing: _faceFacing(1, 0)),
        (dir: _WallDir.south, a: eaves[2], b: eaves[3], facing: _faceFacing(0, 1)),
        (dir: _WallDir.west, a: eaves[3], b: eaves[0], facing: _faceFacing(-1, 0)),
      ]..sort((x, y) => x.facing.compareTo(y.facing));

      for (final sl in slopes) {
        final slopePath = Path()
          ..moveTo(sl.a.dx, sl.a.dy)
          ..lineTo(sl.b.dx, sl.b.dy)
          ..lineTo(apex.dx, apex.dy)
          ..close();
        final rp = Paint();
        if (roofShader != null) {
          rp.shader = roofShader;
        } else {
          rp.color = const Color(0xFF6B4E38);
        }
        canvas.drawPath(slopePath, rp);
        if (roofTint.a > 0) {
          canvas.drawPath(slopePath, Paint()..color = roofTint);
        }
        final shade = _worldSunShade(sl.dir);
        if (shade < 0) {
          canvas.drawPath(
            slopePath,
            Paint()..color = Colors.black.withValues(alpha: (-shade).clamp(0.0, 0.36)),
          );
        }
        canvas.drawLine(
          sl.a,
          apex,
          Paint()
            ..color = const Color(0x8824180E)
            ..strokeWidth = 1.2 * z,
        );
      }
    } else if (roofStyle == _RoofStyle.gableX && roofH > 0.5) {
      final eaves = rc
          .map((p) => Offset(
                roofCenter.dx + (p.dx - roofCenter.dx) * 1.07,
                roofCenter.dy + (p.dy - roofCenter.dy) * 1.07,
              ))
          .toList();
      final ridgeW = Offset(
        (eaves[0].dx + eaves[3].dx) * 0.5,
        (eaves[0].dy + eaves[3].dy) * 0.5 - roofH,
      );
      final ridgeE = Offset(
        (eaves[1].dx + eaves[2].dx) * 0.5,
        (eaves[1].dy + eaves[2].dy) * 0.5 - roofH,
      );

      final roofFaces = <({double facing, void Function() draw})>[
        (
          facing: _faceFacing(-1, 0),
          draw: () {
            final p = Path()
              ..moveTo(rc[3].dx, rc[3].dy)
              ..lineTo(rc[0].dx, rc[0].dy)
              ..lineTo(ridgeW.dx, ridgeW.dy)
              ..close();
            final gp = Paint();
            if (wallShader != null) {
              gp.shader = wallShader;
            } else {
              gp.color = fallbackWall;
            }
            canvas.drawPath(p, gp);
            canvas.drawPath(p, Paint()..color = const Color(0x361A120A));
            canvas.drawPath(
              p,
              Paint()
                ..color = const Color(0x99322114)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4 * z,
            );
          }
        ),
        (
          facing: _faceFacing(1, 0),
          draw: () {
            final p = Path()
              ..moveTo(rc[1].dx, rc[1].dy)
              ..lineTo(rc[2].dx, rc[2].dy)
              ..lineTo(ridgeE.dx, ridgeE.dy)
              ..close();
            final gp = Paint();
            if (wallShader != null) {
              gp.shader = wallShader;
            } else {
              gp.color = fallbackWall;
            }
            canvas.drawPath(p, gp);
            canvas.drawPath(p, Paint()..color = const Color(0x1E1A120A));
            canvas.drawPath(
              p,
              Paint()
                ..color = const Color(0x99322114)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4 * z,
            );
          }
        ),
        (
          facing: _faceFacing(0, -1),
          draw: () {
            final p = Path()
              ..moveTo(eaves[0].dx, eaves[0].dy)
              ..lineTo(eaves[1].dx, eaves[1].dy)
              ..lineTo(ridgeE.dx, ridgeE.dy)
              ..lineTo(ridgeW.dx, ridgeW.dy)
              ..close();
            final rp = Paint();
            if (roofShader != null) {
              rp.shader = roofShader;
            } else {
              rp.color = const Color(0xFF5D4030);
            }
            canvas.drawPath(p, rp);
            if (roofTint.a > 0) canvas.drawPath(p, Paint()..color = roofTint);
            canvas.drawPath(p, Paint()..color = const Color(0x30000000));
            canvas.drawLine(
              ridgeW,
              ridgeE,
              Paint()
                ..color = const Color(0xAA2A1B10)
                ..strokeWidth = 1.8 * z,
            );
          }
        ),
        (
          facing: _faceFacing(0, 1),
          draw: () {
            final p = Path()
              ..moveTo(eaves[2].dx, eaves[2].dy)
              ..lineTo(eaves[3].dx, eaves[3].dy)
              ..lineTo(ridgeW.dx, ridgeW.dy)
              ..lineTo(ridgeE.dx, ridgeE.dy)
              ..close();
            final rp = Paint();
            if (roofShader != null) {
              rp.shader = roofShader;
            } else {
              rp.color = const Color(0xFF6B4C38);
            }
            canvas.drawPath(p, rp);
            if (roofTint.a > 0) canvas.drawPath(p, Paint()..color = roofTint);
            canvas.drawLine(
              ridgeW,
              ridgeE,
              Paint()
                ..color = const Color(0xAA2A1B10)
                ..strokeWidth = 1.8 * z,
            );
          }
        ),
      ]..sort((a, b) => a.facing.compareTo(b.facing));

      for (final f in roofFaces) {
        f.draw();
      }
    }
  }

  void _drawBuilding(
    Canvas canvas,
    Size size,
    BuildingEntity b, {
    required bool selected,
    required bool dimmed,
    required Float64List buildingTexMat,
  }) {
    final owner = sim.players[b.playerId]!;
    final palette =
        kPlayerColors[owner.config.colorIndex % kPlayerColors.length];
    final teamColor = Color(palette.primaryArgb);
    final teamAccent = Color(palette.accentArgb);
    final tex = GameTextures.instance;
    final z = camera.zoom;

    final x0 = b.tileX.toDouble();
    final y0 = b.tileY.toDouble();
    final ts = b.tileSize.toDouble();
    final x1 = x0 + ts;
    final y1 = y0 + ts;

    // 4 WORLD-FIXED corners in clockwise order: [0]=NW, [1]=NE, [2]=SE, [3]=SW
    final c = _worldCorners(x0, y0, x1, y1, size);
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

    final isTraining = b.isComplete && b.trainQueue.isNotEmpty;
    final isResearching = b.isComplete && b.activeResearch != null;
    final isWorking = isTraining || isResearching;
    final towerLv = b.type == BuildingType.tower ? owner.towerLevel : 0;

    // Subtle animated working height pulse while producing units or researching!
    final workPulse = isWorking && !dimmed
        ? (1.0 + 0.022 * math.sin(animClock * 6.8 + b.id * 0.9))
        : 1.0;
    final hFactor =
        (b.isComplete ? 1.0 : (0.22 + 0.78 * b.buildProgress)) * workPulse;

    // Soft cast shadow & weathered stone courtyard foundation pad
    canvas.drawPath(
      basePath.shift(Offset(5 * z, 5 * z)),
      Paint()..color = const Color(0x520C0E08),
    );
    final padPaint = Paint();
    if (tex.stoneWall != null) {
      padPaint.shader = _buildingShaderFor(tex.stoneWall!, buildingTexMat);
    } else {
      padPaint.color = const Color(0xFF7D7466);
    }
    canvas.drawPath(basePath, padPaint);
    canvas.drawPath(basePath, Paint()..color = const Color(0x40282118));

    // Warm golden hearth aura on courtyard when actively training or advancing Age!
    if (isWorking && !dimmed) {
      final glow = 0.55 + 0.45 * math.sin(animClock * 5.2 + b.id);
      final auraCol =
          isResearching ? const Color(0xFFFFD54F) : const Color(0xFFFFB74D);
      canvas.drawPath(
        basePath,
        Paint()..color = auraCol.withValues(alpha: 0.16 + 0.12 * glow),
      );
    }

    canvas.drawPath(
      basePath,
      Paint()
        ..color = selected
            ? const Color(0xFF69F0AE)
            : (isWorking && !dimmed
                ? const Color(0xBBFFD54F)
                : teamColor.withValues(alpha: 0.55))
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2.8 : (isWorking ? 1.9 : 1.4),
    );

    // ===== CONNECTED 3D STONE/MARBLE WALLS =====
    if (b.type == BuildingType.wall) {
      final wallH = 22.0 * z * hFactor;
      _draw3dPrism(
        canvas,
        size,
        x0: x0 + 0.08,
        y0: y0 + 0.08,
        x1: x1 - 0.08,
        y1: y1 - 0.08,
        z0: 0,
        wallH: wallH,
        roofH: 0,
        roofStyle: _RoofStyle.battlements,
        z: z,
        buildingTexMat: buildingTexMat,
        wallTex: owner.age == AgeLevel.mythic ? tex.marbleWall : tex.stoneWall,
        fallbackWall: const Color(0xFFA89F92),
        corniceColor: owner.age == AgeLevel.mythic
            ? const Color(0xFFD4A017)
            : (owner.age == AgeLevel.classical
                ? teamColor
                : const Color(0xFF7D7265)),
      );
      final connPaint = Paint()
        ..color = owner.age == AgeLevel.mythic
            ? const Color(0xFFD5CCB8)
            : const Color(0xFF8C8275)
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
      if (selected || b.hp < b.maxHp) {
        _drawHealthBar(
          canvas,
          Offset(center.dx, center.dy - wallH - 16 * z),
          32 * z,
          (b.hp / b.maxHp).clamp(0.0, 1.0),
          teamColor,
        );
      }
      if (dimmed) {
        canvas.drawPath(basePath, Paint()..color = const Color(0x550D121C));
      }
      return;
    }

    // ===== COMPOSITE DEPTH-SORTED TRUE 360° 3D BUILDING PARTS =====
    final parts = <({double depth, void Function() draw})>[];
    void addPart(double wx, double wy, double bias, void Function() draw) {
      parts.add((depth: camera.depthOf(wx, wy) + bias, draw: draw));
    }

    double topWorldH = 56.0;
    final bool isClassical = owner.age.index >= AgeLevel.classical.index;
    final bool isMythic = owner.age == AgeLevel.mythic;

    void drawArchedDoor(Offset a, Offset bPt, double h, {bool glowing = false}) {
      final w = (bPt - a).distance;
      if (w < 6 * z) return;
      final mid = Offset((a.dx + bPt.dx) * 0.5, (a.dy + bPt.dy) * 0.5 - h * 0.27);
      final dw = math.min(w * 0.30, 12 * z);
      final dh = h * 0.52;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromCenter(center: mid, width: dw + 2.5 * z, height: dh + 2.0 * z),
          topLeft: Radius.circular(6 * z),
          topRight: Radius.circular(6 * z),
        ),
        Paint()..color = const Color(0xFF4A433A),
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromCenter(center: mid, width: dw, height: dh),
          topLeft: Radius.circular(5 * z),
          topRight: Radius.circular(5 * z),
        ),
        Paint()
          ..color = glowing
              ? Color.lerp(
                  const Color(0xFFE65100),
                  const Color(0xFFFFD54F),
                  0.6 + 0.4 * math.sin(animClock * 7.5 + b.id),
                )!
              : const Color(0xFF2D1C12),
      );
    }

    void drawWindows(Offset a, Offset bPt, double h, {int count = 2, bool lit = false}) {
      final w = (bPt - a).distance;
      if (w < 10 * z) return;
      for (int i = 0; i < count; i++) {
        final t = count == 1 ? 0.5 : (0.28 + i * 0.44);
        final pos = Offset(
          a.dx + (bPt.dx - a.dx) * t,
          a.dy + (bPt.dy - a.dy) * t - h * 0.55,
        );
        final winW = math.min(w * 0.16, 6.5 * z);
        final winH = math.min(h * 0.28, 7.5 * z);
        final rect = Rect.fromCenter(center: pos, width: winW, height: winH);
        canvas.drawRect(
          rect,
          Paint()
            ..color = lit
                ? const Color(0xFFFFCA28)
                : const Color(0xFF2B2825),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..color = const Color(0xFF5C3E24)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * z,
        );
      }
    }

    switch (b.type) {
      case BuildingType.townCenter:
        if (!isClassical) {
          // EDAD I (ARCAICA): Authentic Medieval Half-Timbered Great Hall + Front Porch Wing + Stone Chimney
          topWorldH = 66.0;
          // Stone foundation plinth
          addPart(x0 + 1.5, y0 + 1.5, -0.5, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.22,
              y0: y0 + 0.22,
              x1: x1 - 0.22,
              y1: y1 - 0.22,
              z0: 0,
              wallH: 9.0 * z * hFactor,
              roofH: 0,
              roofStyle: _RoofStyle.flat,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.stoneWall,
              fallbackWall: const Color(0xFF7D7466),
            );
          });
          // Main Great Hall body with dark shingle A-frame gable roof
          addPart(x0 + 1.5, y0 + 1.25, 0.0, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.30,
              y0: y0 + 0.32,
              x1: x1 - 0.30,
              y1: y1 - 0.68,
              z0: 9.0 * z * hFactor,
              wallH: 27.0 * z * hFactor,
              roofH: 24.0 * z * hFactor,
              roofStyle: _RoofStyle.gableX,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.plasterTimber,
              fallbackWall: const Color(0xFFCBBBA0),
              roofTex: tex.shingleRoof,
              corniceColor: const Color(0xFF5A3D24),
              onWallFace: (dir, a, bPt, h) {
                if (dir == _WallDir.south) {
                  drawArchedDoor(a, bPt, h, glowing: isWorking);
                } else {
                  drawWindows(a, bPt, h, count: 2, lit: isWorking);
                }
              },
            );
          });
          // Front South Entrance Porch Wing with glowing doorway
          addPart(x0 + 1.5, y1 - 0.42, 0.2, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.92,
              y0: y1 - 0.85,
              x1: x1 - 0.92,
              y1: y1 - 0.16,
              z0: 4.0 * z * hFactor,
              wallH: 20.0 * z * hFactor,
              roofH: 13.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.plasterTimber,
              fallbackWall: const Color(0xFFCBBBA0),
              roofTex: tex.shingleRoof,
              onWallFace: (dir, a, bPt, h) {
                if (dir == _WallDir.south) {
                  drawArchedDoor(a, bPt, h, glowing: isWorking);
                } else {
                  drawWindows(a, bPt, h, count: 1, lit: isWorking);
                }
              },
            );
          });
          // Tall 3D Stone Chimney on NE corner puffing living smoke!
          addPart(x1 - 0.55, y0 + 0.55, 0.35, () {
            final chimBaseZ = 34.0 * z * hFactor;
            final chimH = 18.0 * z * hFactor;
            _draw3dPrism(
              canvas,
              size,
              x0: x1 - 0.72,
              y0: y0 + 0.36,
              x1: x1 - 0.36,
              y1: y0 + 0.72,
              z0: chimBaseZ,
              wallH: chimH,
              roofH: 0,
              roofStyle: _RoofStyle.flat,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.stoneWall,
              fallbackWall: const Color(0xFF6B655D),
            );
            if (b.isComplete && !dimmed) {
              final chimTop = camera.worldToScreen(x1 - 0.54, y0 + 0.54, size);
              _drawChimneySmoke(
                canvas,
                Offset(chimTop.dx, chimTop.dy - chimBaseZ - chimH),
                z,
                b.id,
                active: isWorking,
                puffs: isWorking ? 4 : 2,
              );
            }
          });
        } else if (!isMythic) {
          // EDAD II (CLÁSICA): Fortified Stone Manor with Central Square Keep Tower + Twin Wings!
          topWorldH = 82.0;
          // Stone courtyard foundation
          addPart(x0 + 1.5, y0 + 1.5, -0.5, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.16,
              y0: y0 + 0.16,
              x1: x1 - 0.16,
              y1: y1 - 0.16,
              z0: 0,
              wallH: 10.0 * z * hFactor,
              roofH: 0,
              roofStyle: _RoofStyle.flat,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.stoneWall,
              fallbackWall: const Color(0xFF8C8478),
            );
          });
          // West & East Flanking Wings
          addPart(x0 + 0.72, y0 + 1.5, 0.0, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.24,
              y0: y0 + 0.45,
              x1: x0 + 1.25,
              y1: y1 - 0.45,
              z0: 10.0 * z * hFactor,
              wallH: 25.0 * z * hFactor,
              roofH: 17.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.plasterTimber,
              fallbackWall: const Color(0xFFD5C8B0),
              roofTex: tex.terracottaRoof,
              roofTint: const Color(0x383A2212),
              onWallFace: (dir, a, bPt, h) =>
                  drawWindows(a, bPt, h, count: 2, lit: isWorking),
            );
          });
          addPart(x1 - 0.72, y0 + 1.5, 0.0, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x1 - 1.25,
              y0: y0 + 0.45,
              x1: x1 - 0.24,
              y1: y1 - 0.45,
              z0: 10.0 * z * hFactor,
              wallH: 25.0 * z * hFactor,
              roofH: 17.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.plasterTimber,
              fallbackWall: const Color(0xFFD5C8B0),
              roofTex: tex.terracottaRoof,
              roofTint: const Color(0x383A2212),
              onWallFace: (dir, a, bPt, h) =>
                  drawWindows(a, bPt, h, count: 2, lit: isWorking),
            );
          });
          // Towering Central Square Stone Keep!
          addPart(x0 + 1.5, y0 + 1.5, 0.2, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.85,
              y0: y0 + 0.75,
              x1: x1 - 0.85,
              y1: y1 - 0.75,
              z0: 10.0 * z * hFactor,
              wallH: 42.0 * z * hFactor,
              roofH: 22.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.marbleWall,
              fallbackWall: const Color(0xFFBEB6A8),
              roofTex: tex.shingleRoof,
              corniceColor: const Color(0xFFD7C8AA),
              onWallFace: (dir, a, bPt, h) {
                if (dir == _WallDir.south) {
                  drawArchedDoor(a, bPt, h * 0.75, glowing: isWorking);
                } else {
                  drawWindows(a, bPt, h, count: 2, lit: isWorking);
                }
              },
            );
          });
          // Stone Chimney on East Wing
          addPart(x1 - 0.45, y0 + 0.75, 0.35, () {
            final chimZ = 34.0 * z * hFactor;
            final chimH = 16.0 * z * hFactor;
            _draw3dPrism(
              canvas,
              size,
              x0: x1 - 0.62,
              y0: y0 + 0.56,
              x1: x1 - 0.32,
              y1: y0 + 0.86,
              z0: chimZ,
              wallH: chimH,
              roofH: 0,
              roofStyle: _RoofStyle.flat,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.stoneWall,
              fallbackWall: const Color(0xFF70695F),
            );
            if (b.isComplete && !dimmed) {
              final chimTop = camera.worldToScreen(x1 - 0.47, y0 + 0.71, size);
              _drawChimneySmoke(
                canvas,
                Offset(chimTop.dx, chimTop.dy - chimZ - chimH),
                z,
                b.id,
                active: isWorking,
                puffs: isWorking ? 4 : 2,
              );
            }
          });
        } else {
          // EDAD III (MÍTICA): Grand 3D Stone Castle Citadel with 4 Corner Turrets + Gilded Keep + Braziers!
          topWorldH = 92.0;
          // Main Crenelated Curtain Wall Keep Base
          addPart(x0 + 1.5, y0 + 1.5, -0.1, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.32,
              y0: y0 + 0.32,
              x1: x1 - 0.32,
              y1: y1 - 0.32,
              z0: 0,
              wallH: 30.0 * z * hFactor,
              roofH: 0,
              roofStyle: _RoofStyle.battlements,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.marbleWall,
              fallbackWall: const Color(0xFFD5CCB8),
              corniceColor: const Color(0xFFD4A017),
              goldPilasters: true,
              onWallFace: (dir, a, bPt, h) {
                if (dir == _WallDir.south) {
                  drawArchedDoor(a, bPt, h, glowing: isWorking);
                  if (b.isComplete && !dimmed) {
                    _drawFlameBrazier(
                      canvas,
                      Offset.lerp(a, bPt, 0.16)!.translate(0, -4 * z),
                      z * 0.95,
                      b.id,
                    );
                    _drawFlameBrazier(
                      canvas,
                      Offset.lerp(a, bPt, 0.84)!.translate(0, -4 * z),
                      z * 0.95,
                      b.id + 5,
                    );
                  }
                } else {
                  drawWindows(a, bPt, h, count: 2, lit: isWorking);
                }
              },
            );
          });
          // 4 True 3D Corner Castle Turrets (depth-sorted cleanly at ANY 360° angle!)
          for (final corner in const [
            [0.14, 0.14],
            [2.26, 0.14],
            [2.26, 2.26],
            [0.14, 2.26],
          ]) {
            final tx0 = x0 + corner[0];
            final ty0 = y0 + corner[1];
            addPart(tx0 + 0.3, ty0 + 0.3, 0.05, () {
              _draw3dPrism(
                canvas,
                size,
                x0: tx0,
                y0: ty0,
                x1: tx0 + 0.60,
                y1: ty0 + 0.60,
                z0: 0,
                wallH: 44.0 * z * hFactor,
                roofH: 18.0 * z * hFactor,
                roofStyle: _RoofStyle.pyramid,
                z: z,
        buildingTexMat: buildingTexMat,
                wallTex: tex.marbleWall,
                fallbackWall: const Color(0xFFD5CCB8),
                roofTex: tex.goldRoof,
                roofTint: teamColor.withValues(alpha: 0.28),
                corniceColor: const Color(0xFFFFD54F),
              );
            });
          }
          // Towering Central Gilded Citadel Keep
          addPart(x0 + 1.5, y0 + 1.5, 0.25, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.92,
              y0: y0 + 0.92,
              x1: x1 - 0.92,
              y1: y1 - 0.92,
              z0: 28.0 * z * hFactor,
              wallH: 30.0 * z * hFactor,
              roofH: 26.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.marbleWall,
              fallbackWall: const Color(0xFFE5DAC4),
              roofTex: tex.goldRoof,
              corniceColor: const Color(0xFFFFD54F),
              goldPilasters: true,
              onWallFace: (dir, a, bPt, h) =>
                  drawWindows(a, bPt, h, count: 1, lit: true),
            );
          });
        }

      case BuildingType.house:
        topWorldH = isClassical ? 58.0 : 44.0;
        addPart(x0 + 1.0, y0 + 1.0, -0.2, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.24,
            y0: y0 + 0.26,
            x1: x1 - 0.24,
            y1: y1 - 0.26,
            z0: 0,
            wallH: (isClassical ? 22.0 : 20.0) * z * hFactor,
            roofH: (isClassical ? 14.0 : 18.0) * z * hFactor,
            roofStyle: _RoofStyle.gableX,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: isClassical ? tex.stoneWall : tex.plasterTimber,
            fallbackWall: const Color(0xFFCBBBA0),
            roofTex: isMythic ? tex.goldRoof : tex.shingleRoof,
            roofTint: isClassical && !isMythic
                ? const Color(0x2A8A3520)
                : const Color(0x00000000),
            corniceColor: isMythic ? const Color(0xFFD4A017) : const Color(0xFF5A3D24),
            onWallFace: (dir, a, bPt, h) {
              if (dir == _WallDir.south) {
                drawArchedDoor(a, bPt, h);
              } else {
                drawWindows(a, bPt, h, count: 1);
              }
            },
          );
        });
        if (isClassical) {
          // Upgraded 2nd-story timber turret dormer!
          addPart(x0 + 1.0, y0 + 0.85, 0.15, () {
            _draw3dPrism(
              canvas,
              size,
              x0: x0 + 0.56,
              y0: y0 + 0.45,
              x1: x1 - 0.56,
              y1: y1 - 0.72,
              z0: 21.0 * z * hFactor,
              wallH: 15.0 * z * hFactor,
              roofH: 14.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: tex.plasterTimber,
              fallbackWall: const Color(0xFFD8C8AE),
              roofTex: isMythic ? tex.goldRoof : tex.shingleRoof,
              onWallFace: (dir, a, bPt, h) => drawWindows(a, bPt, h, count: 1),
            );
          });
        }
        // Cozy stone chimney with wispy hearth smoke
        addPart(x1 - 0.44, y0 + 0.44, 0.3, () {
          final chimZ = 22.0 * z * hFactor;
          final chimH = 12.0 * z * hFactor;
          _draw3dPrism(
            canvas,
            size,
            x0: x1 - 0.56,
            y0: y0 + 0.34,
            x1: x1 - 0.34,
            y1: y0 + 0.56,
            z0: chimZ,
            wallH: chimH,
            roofH: 0,
            roofStyle: _RoofStyle.flat,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: tex.stoneWall,
            fallbackWall: const Color(0xFF6B655D),
          );
          if (b.isComplete && !dimmed) {
            final top = camera.worldToScreen(x1 - 0.45, y0 + 0.45, size);
            _drawChimneySmoke(
              canvas,
              Offset(top.dx, top.dy - chimZ - chimH),
              z * 0.78,
              b.id,
              active: false,
              puffs: 2,
            );
          }
        });

      case BuildingType.barracks:
        topWorldH = 60.0;
        // Main fortified stone barracks hall
        addPart(x0 + 1.0, y0 + 0.95, 0.0, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.22,
            y0: y0 + 0.24,
            x1: x1 - 0.22,
            y1: y1 - 0.32,
            z0: 0,
            wallH: 29.0 * z * hFactor,
            roofH: 15.0 * z * hFactor,
            roofStyle: _RoofStyle.gableX,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: isMythic ? tex.marbleWall : tex.stoneWall,
            fallbackWall: const Color(0xFF9C9385),
            roofTex: isMythic ? tex.goldRoof : tex.shingleRoof,
            roofTint: isMythic
                ? const Color(0x00000000)
                : const Color(0x366B1A14),
            corniceColor: isMythic ? const Color(0xFFD4A017) : const Color(0xFF7B7064),
            goldPilasters: isMythic,
            onWallFace: (dir, a, bPt, h) {
              if (dir == _WallDir.south) {
                drawArchedDoor(a, bPt, h, glowing: isWorking);
                // Faction war shield emblem above barracks gate!
                final sh = Offset(
                  (a.dx + bPt.dx) * 0.5,
                  (a.dy + bPt.dy) * 0.5 - h * 0.72,
                );
                canvas.drawCircle(sh, 5.5 * z, Paint()..color = const Color(0xFFFFD54F));
                canvas.drawCircle(sh, 3.6 * z, Paint()..color = teamColor);
              } else {
                drawWindows(a, bPt, h, count: 2);
              }
            },
          );
        });
        // Twin front flanking stone watch-turrets!
        for (final tx in [x0 + 0.14, x1 - 0.62]) {
          addPart(tx + 0.24, y1 - 0.34, 0.15, () {
            _draw3dPrism(
              canvas,
              size,
              x0: tx,
              y0: y1 - 0.58,
              x1: tx + 0.48,
              y1: y1 - 0.12,
              z0: 0,
              wallH: 36.0 * z * hFactor,
              roofH: 12.0 * z * hFactor,
              roofStyle: _RoofStyle.pyramid,
              z: z,
        buildingTexMat: buildingTexMat,
              wallTex: isMythic ? tex.marbleWall : tex.stoneWall,
              fallbackWall: const Color(0xFF8C8478),
              roofTex: isMythic ? tex.goldRoof : tex.shingleRoof,
              corniceColor: isMythic ? const Color(0xFFFFD54F) : null,
            );
          });
        }
        if (b.isComplete && isMythic && !dimmed) {
          addPart(x0 + 1.0, y1 - 0.12, 0.3, () {
            final p = camera.worldToScreen(x0 + 1.0, y1 - 0.12, size);
            _drawFlameBrazier(canvas, Offset(p.dx, p.dy - 6 * z), z * 0.85, b.id);
          });
        }

      case BuildingType.archeryRange:
        topWorldH = 54.0;
        // Timber-and-stone shooting pavilion
        addPart(x0 + 1.0, y0 + 1.0, 0.0, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.24,
            y0: y0 + 0.30,
            x1: x1 - 0.24,
            y1: y1 - 0.30,
            z0: 0,
            wallH: 24.0 * z * hFactor,
            roofH: 16.0 * z * hFactor,
            roofStyle: _RoofStyle.gableX,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: isClassical ? tex.stoneWall : tex.plasterTimber,
            fallbackWall: const Color(0xFFCBBBA0),
            roofTex: tex.shingleRoof,
            roofTint: isMythic ? const Color(0x36D4A017) : const Color(0x308B7336),
            corniceColor: isMythic ? const Color(0xFFD4A017) : const Color(0xFF5A3D24),
            onWallFace: (dir, a, bPt, h) {
              if (dir == _WallDir.south) {
                drawArchedDoor(a, bPt, h, glowing: isWorking);
              } else if (dir == _WallDir.east) {
                // Bullseye archery target mounted on the range wall!
                final tPos = Offset(
                  (a.dx + bPt.dx) * 0.5,
                  (a.dy + bPt.dy) * 0.5 - h * 0.48,
                );
                canvas.drawCircle(tPos, 6.2 * z, Paint()..color = const Color(0xFFF5EFE0));
                canvas.drawCircle(tPos, 4.1 * z, Paint()..color = const Color(0xFFC62828));
                canvas.drawCircle(tPos, 1.8 * z, Paint()..color = const Color(0xFFFFD54F));
              } else {
                drawWindows(a, bPt, h, count: 1);
              }
            },
          );
        });
        // Timber watch-post corner tower
        addPart(x0 + 0.38, y0 + 0.38, 0.15, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.16,
            y0: y0 + 0.16,
            x1: x0 + 0.66,
            y1: y0 + 0.66,
            z0: 0,
            wallH: 36.0 * z * hFactor,
            roofH: 12.0 * z * hFactor,
            roofStyle: _RoofStyle.pyramid,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: tex.woodTimber,
            fallbackWall: const Color(0xFF6D4C34),
            roofTex: tex.shingleRoof,
          );
        });

      case BuildingType.blacksmith:
        topWorldH = 56.0;
        // Dark weathered stone forge workshop
        addPart(x0 + 1.0, y0 + 1.0, 0.0, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.24,
            y0: y0 + 0.24,
            x1: x1 - 0.24,
            y1: y1 - 0.24,
            z0: 0,
            wallH: 25.0 * z * hFactor,
            roofH: 15.0 * z * hFactor,
            roofStyle: _RoofStyle.gableX,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: tex.stoneWall,
            fallbackWall: const Color(0xFF70695F),
            roofTex: tex.shingleRoof,
            roofTint: const Color(0x55221B16),
            corniceColor: isMythic ? const Color(0xFFD4A017) : const Color(0xFF4A423D),
            onWallFace: (dir, a, bPt, h) {
              if (dir == _WallDir.south) {
                // Blazing orange forge furnace hearth!
                drawArchedDoor(a, bPt, h, glowing: true);
                if (b.isComplete && !dimmed) {
                  final hearth = Offset(
                    (a.dx + bPt.dx) * 0.5,
                    (a.dy + bPt.dy) * 0.5 - h * 0.24,
                  );
                  _drawWorkingSparks(
                    canvas,
                    hearth,
                    z,
                    b.id + 11,
                    sparkColor: const Color(0xFFFFAB40),
                    count: isWorking ? 6 : 3,
                    spreadX: 11.0,
                    height: 22.0,
                  );
                }
              } else {
                drawWindows(a, bPt, h, count: 1, lit: true);
              }
            },
          );
        });
        // Tall 3D Stone Forge Chimney billowing smoke!
        addPart(x1 - 0.45, y0 + 0.45, 0.25, () {
          final chimZ = 24.0 * z * hFactor;
          final chimH = 22.0 * z * hFactor;
          _draw3dPrism(
            canvas,
            size,
            x0: x1 - 0.62,
            y0: y0 + 0.26,
            x1: x1 - 0.26,
            y1: y0 + 0.62,
            z0: chimZ,
            wallH: chimH,
            roofH: 0,
            roofStyle: _RoofStyle.flat,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: tex.stoneWall,
            fallbackWall: const Color(0xFF565049),
          );
          if (b.isComplete && !dimmed) {
            final top = camera.worldToScreen(x1 - 0.44, y0 + 0.44, size);
            _drawChimneySmoke(
              canvas,
              Offset(top.dx, top.dy - chimZ - chimH),
              z,
              b.id,
              active: true,
              puffs: 4,
            );
          }
        });

      case BuildingType.tower:
        final shaftH = (44.0 + towerLv * 12.0) * z * hFactor;
        topWorldH = 72.0 + towerLv * 14.0;
        // Stone plinth base
        addPart(x0 + 0.5, y0 + 0.5, -0.2, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.14,
            y0: y0 + 0.14,
            x1: x1 - 0.14,
            y1: y1 - 0.14,
            z0: 0,
            wallH: 10.0 * z * hFactor,
            roofH: 0,
            roofStyle: _RoofStyle.flat,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: towerLv >= 2 ? tex.marbleWall : tex.stoneWall,
            fallbackWall: const Color(0xFF7D7466),
          );
        });
        // Tall tower shaft (Timber lv0 -> Stone lv1 -> Limestone/Gold lv2)
        addPart(x0 + 0.5, y0 + 0.5, 0.0, () {
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.24,
            y0: y0 + 0.24,
            x1: x1 - 0.24,
            y1: y1 - 0.24,
            z0: 10.0 * z * hFactor,
            wallH: shaftH,
            roofH: 0,
            roofStyle: _RoofStyle.flat,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: towerLv == 0
                ? tex.woodTimber
                : (towerLv >= 2 ? tex.marbleWall : tex.stoneWall),
            fallbackWall: const Color(0xFF8C8478),
            corniceColor: towerLv >= 1 ? const Color(0xFFD4A017) : null,
            goldPilasters: towerLv >= 2,
            onWallFace: (dir, a, bPt, h) {
              // Arrow slit on every visible face!
              final slit = Offset(
                (a.dx + bPt.dx) * 0.5,
                (a.dy + bPt.dy) * 0.5 - h * 0.55,
              );
              canvas.drawRect(
                Rect.fromCenter(center: slit, width: 2.6 * z, height: 10 * z),
                Paint()..color = const Color(0xFF1D1A17),
              );
            },
          );
        });
        // Overhanging upper watch-gallery & pyramidal roof!
        addPart(x0 + 0.5, y0 + 0.5, 0.2, () {
          final galZ = 10.0 * z * hFactor + shaftH;
          _draw3dPrism(
            canvas,
            size,
            x0: x0 + 0.14,
            y0: y0 + 0.14,
            x1: x1 - 0.14,
            y1: y1 - 0.14,
            z0: galZ,
            wallH: 10.0 * z * hFactor,
            roofH: 18.0 * z * hFactor,
            roofStyle: towerLv >= 2 ? _RoofStyle.battlements : _RoofStyle.pyramid,
            z: z,
        buildingTexMat: buildingTexMat,
            wallTex: towerLv == 0
                ? tex.woodTimber
                : (towerLv >= 2 ? tex.marbleWall : tex.stoneWall),
            fallbackWall: const Color(0xFF8C8478),
            roofTex: towerLv >= 2 ? tex.goldRoof : tex.shingleRoof,
            roofTint: towerLv == 1
                ? teamColor.withValues(alpha: 0.35)
                : const Color(0x00000000),
            corniceColor: towerLv >= 1 ? const Color(0xFFFFD54F) : const Color(0xFF5A3D24),
          );
        });

      case BuildingType.wall:
        break;
    }

    // Draw all 3D architectural parts sorted back-to-front by true world depth!
    parts.sort((a, b) => a.depth.compareTo(b.depth));
    for (final p in parts) {
      p.draw();
    }

    // ===== CROWN BANNERS, TRAINING SPARKS, AGE BEACON & CONSTRUCTION SCAFFOLDING =====
    final crownPos = Offset(center.dx, center.dy - topWorldH * z * hFactor);

    if (b.isComplete && !dimmed) {
      if (b.type == BuildingType.tower && towerLv >= 2) {
        _drawFlameBrazier(canvas, Offset(crownPos.dx, crownPos.dy + 6 * z), z * 1.25, b.id);
      } else if (b.type == BuildingType.tower) {
        _drawBanner(canvas, crownPos, z * 0.9, teamColor, teamAccent);
        _drawFlameBrazier(
          canvas,
          Offset(crownPos.dx - 7 * z, crownPos.dy + 14 * z),
          z * 0.55,
          b.id,
        );
      } else {
        _drawBanner(
          canvas,
          crownPos,
          z * (b.type == BuildingType.townCenter ? 1.15 : 0.88),
          teamColor,
          teamAccent,
        );
      }

      // Rising golden training sparks while producing units or researching!
      if (isWorking) {
        _drawWorkingSparks(
          canvas,
          Offset(center.dx, center.dy - 14 * z),
          z,
          b.id,
          sparkColor: isResearching
              ? const Color(0xFFFFF176)
              : const Color(0xFFFFD54F),
          count: isResearching ? 7 : 5,
          spreadX: ts * 14.0,
          height: topWorldH * 0.72,
        );
      }

      // Shimmering Golden Age-Advance Light Beacon rising from the Town Center!
      if (isResearching && b.type == BuildingType.townCenter) {
        final beamPulse = 0.6 + 0.4 * math.sin(animClock * 4.5);
        final beamRect = Rect.fromLTRB(
          center.dx - 38 * z,
          crownPos.dy - 54 * z,
          center.dx + 38 * z,
          center.dy + 4 * z,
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
    }

    // Timber construction scaffolding & build progress bar while under construction
    if (!b.isComplete) {
      final scafPaint = Paint()
        ..color = const Color(0xFF6D4C30)
        ..strokeWidth = 2.0 * z;
      final scafH = 28.0 * z;
      for (final corner in c) {
        canvas.drawLine(corner, Offset(corner.dx, corner.dy - scafH), scafPaint);
      }
      if (!dimmed) {
        _drawWorkingSparks(
          canvas,
          Offset(center.dx, center.dy - 12 * z),
          z,
          b.id,
          sparkColor: const Color(0xFFFFE082),
          count: 3,
          spreadX: ts * 12.0,
          height: 18.0,
        );
      }
      _drawProgressBar(
        canvas,
        Offset(center.dx, crownPos.dy - 12 * z),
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
        Offset(center.dx, crownPos.dy - 18 * z),
        36 * z,
        prog,
        const Color(0xFFFFD54F),
      );
    }

    if (selected || b.hp < b.maxHp) {
      _drawHealthBar(
        canvas,
        Offset(center.dx, crownPos.dy - 10 * z),
        42 * z,
        (b.hp / b.maxHp).clamp(0.0, 1.0),
        teamColor,
      );
    }

    if (dimmed) {
      canvas.drawPath(basePath, Paint()..color = const Color(0x550D121C));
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

    final outer = Path()
      ..moveTo(c[0].dx, c[0].dy)
      ..lineTo(c[1].dx, c[1].dy)
      ..lineTo(c[2].dx, c[2].dy)
      ..lineTo(c[3].dx, c[3].dy)
      ..close();

    final double labelTopY = center.dy - wallH - roofH - 22 * z;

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
    final shroudPath = Path();
    for (int ty = bounds.minY; ty <= bounds.maxY; ty++) {
      for (int tx = bounds.minX; tx <= bounds.maxX; tx++) {
        if (fog[sim.map.index(tx, ty)] != 1) continue;
        final pts = _worldCorners(
          tx.toDouble(),
          ty.toDouble(),
          tx + 1.0,
          ty + 1.0,
          size,
        );
        _addExpandedQuad(shroudPath, pts, 0.5);
      }
    }
    canvas.drawPath(shroudPath, Paint()..color = const Color(0x6E0B101A));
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
  bool shouldRepaint(covariant IsoWorldPainter oldDelegate) => false;
}

class _DrawableItem {
  final double depth;
  final void Function(Canvas canvas) draw;
  _DrawableItem({required this.depth, required this.draw});
}

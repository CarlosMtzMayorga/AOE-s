/// GPU-cached procedural painterly texture atlas (128x128 seamless tileable ui.Images)
/// baked once at startup via Skia/Impeller PictureRecorder for rich 60 FPS textured visuals.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class GameTextures {
  static final GameTextures instance = GameTextures._();
  GameTextures._();

  bool _loaded = false;
  Future<void>? _loadingFuture;

  bool get isLoaded => _loaded;

  ui.Image? grass;
  ui.Image? grassLush;
  ui.Image? dirt;
  ui.Image? sand;
  ui.Image? water;
  ui.Image? shallowWater;
  ui.Image? cliffRock;
  ui.Image? stoneWall;
  ui.Image? marbleWall;
  ui.Image? plasterTimber;
  ui.Image? terracottaRoof;
  ui.Image? goldRoof;

  // Pre-rendered 3D isometric unit sprites (8-dir animated Blender sheets + 3D Cavalry)
  ui.Image? villagerSheet;
  ui.Image? infantrySheet;
  ui.Image? archerSheet;
  ui.Image? mythicSheet;
  ui.Image? cavalrySprite;

  // Pre-rendered 3D isometric world sprites (4-angle Town Centers & Houses + buildings + nature)
  final List<ui.Image?> tcArchaicAngles = <ui.Image?>[null, null, null, null];
  final List<ui.Image?> tcClassicalAngles = <ui.Image?>[null, null, null, null];
  ui.Image? tcCastle;
  final List<ui.Image?> houseAngles = <ui.Image?>[null, null, null, null];
  final List<ui.Image?> houseUpgAngles = <ui.Image?>[null, null, null, null];
  ui.Image? barracksSprite;
  ui.Image? archerySprite;
  ui.Image? blacksmithSprite;
  ui.Image? towerWoodSprite;
  ui.Image? towerStoneSprite;
  final List<ui.Image?> treeSprites = <ui.Image?>[null, null, null, null];
  ui.Image? bushSprite;
  ui.Image? goldRockSprite;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    _loadingFuture ??= _bakeAll();
    return _loadingFuture!;
  }

  Future<void> _bakeAll() async {
    try {
      // Natural warm olive-meadow grass palette tuned to match our photorealistic 3D sprites
      grass = await _bakeGrass(
        baseA: const Color(0xFF6F8442),
        baseB: const Color(0xFF607438),
        bladeLight: const Color(0xFF889C52),
        bladeDark: const Color(0xFF475A28),
        seed: 101,
      );
      grassLush = await _bakeGrass(
        baseA: const Color(0xFF546D33),
        baseB: const Color(0xFF465E29),
        bladeLight: const Color(0xFF6D8743),
        bladeDark: const Color(0xFF33471E),
        seed: 202,
      );
      dirt = await _bakeDirt(seed: 303);
      sand = await _bakeSand(seed: 404);
      water = await _bakeWater(deep: true, seed: 505);
      shallowWater = await _bakeWater(deep: false, seed: 606);
      cliffRock = await _bakeCliffRock(seed: 707);
      stoneWall = await _bakeStoneMasonry(marble: false, seed: 808);
      marbleWall = await _bakeStoneMasonry(marble: true, seed: 909);
      plasterTimber = await _bakePlasterTimber(seed: 1010);
      terracottaRoof = await _bakeRoofTiles(gold: false, seed: 1111);
      goldRoof = await _bakeRoofTiles(gold: true, seed: 1212);

      // Load 3D-rendered isometric unit sprite sheets
      villagerSheet = await _loadAssetImage('assets/images/units/villager_sheet.png');
      infantrySheet = await _loadAssetImage('assets/images/units/infantry_sheet.png');
      archerSheet = await _loadAssetImage('assets/images/units/archer_sheet.png');
      mythicSheet = await _loadAssetImage('assets/images/units/mythic_sheet.png');
      cavalrySprite = await _loadAssetImage('assets/images/units/cavalry.png');

      // Load 4-angle 3D Town Centers & Houses + single-angle buildings + nature
      for (int q = 0; q < 4; q++) {
        tcArchaicAngles[q] = await _loadAssetImage('assets/images/world/tc_archaic_$q.png');
        tcClassicalAngles[q] = await _loadAssetImage('assets/images/world/tc_classical_$q.png');
        houseAngles[q] = await _loadAssetImage('assets/images/world/house_$q.png');
        houseUpgAngles[q] = await _loadAssetImage('assets/images/world/house_upg_$q.png');
      }
      tcCastle = await _loadAssetImage('assets/images/world/tc_castle.png');
      barracksSprite = await _loadAssetImage('assets/images/world/barracks.png');
      archerySprite = await _loadAssetImage('assets/images/world/archery.png');
      blacksmithSprite = await _loadAssetImage('assets/images/world/blacksmith.png');
      towerWoodSprite = await _loadAssetImage('assets/images/world/tower_wood.png');
      towerStoneSprite = await _loadAssetImage('assets/images/world/tower_stone.png');
      treeSprites[0] = await _loadAssetImage('assets/images/world/tree_0.png');
      treeSprites[1] = await _loadAssetImage('assets/images/world/tree_1.png');
      treeSprites[2] = await _loadAssetImage('assets/images/world/tree_2.png');
      treeSprites[3] = await _loadAssetImage('assets/images/world/tree_3.png');
      bushSprite = await _loadAssetImage('assets/images/world/bush.png');
      goldRockSprite = await _loadAssetImage('assets/images/world/gold_rock.png');

      _loaded = true;
    } catch (_) {
      // Safe fallback in headless tests if GPU image baking is unavailable
    }
  }

  static Future<ui.Image?> _loadAssetImage(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  /// Creates a tiled ImageShader transformed by [matrix4].
  static ui.ImageShader shaderFor(ui.Image img, Float64List matrix4) {
    return ui.ImageShader(
      img,
      TileMode.repeated,
      TileMode.repeated,
      matrix4,
    );
  }

  static Future<ui.Image> _record(
    int size,
    void Function(Canvas canvas, double s) draw,
  ) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()));
    draw(canvas, size.toDouble());
    final picture = recorder.endRecording();
    return picture.toImage(size, size);
  }

  static Future<ui.Image> _bakeGrass({
    required Color baseA,
    required Color baseB,
    required Color bladeLight,
    required Color bladeDark,
    required int seed,
  }) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      canvas.drawRect(Rect.fromLTWH(0, 0, s, s), Paint()..color = baseA);

      // Soft organic mossy mottling patches (wrapped across tile edges for seamlessness!)
      for (int i = 0; i < 42; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final r = 8 + rng.nextDouble() * 18;
        final p = Paint()
          ..color = (i.isEven ? baseB : bladeLight).withValues(alpha: 0.24);
        _drawWrappedCircle(canvas, s, x, y, r, p);
      }

      // Painterly grass blade clusters
      for (int i = 0; i < 240; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final h = 3.5 + rng.nextDouble() * 5.0;
        final lean = (rng.nextDouble() - 0.5) * 4.0;
        final p = Paint()
          ..color = (rng.nextBool() ? bladeLight : bladeDark)
              .withValues(alpha: 0.42)
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(x, y), Offset(x + lean, y - h), p);
      }

      // Tiny sunlit dry-grass / wildflower flecks
      for (int i = 0; i < 22; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        canvas.drawCircle(
          Offset(x, y),
          1.1,
          Paint()..color = const Color(0x55FFF59D),
        );
      }
    });
  }

  static Future<ui.Image> _bakeDirt({required int seed}) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      canvas.drawRect(
          Rect.fromLTWH(0, 0, s, s), Paint()..color = const Color(0xFFAE8E5E));
      for (int i = 0; i < 55; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final r = 5 + rng.nextDouble() * 14;
        final c = rng.nextBool()
            ? const Color(0xFF987849)
            : const Color(0xFFC2A472);
        _drawWrappedCircle(
            canvas, s, x, y, r, Paint()..color = c.withValues(alpha: 0.3));
      }
      // Earth grit & small pebbles
      for (int i = 0; i < 160; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final r = 0.8 + rng.nextDouble() * 1.8;
        final c = rng.nextBool()
            ? const Color(0x556D5233)
            : const Color(0x55DEC69A);
        canvas.drawCircle(Offset(x, y), r, Paint()..color = c);
      }
    });
  }

  static Future<ui.Image> _bakeSand({required int seed}) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      canvas.drawRect(
          Rect.fromLTWH(0, 0, s, s), Paint()..color = const Color(0xFFD8BE86));
      // Wind-swept sand ripple bands
      final wavePaint = Paint()
        ..color = const Color(0x33B89A60)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0;
      for (double y = 8; y < s; y += 16) {
        final path = Path()..moveTo(0, y);
        for (double x = 0; x <= s; x += 16) {
          path.lineTo(x, y + math.sin(x / s * math.pi * 2) * 3.0);
        }
        canvas.drawPath(path, wavePaint);
      }
      for (int i = 0; i < 180; i++) {
        canvas.drawCircle(
          Offset(rng.nextDouble() * s, rng.nextDouble() * s),
          0.9,
          Paint()
            ..color = (rng.nextBool()
                    ? const Color(0x44FFF8DC)
                    : const Color(0x44A0834F)),
        );
      }
    });
  }

  static Future<ui.Image> _bakeWater({required bool deep, required int seed}) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      final base = deep ? const Color(0xFF1D628C) : const Color(0xFF3E95B5);
      final dark = deep ? const Color(0xFF144B6E) : const Color(0xFF2B7A99);
      final light = deep ? const Color(0xFF3C8BB8) : const Color(0xFF72C5DF);
      canvas.drawRect(Rect.fromLTWH(0, 0, s, s), Paint()..color = base);

      // Soft water depth caustics
      for (int i = 0; i < 36; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        _drawWrappedCircle(
          canvas,
          s,
          x,
          y,
          10 + rng.nextDouble() * 14,
          Paint()..color = (i.isEven ? dark : light).withValues(alpha: 0.28),
        );
      }
      // Subtle specular caustic ripples
      final ripPaint = Paint()
        ..color = const Color(0x44D8F6FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      for (int i = 0; i < 24; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final w = 10 + rng.nextDouble() * 16;
        canvas.drawArc(
          Rect.fromCenter(center: Offset(x, y), width: w, height: 5),
          0.1,
          math.pi - 0.2,
          false,
          ripPaint,
        );
      }
    });
  }

  static Future<ui.Image> _bakeCliffRock({required int seed}) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      canvas.drawRect(
          Rect.fromLTWH(0, 0, s, s), Paint()..color = const Color(0xFF6B6359));
      for (int i = 0; i < 45; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        final w = 12 + rng.nextDouble() * 26;
        final h = 8 + rng.nextDouble() * 16;
        final c = rng.nextBool()
            ? const Color(0xFF82796D)
            : const Color(0xFF4F4840);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, y), width: w, height: h),
            const Radius.circular(3),
          ),
          Paint()..color = c.withValues(alpha: 0.48),
        );
      }
      // Rock fractures
      final crack = Paint()
        ..color = const Color(0x662B2621)
        ..strokeWidth = 1.2;
      for (int i = 0; i < 20; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        canvas.drawLine(
          Offset(x, y),
          Offset(x + (rng.nextDouble() - 0.5) * 24, y + (rng.nextDouble() - 0.5) * 24),
          crack,
        );
      }
    });
  }

  /// Ashlar stone masonry or polished classical marble blocks!
  static Future<ui.Image> _bakeStoneMasonry({
    required bool marble,
    required int seed,
  }) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      final mortar =
          marble ? const Color(0xFFD2C9B8) : const Color(0xFF696054);
      canvas.drawRect(Rect.fromLTWH(0, 0, s, s), Paint()..color = mortar);

      const rows = 8;
      const cols = 4;
      final rowH = s / rows;
      final colW = s / cols;

      for (int r = 0; r < rows; r++) {
        final offset = (r.isOdd ? colW * 0.5 : 0.0);
        for (int c = -1; c <= cols; c++) {
          final x = c * colW + offset;
          final y = r * rowH;
          final rect = Rect.fromLTWH(x + 1.2, y + 1.2, colW - 2.4, rowH - 2.4);
          final shade = (rng.nextDouble() - 0.5) * 20;
          final baseR = marble ? 238 : 190;
          final baseG = marble ? 231 : 178;
          final baseB = marble ? 216 : 158;
          final blockColor = Color.fromARGB(
            255,
            (baseR + shade).round().clamp(0, 255),
            (baseG + shade).round().clamp(0, 255),
            (baseB + shade).round().clamp(0, 255),
          );
          canvas.drawRect(rect, Paint()..color = blockColor);
          // Sunlit top bevel highlight
          canvas.drawLine(
            Offset(rect.left, rect.top + 0.8),
            Offset(rect.right, rect.top + 0.8),
            Paint()
              ..color = Colors.white.withValues(alpha: marble ? 0.35 : 0.22)
              ..strokeWidth = 1.2,
          );
          // Bottom shadow bevel
          canvas.drawLine(
            Offset(rect.left, rect.bottom - 0.8),
            Offset(rect.right, rect.bottom - 0.8),
            Paint()
              ..color = Colors.black.withValues(alpha: 0.16)
              ..strokeWidth = 1.1,
          );
        }
      }

      // Subtle marble veins or weathered limestone speckles
      for (int i = 0; i < 40; i++) {
        final x = rng.nextDouble() * s;
        final y = rng.nextDouble() * s;
        if (marble) {
          canvas.drawLine(
            Offset(x, y),
            Offset(x + 12, y + (rng.nextDouble() - 0.5) * 8),
            Paint()
              ..color = const Color(0x28B8A78E)
              ..strokeWidth = 1.0,
          );
        } else {
          canvas.drawCircle(
            Offset(x, y),
            1.4,
            Paint()..color = const Color(0x2A3D352B),
          );
        }
      }
    });
  }

  /// Warm Mediterranean plaster stucco with dark oak timber cross-beams!
  static Future<ui.Image> _bakePlasterTimber({required int seed}) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      canvas.drawRect(
          Rect.fromLTWH(0, 0, s, s), Paint()..color = const Color(0xFFE3D2B4));
      // Warm hand-troweled plaster variation
      for (int i = 0; i < 60; i++) {
        _drawWrappedCircle(
          canvas,
          s,
          rng.nextDouble() * s,
          rng.nextDouble() * s,
          6 + rng.nextDouble() * 14,
          Paint()
            ..color = (rng.nextBool()
                    ? const Color(0xFFD4BE98)
                    : const Color(0xFFF0E4CC))
                .withValues(alpha: 0.35),
        );
      }
      // Horizontal and vertical dark oak timber framing beams
      final beam = Paint()..color = const Color(0xFF6B482B);
      final beamHi = Paint()
        ..color = const Color(0x55A67B52)
        ..strokeWidth = 1.2;
      for (double y = 0; y < s; y += 32) {
        canvas.drawRect(Rect.fromLTWH(0, y, s, 4.5), beam);
        canvas.drawLine(Offset(0, y + 1), Offset(s, y + 1), beamHi);
      }
      for (double x = 0; x < s; x += 32) {
        canvas.drawRect(Rect.fromLTWH(x, 0, 4.0, s), beam);
      }
    });
  }

  /// Authentic ribbed Mediterranean clay terracotta or gilded mythic roof tiles!
  static Future<ui.Image> _bakeRoofTiles({
    required bool gold,
    required int seed,
  }) {
    final rng = math.Random(seed);
    return _record(128, (canvas, s) {
      final base = gold ? const Color(0xFFD6A029) : const Color(0xFFB54930);
      canvas.drawRect(Rect.fromLTWH(0, 0, s, s), Paint()..color = base);

      const rows = 8;
      const cols = 8;
      final rowH = s / rows;
      final colW = s / cols;

      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final x = c * colW;
          final y = r * rowH;
          final delta = (rng.nextDouble() - 0.5) * 18;
          final tileColor = gold
              ? Color.fromARGB(
                  255,
                  (224 + delta).round().clamp(0, 255),
                  (170 + delta).round().clamp(0, 255),
                  (48 + delta * 0.5).round().clamp(0, 255),
                )
              : Color.fromARGB(
                  255,
                  (186 + delta).round().clamp(0, 255),
                  (76 + delta * 0.6).round().clamp(0, 255),
                  (50 + delta * 0.4).round().clamp(0, 255),
                );
          // Barrel clay tile body
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x + 0.8, y + 0.6, colW - 1.6, rowH - 1.2),
              const Radius.circular(3.5),
            ),
            Paint()..color = tileColor,
          );
          // Sunlit curved ridge highlight
          canvas.drawLine(
            Offset(x + colW * 0.35, y + 1.5),
            Offset(x + colW * 0.35, y + rowH - 2.0),
            Paint()
              ..color = (gold ? const Color(0x77FFF9C4) : const Color(0x44FFCCBC))
              ..strokeWidth = 2.0,
          );
          // Shadow overlap under tile lip
          canvas.drawLine(
            Offset(x, y + rowH - 1.0),
            Offset(x + colW, y + rowH - 1.0),
            Paint()
              ..color = const Color(0x552A120A)
              ..strokeWidth = 1.6,
          );
        }
      }
    });
  }

  static void _drawWrappedCircle(
    Canvas canvas,
    double s,
    double x,
    double y,
    double r,
    Paint p,
  ) {
    for (final ox in const [-1, 0, 1]) {
      for (final oy in const [-1, 0, 1]) {
        final cx = x + ox * s;
        final cy = y + oy * s;
        if (cx + r >= 0 && cx - r <= s && cy + r >= 0 && cy - r <= s) {
          canvas.drawCircle(Offset(cx, cy), r, p);
        }
      }
    }
  }
}

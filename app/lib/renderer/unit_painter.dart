/// Sculpted, anatomical painterly 2.5D isometric unit renderer (zero stick-figures!).
/// Renders shaded cloth tunics, flowing capes, cuirass armor, greaves, embossed shields,
/// sculpted warhorses, and towering Minotaur titans with visible Age & Blacksmith upgrades.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/entities.dart';
import '../engine/models.dart';
import 'game_textures.dart';

class UnitPainter {
  static void drawUnit({
    required Canvas canvas,
    required UnitEntity u,
    required Offset pos,
    required double zoom,
    required double screenFacingDx,
    required double screenFacingDy,
    required double animClock,
    required bool selected,
    required bool isIdleLocalVillager,
    required PlayerRuntimeState owner,
  }) {
    final dir = screenFacingDx >= 0 ? 1.0 : -1.0;
    final palette =
        kPlayerColors[owner.config.colorIndex % kPlayerColors.length];
    final teamColor = u.hitFlashTimer > 0
        ? const Color(0xFFFFFFFF)
        : Color(palette.primaryArgb);
    final teamDark = _shade(teamColor, -0.22);
    final teamAccent = Color(palette.accentArgb);

    final isMythic = u.type == UnitType.mythic;
    final isCav = u.type == UnitType.cavalry;
    final scale = isMythic ? 1.42 * zoom : (isCav ? 1.18 * zoom : 1.08 * zoom);

    double alpha = 1.0;
    double fallOffset = 0.0;
    if (u.animState == UnitAnimState.dying) {
      alpha = (u.deathTimer / 0.6).clamp(0.0, 1.0);
      fallOffset = (1.0 - alpha) * 9 * zoom;
    }

    // Soft ground shadow + subtle team-colored pedestal ring for crisp RTS readability
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(pos.dx + 1.5 * zoom, pos.dy + 2.5 * zoom),
        width: (isCav ? 30 : 22) * scale,
        height: 11 * scale,
      ),
      Paint()..color = Color.fromARGB((95 * alpha).round(), 12, 14, 9),
    );
    if (u.isAlive) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: (isCav ? 28 : 19) * scale,
          height: 9.5 * scale,
        ),
        Paint()
          ..color = Color(palette.primaryArgb).withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    // Mythic golden AoM ground aura ring
    if (isMythic && u.isAlive) {
      final pulse = 0.8 + 0.2 * math.sin(animClock * 4.5 + u.id);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: 34 * scale * pulse,
          height: 17 * scale * pulse,
        ),
        Paint()
          ..color = const Color(0x99FFD54F)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4 * zoom,
      );
    }

    // Subtle pulsing amber ground ring for idle local villagers
    if (isIdleLocalVillager && !selected && u.isAlive) {
      final pulse = 0.85 + 0.15 * math.sin(animClock * 5.0 + u.id);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: 26 * scale * pulse,
          height: 13 * scale * pulse,
        ),
        Paint()
          ..color = const Color(0xDDFFB300)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }

    // Selection ring (bright emerald)
    if (selected) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: (isCav ? 34 : 25) * scale,
          height: 13.5 * scale,
        ),
        Paint()..color = const Color(0x2869F0AE),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: (isCav ? 34 : 25) * scale,
          height: 13.5 * scale,
        ),
        Paint()
          ..color = const Color(0xFF69F0AE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.3,
      );
    }

    final tex = GameTextures.instance;
    final drew3D = _tryDraw3DSprite(
      canvas: canvas,
      u: u,
      pos: pos,
      zoom: zoom,
      dir: dir,
      screenFacingDx: screenFacingDx,
      screenFacingDy: screenFacingDy,
      alpha: alpha,
      owner: owner,
      teamColor: Color(palette.primaryArgb),
      tex: tex,
    );

    if (!drew3D) {
      // Fallback sculpted miniature painter (used in headless tests before GPU images load)
      final isMoving = u.animState == UnitAnimState.move;
      final walkCycle = isMoving ? math.sin(u.animTime * 12.0) : 0.0;
      final walkBob = isMoving ? (walkCycle.abs() * -3.0 * scale) : 0.0;
      final actionSwing = (u.animState == UnitAnimState.attack ||
              u.animState == UnitAnimState.gather ||
              u.animState == UnitAnimState.build)
          ? math.sin(u.animTime * 11.0)
          : 0.0;

      final base = Offset(pos.dx, pos.dy + walkBob + fallOffset);

      if (isCav) {
        _drawSculptedCavalry(
          canvas,
          base,
          scale,
          dir,
          teamColor,
          teamDark,
          teamAccent,
          walkCycle,
          actionSwing,
          alpha,
          owner,
        );
      } else if (isMythic) {
        _drawSculptedMinotaur(
          canvas,
          base,
          scale,
          dir,
          teamColor,
          teamDark,
          teamAccent,
          walkCycle,
          actionSwing,
          alpha,
          owner,
        );
      } else if (u.type == UnitType.villager) {
        _drawSculptedVillager(
          canvas,
          u,
          base,
          scale,
          dir,
          teamColor,
          teamDark,
          walkCycle,
          actionSwing,
          alpha,
          owner,
        );
      } else if (u.type == UnitType.infantry) {
        _drawSculptedHoplite(
          canvas,
          base,
          scale,
          dir,
          teamColor,
          teamDark,
          teamAccent,
          walkCycle,
          actionSwing,
          alpha,
          owner,
        );
      } else {
        _drawSculptedArcher(
          canvas,
          base,
          scale,
          dir,
          teamColor,
          teamDark,
          teamAccent,
          walkCycle,
          actionSwing,
          alpha,
          owner,
        );
      }
    }

    // Floating Age-of-Mythology style '!' marker above every idle allied villager!
    if (isIdleLocalVillager && u.isAlive) {
      _drawIdleExclamationPin(
        canvas,
        Offset(
          pos.dx,
          pos.dy - 44 * zoom + math.sin(animClock * 5.0 + u.id) * 2.5 * zoom,
        ),
        zoom,
      );
    }

    // Crisp HP bar when selected or damaged
    if (u.isAlive && (selected || u.hp < u.maxHp)) {
      _drawHealthBar(
        canvas,
        Offset(pos.dx, pos.dy - (isMythic ? 54 : (isCav ? 52 : 40)) * zoom),
        (isMythic ? 34 : 26) * zoom,
        (u.hp / u.maxHp).clamp(0.0, 1.0),
        Color(palette.primaryArgb),
      );
    }
  }

  /// Renders genuine 3D-rendered isometric unit sprites:
  /// - 8-direction animated Blender 3D sheets for Villager, Hoplite, Archer, and Minotaur!
  /// - AAA 3D-rendered armored Spartan Cavalry sprite with gallop bounce & attack lunge!
  static bool _tryDraw3DSprite({
    required Canvas canvas,
    required UnitEntity u,
    required Offset pos,
    required double zoom,
    required double dir,
    required double screenFacingDx,
    required double screenFacingDy,
    required double alpha,
    required PlayerRuntimeState owner,
    required Color teamColor,
    required GameTextures tex,
  }) {
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);
    final hasFire = owner.completedUpgrades.contains(UpgradeType.fireArrows);
    final hasTools = owner.completedUpgrades.contains(UpgradeType.gatheringTools);

    // 1. 3D Armored Spartan Cavalry sprite
    if (u.type == UnitType.cavalry) {
      final img = tex.cavalrySprite;
      if (img == null) return false;
      final isMoving = u.animState == UnitAnimState.move;
      final gallop = isMoving ? math.sin(u.animTime * 13.0) : 0.0;
      final lunge = u.animState == UnitAnimState.attack
          ? math.sin(u.animTime * 11.0) * 4.0 * zoom
          : 0.0;
      final drawSize = 62.0 * zoom;
      final paint = Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Colors.white.withValues(alpha: alpha);
      if (u.hitFlashTimer > 0) {
        paint.colorFilter =
            const ColorFilter.mode(Color(0xAAFFFFFF), BlendMode.srcATop);
      }

      canvas.save();
      canvas.translate(pos.dx + dir * lunge, pos.dy - gallop.abs() * 4.5 * zoom);
      if (dir < 0) canvas.scale(-1.0, 1.0);
      if (isMoving) canvas.rotate(gallop * 0.06);
      final src = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      final dst = Rect.fromLTWH(
        -drawSize * 0.5,
        -drawSize * 0.92,
        drawSize,
        drawSize,
      );
      canvas.drawImageRect(img, src, dst, paint);
      canvas.restore();

      _draw3DUpgradeBadges(
        canvas: canvas,
        u: u,
        pos: pos,
        zoom: zoom,
        dir: dir,
        owner: owner,
        teamColor: teamColor,
        hasForging: hasForging,
        hasShields: hasShields,
        hasFire: hasFire,
        hasTools: hasTools,
      );
      return true;
    }

    // 2. 8-Direction Animated Blender 3D Sprite Sheets (Villager, Hoplite, Archer, Minotaur)
    final ui.Image? sheet = switch (u.type) {
      UnitType.villager => tex.villagerSheet,
      UnitType.infantry => tex.infantrySheet,
      UnitType.archer => tex.archerSheet,
      UnitType.mythic => tex.mythicSheet,
      UnitType.cavalry => null,
    };
    if (sheet == null) return false;

    // Exact 8-direction row from camera-projected screen facing vector:
    // Row 0=W, 1=NW, 2=N, 3=NE, 4=E, 5=SE, 6=S, 7=SW
    final angle = math.atan2(screenFacingDy, screenFacingDx);
    final dirRow = (((angle + math.pi) / (math.pi * 0.25)).round()) & 7;

    // Unified 16-column animation index:
    // 0..3 Idle, 4..9 Walk (6 frames), 10..13 Attack/Gather/Build (4 frames), 14..15 Die
    final int col;
    switch (u.animState) {
      case UnitAnimState.idle:
        col = (u.animTime * 4.0).floor() % 4;
      case UnitAnimState.move:
        col = 4 + ((u.animTime * 11.0).floor() % 6);
      case UnitAnimState.attack:
      case UnitAnimState.gather:
      case UnitAnimState.build:
        col = 10 + ((u.animTime * 9.0).floor() % 4);
      case UnitAnimState.dying:
        col = u.deathTimer > 0.3 ? 14 : 15;
    }

    const framePx = 96.0;
    final src = Rect.fromLTWH(col * framePx, dirRow * framePx, framePx, framePx);
    final drawSize = (u.type == UnitType.mythic ? 72.0 : 54.0) * zoom;
    final dst = Rect.fromLTWH(
      pos.dx - drawSize * 0.5,
      pos.dy - drawSize * 0.78,
      drawSize,
      drawSize,
    );

    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Colors.white.withValues(alpha: alpha);
    if (u.hitFlashTimer > 0) {
      paint.colorFilter =
          const ColorFilter.mode(Color(0xAAFFFFFF), BlendMode.srcATop);
    }

    canvas.drawImageRect(sheet, src, dst, paint);

    _draw3DUpgradeBadges(
      canvas: canvas,
      u: u,
      pos: pos,
      zoom: zoom,
      dir: dir,
      owner: owner,
      teamColor: teamColor,
      hasForging: hasForging,
      hasShields: hasShields,
      hasFire: hasFire,
      hasTools: hasTools,
    );
    return true;
  }

  /// Renders crisp visual upgrade auras, team shoulder pennant, and carried villager resource bundles
  /// directly onto the 3D-rendered unit sprites.
  static void _draw3DUpgradeBadges({
    required Canvas canvas,
    required UnitEntity u,
    required Offset pos,
    required double zoom,
    required double dir,
    required PlayerRuntimeState owner,
    required Color teamColor,
    required bool hasForging,
    required bool hasShields,
    required bool hasFire,
    required bool hasTools,
  }) {
    if (!u.isAlive) return;

    // Subtle protective armor aura ring for Shields upgrade
    if (hasShields && u.type != UnitType.villager) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy + 1.5 * zoom),
          width: (u.type == UnitType.cavalry ? 32 : 24) * zoom,
          height: 11.5 * zoom,
        ),
        Paint()
          ..color = const Color(0xAAFFE082)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // Golden weapon spark aura for Forging on melee & mythic warriors
    if (hasForging &&
        (u.type == UnitType.infantry ||
            u.type == UnitType.cavalry ||
            u.type == UnitType.mythic)) {
      final glintPos = Offset(
        pos.dx + dir * (u.type == UnitType.mythic ? 16 : 12) * zoom,
        pos.dy - (u.type == UnitType.mythic ? 28 : 20) * zoom,
      );
      canvas.drawCircle(
        glintPos,
        5.5 * zoom,
        Paint()..color = const Color(0x55FFD54F),
      );
      canvas.drawCircle(
        glintPos,
        2.4 * zoom,
        Paint()..color = const Color(0xEEFFF59D),
      );
    }

    // Blazing flame glow at Archer's bow when Fire Arrows researched
    if (hasFire && u.type == UnitType.archer) {
      final tip = Offset(pos.dx + dir * 11 * zoom, pos.dy - 19 * zoom);
      canvas.drawCircle(tip, 5.0 * zoom, Paint()..color = const Color(0x66FF9800));
      canvas.drawCircle(tip, 2.5 * zoom, Paint()..color = const Color(0xFFFF6D00));
      canvas.drawCircle(tip, 1.2 * zoom, Paint()..color = const Color(0xFFFFF59D));
    }

    // Golden artisan gleam on Villager with Gathering Tools
    if (hasTools && u.type == UnitType.villager) {
      canvas.drawCircle(
        Offset(pos.dx + dir * 8 * zoom, pos.dy - 22 * zoom),
        3.2 * zoom,
        Paint()..color = const Color(0xAAFFD54F),
      );
    }

    // Carried resource bundle indicator for Villagers
    if (u.type == UnitType.villager &&
        u.carryingAmount > 0 &&
        u.carryingType != null) {
      final bPos = Offset(pos.dx - dir * 10 * zoom, pos.dy - 18 * zoom);
      final c = switch (u.carryingType!) {
        ResourceType.wood => const Color(0xFF795548),
        ResourceType.food => const Color(0xFFE53935),
        ResourceType.gold => const Color(0xFFFFD54F),
      };
      canvas.drawCircle(bPos, 5.2 * zoom, Paint()..color = const Color(0xCC1A120B));
      canvas.drawCircle(bPos, 4.0 * zoom, Paint()..color = c);
    }

    // Mythic Age III tiny golden star emblem above veteran warriors
    if (owner.age == AgeLevel.mythic && u.type != UnitType.villager) {
      final topY = pos.dy -
          (u.type == UnitType.mythic
              ? 46
              : (u.type == UnitType.cavalry ? 44 : 34)) *
              zoom;
      canvas.drawCircle(
        Offset(pos.dx, topY),
        3.2 * zoom,
        Paint()..color = const Color(0xFFFFD54F),
      );
      canvas.drawCircle(
        Offset(pos.dx, topY),
        1.6 * zoom,
        Paint()..color = teamColor,
      );
    }
  }

  // ==================== SCULPTED VILLAGER ====================

  static void _drawSculptedVillager(
    Canvas canvas,
    UnitEntity u,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamDark,
    double walk,
    double swing,
    double alpha,
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasTools = owner.completedUpgrades.contains(UpgradeType.gatheringTools);
    final skin = a(const Color(0xFFE5B38B));
    final skinShade = a(const Color(0xFFC48E65));
    final linen = a(const Color(0xFFDCCBB0));

    // Sculpted tapered calves & leather sandals (NO stick lines!)
    _drawBootedLeg(canvas, Offset(base.dx - 2.6 * s, base.dy - 8 * s),
        Offset(base.dx - 3.0 * s - walk * 3.2 * s, base.dy), s, skinShade, a(const Color(0xFF5D3A1F)));
    _drawBootedLeg(canvas, Offset(base.dx + 2.6 * s, base.dy - 8 * s),
        Offset(base.dx + 2.8 * s + walk * 3.2 * s, base.dy), s, skin, a(const Color(0xFF6E4728)));

    // Draped Mediterranean tunic (flared trapezoidal skirt + shaded fold)
    final tunic = Path()
      ..moveTo(base.dx - 5.2 * s, base.dy - 17 * s)
      ..lineTo(base.dx + 5.2 * s, base.dy - 17 * s)
      ..lineTo(base.dx + 6.4 * s, base.dy - 6.2 * s)
      ..lineTo(base.dx - 6.4 * s, base.dy - 6.2 * s)
      ..close();
    canvas.drawPath(tunic, Paint()..color = linen);
    // Team colored sash/tunic vest over torso
    final vest = Path()
      ..moveTo(base.dx - 5.2 * s, base.dy - 17 * s)
      ..lineTo(base.dx + 5.0 * s, base.dy - 17 * s)
      ..lineTo(base.dx + 4.4 * s, base.dy - 10.2 * s)
      ..lineTo(base.dx - 4.8 * s, base.dy - 10.2 * s)
      ..close();
    canvas.drawPath(vest, Paint()..color = a(teamColor));
    // Leather waist belt
    canvas.drawRect(
      Rect.fromCenter(center: Offset(base.dx, base.dy - 10.4 * s), width: 10.2 * s, height: 2.0 * s),
      Paint()..color = a(const Color(0xFF5D3A1F)),
    );

    // Back arm (holding carried bundle or steady)
    _drawTaperedArm(
      canvas,
      Offset(base.dx - dir * 4.5 * s, base.dy - 15.5 * s),
      Offset(base.dx - dir * 6.5 * s, base.dy - 11.5 * s),
      s,
      skinShade,
    );

    // Expressive Head + Hair + Beard + Sun Hat / Golden Craftsman Wreath
    final headPos = Offset(base.dx, base.dy - 20.5 * s);
    canvas.drawCircle(headPos, 4.4 * s, Paint()..color = skin);
    // Warm beard & hair cap
    canvas.drawArc(
      Rect.fromCenter(center: Offset(headPos.dx, headPos.dy + 1.0 * s), width: 8.0 * s, height: 7.0 * s),
      0.2,
      math.pi - 0.4,
      true,
      Paint()..color = a(const Color(0xFF5C3A21)),
    );
    // Sun hat brim & crown
    canvas.drawOval(
      Rect.fromCenter(center: Offset(headPos.dx, headPos.dy - 2.6 * s), width: 12.0 * s, height: 4.2 * s),
      Paint()..color = a(hasTools ? const Color(0xFFE2B33C) : const Color(0xFFCFA86B)),
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(headPos.dx, headPos.dy - 2.8 * s), width: 8.2 * s, height: 6.2 * s),
      math.pi,
      math.pi,
      true,
      Paint()..color = a(hasTools ? const Color(0xFFFFD54F) : const Color(0xFFDFBE83)),
    );

    // Front swinging arm + detailed wooden-handled Axe / Pickaxe
    final handPos = Offset(
      base.dx + dir * (6.2 + swing * 2.2) * s,
      base.dy - (13.0 - swing * 3.5) * s,
    );
    _drawTaperedArm(
      canvas,
      Offset(base.dx + dir * 4.2 * s, base.dy - 15.5 * s),
      handPos,
      s,
      skin,
    );
    final toolTip = Offset(
      handPos.dx + dir * (5.2 + swing * 1.8) * s,
      handPos.dy - (6.0 - swing * 3.0) * s,
    );
    canvas.drawLine(
      Offset(handPos.dx - dir * 1.5 * s, handPos.dy + 2.0 * s),
      toolTip,
      Paint()
        ..color = a(const Color(0xFF6D4C41))
        ..strokeWidth = 2.2 * s
        ..strokeCap = StrokeCap.round,
    );
    // Sculpted iron/golden axe blade
    final blade = Path()
      ..moveTo(toolTip.dx, toolTip.dy)
      ..lineTo(toolTip.dx + dir * 3.8 * s, toolTip.dy - 1.5 * s)
      ..lineTo(toolTip.dx + dir * 3.2 * s, toolTip.dy + 3.2 * s)
      ..close();
    canvas.drawPath(
      blade,
      Paint()..color = a(hasTools ? const Color(0xFFFFD54F) : const Color(0xFFB0BEC5)),
    );

    // Carried resource bundle (wood logs / crimson food basket / gleaming gold sack!)
    if (u.carryingAmount > 0 && u.carryingType != null) {
      final bPos = Offset(base.dx - dir * 6.5 * s, base.dy - 14.8 * s);
      if (u.carryingType == ResourceType.wood) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: bPos, width: 8.5 * s, height: 4.5 * s),
            Radius.circular(1.8 * s),
          ),
          Paint()..color = a(const Color(0xFF6D4C41)),
        );
        canvas.drawCircle(Offset(bPos.dx + 3.5 * s, bPos.dy), 1.8 * s,
            Paint()..color = a(const Color(0xFFA1887F)));
      } else if (u.carryingType == ResourceType.food) {
        canvas.drawOval(
          Rect.fromCenter(center: bPos, width: 7.5 * s, height: 5.5 * s),
          Paint()..color = a(const Color(0xFF8D6E63)),
        );
        canvas.drawCircle(Offset(bPos.dx, bPos.dy - 1.8 * s), 2.8 * s,
            Paint()..color = a(const Color(0xFFE53935)));
      } else {
        canvas.drawOval(
          Rect.fromCenter(center: bPos, width: 7.5 * s, height: 6.2 * s),
          Paint()..color = a(const Color(0xFFFFD54F)),
        );
        canvas.drawCircle(Offset(bPos.dx - 1.2 * s, bPos.dy - 1.2 * s), 1.8 * s,
            Paint()..color = a(const Color(0xFFFFF9C4)));
      }
    }
  }

  // ==================== SCULPTED SPARTAN HOPLITE ====================

  static void _drawSculptedHoplite(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamDark,
    Color teamAccent,
    double walk,
    double swing,
    double alpha,
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);

    final armorMetal = switch (owner.age) {
      AgeLevel.archaic => const Color(0xFFC99738),
      AgeLevel.classical => const Color(0xFFD4DCE3),
      AgeLevel.mythic => const Color(0xFFFFD54F),
    };
    final armorShade = _shade(armorMetal, -0.22);

    // Billowing Spartan war cape behind body
    final cape = Path()
      ..moveTo(base.dx - dir * 3.5 * s, base.dy - 17.5 * s)
      ..quadraticBezierTo(
        base.dx - dir * (10.0 + walk.abs() * 2.5) * s,
        base.dy - 11 * s,
        base.dx - dir * (8.5 + walk * 2.0) * s,
        base.dy - 3.0 * s,
      )
      ..lineTo(base.dx - dir * 1.5 * s, base.dy - 5.5 * s)
      ..close();
    canvas.drawPath(cape, Paint()..color = a(teamDark));

    // Armored legs with bronze/steel greaves!
    _drawBootedLeg(canvas, Offset(base.dx - 2.6 * s, base.dy - 8.5 * s),
        Offset(base.dx - 3.2 * s - walk * 3.6 * s, base.dy), s, a(const Color(0xFFC48E65)), a(armorShade));
    _drawBootedLeg(canvas, Offset(base.dx + 2.6 * s, base.dy - 8.5 * s),
        Offset(base.dx + 3.0 * s + walk * 3.6 * s, base.dy), s, a(const Color(0xFFE5B38B)), a(armorMetal));

    // Pleated crimson/team battle skirt (pteruges)
    final skirt = Path()
      ..moveTo(base.dx - 5.2 * s, base.dy - 11.2 * s)
      ..lineTo(base.dx + 5.2 * s, base.dy - 11.2 * s)
      ..lineTo(base.dx + 6.4 * s, base.dy - 6.0 * s)
      ..lineTo(base.dx - 6.4 * s, base.dy - 6.0 * s)
      ..close();
    canvas.drawPath(skirt, Paint()..color = a(teamColor));

    // Sculpted muscled cuirass breastplate
    final torso = Path()
      ..moveTo(base.dx - 5.8 * s, base.dy - 18.2 * s)
      ..lineTo(base.dx + 5.8 * s, base.dy - 18.2 * s)
      ..lineTo(base.dx + 4.4 * s, base.dy - 10.6 * s)
      ..lineTo(base.dx - 4.4 * s, base.dy - 10.6 * s)
      ..close();
    canvas.drawPath(torso, Paint()..color = a(armorMetal));
    // Highlight & chest definition
    canvas.drawLine(
      Offset(base.dx - 2.2 * s, base.dy - 16.5 * s),
      Offset(base.dx - 2.2 * s, base.dy - 11.5 * s),
      Paint()..color = a(Colors.white.withValues(alpha: 0.35))..strokeWidth = 1.4 * s,
    );
    // Heavy pauldrons when Shields researched
    if (hasShields) {
      canvas.drawCircle(Offset(base.dx - 5.8 * s, base.dy - 17.2 * s), 3.0 * s, Paint()..color = a(armorMetal));
      canvas.drawCircle(Offset(base.dx + 5.8 * s, base.dy - 17.2 * s), 3.0 * s, Paint()..color = a(armorMetal));
    }

    // Spear arm + Gleaming Dory Spear
    final thrust = swing * 5.0 * s;
    final spearHand = Offset(base.dx + dir * (5.8 + swing * 2.0) * s, base.dy - 13.5 * s);
    _drawTaperedArm(canvas, Offset(base.dx + dir * 4.8 * s, base.dy - 17.0 * s), spearHand, s, a(const Color(0xFFE5B38B)));

    final spearBack = Offset(base.dx - dir * 5.0 * s, base.dy - 10.0 * s);
    final spearTip = Offset(base.dx + dir * (16.5 * s + thrust), base.dy - 18.5 * s);
    canvas.drawLine(
      spearBack,
      spearTip,
      Paint()
        ..color = a(const Color(0xFF5D3A1F))
        ..strokeWidth = 2.0 * s,
    );
    // Broad leaf-shaped spearhead (blazing gold with Forging!)
    final tipHead = Path()
      ..moveTo(spearTip.dx + dir * 4.5 * s, spearTip.dy - 1.8 * s)
      ..lineTo(spearTip.dx - dir * 1.2 * s, spearTip.dy - 2.6 * s)
      ..lineTo(spearTip.dx - dir * 1.2 * s, spearTip.dy + 1.8 * s)
      ..close();
    canvas.drawPath(
      tipHead,
      Paint()..color = a(hasForging ? const Color(0xFFFFD54F) : const Color(0xFFECEFF1)),
    );
    if (hasForging) {
      canvas.drawCircle(spearTip, 3.8 * s, Paint()..color = a(const Color(0x66FFEB3B)));
    }

    // Corinthian Helmet + Sweeping Horsehair Plume
    final headPos = Offset(base.dx, base.dy - 21.8 * s);
    // Flowing helmet crest plume
    final plume = Path()
      ..moveTo(headPos.dx - dir * 6.0 * s, headPos.dy - 2.5 * s)
      ..quadraticBezierTo(headPos.dx, headPos.dy - (owner.age == AgeLevel.mythic ? 9.5 : 7.5) * s,
          headPos.dx + dir * 5.2 * s, headPos.dy - 3.2 * s)
      ..lineTo(headPos.dx, headPos.dy - 2.2 * s)
      ..close();
    canvas.drawPath(
      plume,
      Paint()..color = a(owner.age == AgeLevel.mythic ? const Color(0xFFFFD54F) : teamColor),
    );
    // Helmet dome & cheek guards
    canvas.drawCircle(headPos, 4.6 * s, Paint()..color = a(armorMetal));
    // Dark T-visor slit
    canvas.drawRect(
      Rect.fromCenter(center: Offset(headPos.dx + dir * 1.4 * s, headPos.dy + 0.5 * s), width: 3.8 * s, height: 1.4 * s),
      Paint()..color = a(const Color(0xFF211B16)),
    );

    // Embossed Round Bronze Hoplon Shield on front-left arm!
    final shieldCenter = Offset(base.dx - dir * 5.2 * s, base.dy - 12.6 * s);
    final shieldR = (hasShields ? 7.2 : 5.8) * s;
    canvas.drawCircle(shieldCenter, shieldR, Paint()..color = a(hasShields ? const Color(0xFFFFD54F) : armorMetal));
    canvas.drawCircle(shieldCenter, shieldR * 0.78, Paint()..color = a(teamColor));
    canvas.drawCircle(shieldCenter, shieldR * 0.42, Paint()..color = a(armorMetal));
    // Specular glint on shield rim
    canvas.drawCircle(
      Offset(shieldCenter.dx - 2.0 * s, shieldCenter.dy - 2.0 * s),
      1.6 * s,
      Paint()..color = a(Colors.white.withValues(alpha: 0.55)),
    );
  }

  // ==================== SCULPTED ARCHER ====================

  static void _drawSculptedArcher(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamDark,
    Color teamAccent,
    double walk,
    double swing,
    double alpha,
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);
    final hasFire = owner.completedUpgrades.contains(UpgradeType.fireArrows);

    // Ranger boots & legs
    _drawBootedLeg(canvas, Offset(base.dx - 2.4 * s, base.dy - 8.2 * s),
        Offset(base.dx - 3.0 * s - walk * 3.4 * s, base.dy), s, a(const Color(0xFF4E342E)), a(const Color(0xFF3E2723)));
    _drawBootedLeg(canvas, Offset(base.dx + 2.4 * s, base.dy - 8.2 * s),
        Offset(base.dx + 2.8 * s + walk * 3.4 * s, base.dy), s, a(const Color(0xFF5D4037)), a(const Color(0xFF4E342E)));

    // Quiver with feathered arrows peeking over back shoulder
    final qBase = Offset(base.dx - dir * 5.2 * s, base.dy - 16.5 * s);
    canvas.drawLine(
      Offset(qBase.dx, qBase.dy + 4 * s),
      Offset(qBase.dx - dir * 2.5 * s, qBase.dy - 4.5 * s),
      Paint()..color = a(const Color(0xFF6D4C41))..strokeWidth = 3.2 * s..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(Offset(qBase.dx - dir * 2.8 * s, qBase.dy - 5.2 * s), 1.6 * s, Paint()..color = a(const Color(0xFFFFF8E1)));

    // Hooded ranger cloak & tunic
    final cloak = Path()
      ..moveTo(base.dx - 5.4 * s, base.dy - 17.5 * s)
      ..lineTo(base.dx + 5.0 * s, base.dy - 17.5 * s)
      ..lineTo(base.dx + 5.8 * s, base.dy - 6.2 * s)
      ..lineTo(base.dx - 6.8 * s, base.dy - 6.2 * s)
      ..close();
    canvas.drawPath(cloak, Paint()..color = a(teamColor));
    // Leather cross-chest strap
    canvas.drawLine(
      Offset(base.dx - 4.2 * s, base.dy - 16.8 * s),
      Offset(base.dx + 4.2 * s, base.dy - 9.2 * s),
      Paint()..color = a(const Color(0xFF5D3A1F))..strokeWidth = 2.0 * s,
    );

    if (hasShields) {
      // Golden archer pauldrons / bracer armor
      canvas.drawCircle(Offset(base.dx - dir * 4.5 * s, base.dy - 16.0 * s), 2.8 * s, Paint()..color = a(const Color(0xFFFFD54F)));
    }

    // Hooded head
    final headPos = Offset(base.dx, base.dy - 21.0 * s);
    canvas.drawCircle(headPos, 4.2 * s, Paint()..color = a(const Color(0xFFE5B38B)));
    final hood = Path()
      ..moveTo(headPos.dx - dir * 5.2 * s, headPos.dy + 2.0 * s)
      ..quadraticBezierTo(headPos.dx - dir * 4.0 * s, headPos.dy - 6.2 * s,
          headPos.dx + dir * 4.2 * s, headPos.dy - 2.2 * s)
      ..lineTo(headPos.dx - dir * 0.5 * s, headPos.dy + 1.5 * s)
      ..close();
    canvas.drawPath(
      hood,
      Paint()..color = a(owner.age == AgeLevel.mythic ? const Color(0xFFD4A017) : teamDark),
    );

    // Drawn arm holding Laminated Recurve Bow + Bowstring + Arrow
    final bowHand = Offset(base.dx + dir * 7.2 * s, base.dy - 14.0 * s);
    _drawTaperedArm(canvas, Offset(base.dx + dir * 4.0 * s, base.dy - 16.2 * s), bowHand, s, a(const Color(0xFFE5B38B)));

    final bowTop = Offset(bowHand.dx - dir * 1.0 * s, bowHand.dy - 7.5 * s);
    final bowBot = Offset(bowHand.dx - dir * 1.0 * s, bowHand.dy + 7.5 * s);
    final bowCurve = Path()
      ..moveTo(bowTop.dx, bowTop.dy)
      ..quadraticBezierTo(bowHand.dx + dir * 4.5 * s, bowHand.dy, bowBot.dx, bowBot.dy);
    canvas.drawPath(
      bowCurve,
      Paint()
        ..color = a(hasFire ? const Color(0xFFFFB74D) : const Color(0xFF8D5524))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * s
        ..strokeCap = StrokeCap.round,
    );
    // Bowstring pulled back when attacking
    final pullBack = Offset(bowHand.dx - dir * (2.5 + swing.abs() * 2.5) * s, bowHand.dy);
    canvas.drawLine(bowTop, pullBack, Paint()..color = a(const Color(0xAAFFF8E1))..strokeWidth = 0.9 * s);
    canvas.drawLine(pullBack, bowBot, Paint()..color = a(const Color(0xAAFFF8E1))..strokeWidth = 0.9 * s);
    // Arrow nocked on string!
    final arrowTip = Offset(bowHand.dx + dir * 5.2 * s, bowHand.dy);
    canvas.drawLine(pullBack, arrowTip, Paint()..color = a(const Color(0xFFD7CCC8))..strokeWidth = 1.4 * s);
    if (hasFire) {
      canvas.drawCircle(arrowTip, 4.0 * s, Paint()..color = a(const Color(0x66FF9800)));
      canvas.drawCircle(arrowTip, 2.3 * s, Paint()..color = a(const Color(0xFFFF6D00)));
      canvas.drawCircle(arrowTip, 1.1 * s, Paint()..color = a(const Color(0xFFFFF59D)));
    }
  }

  // ==================== SCULPTED WARHORSE & CAVALRY KNIGHT ====================

  static void _drawSculptedCavalry(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamDark,
    Color teamAccent,
    double walk,
    double swing,
    double alpha,
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);

    final horseCoat = a(const Color(0xFF8B4F24));
    final horseDark = a(const Color(0xFF633616));
    final hoof = a(const Color(0xFF2B1B12));

    // Flowing horse tail
    final tail = Path()
      ..moveTo(base.dx - dir * 9.5 * s, base.dy - 12.5 * s)
      ..quadraticBezierTo(base.dx - dir * 15 * s, base.dy - 10 * s,
          base.dx - dir * (13.5 + walk * 1.5) * s, base.dy - 4.5 * s)
      ..lineTo(base.dx - dir * 10.5 * s, base.dy - 6.0 * s)
      ..close();
    canvas.drawPath(tail, Paint()..color = a(const Color(0xFF3A2010)));

    // 4 sculpted articulated horse legs (galloping stride!)
    _drawBootedLeg(canvas, Offset(base.dx - dir * 6.5 * s, base.dy - 8.5 * s),
        Offset(base.dx - dir * (8.2 + walk * 3.5) * s, base.dy), s * 0.9, horseDark, hoof);
    _drawBootedLeg(canvas, Offset(base.dx + dir * 5.5 * s, base.dy - 8.5 * s),
        Offset(base.dx + dir * (6.8 - walk * 3.5) * s, base.dy), s * 0.9, horseDark, hoof);
    _drawBootedLeg(canvas, Offset(base.dx - dir * 5.0 * s, base.dy - 8.2 * s),
        Offset(base.dx - dir * (5.2 - walk * 3.5) * s, base.dy + 0.5 * s), s * 0.95, horseCoat, hoof);
    _drawBootedLeg(canvas, Offset(base.dx + dir * 7.2 * s, base.dy - 8.2 * s),
        Offset(base.dx + dir * (9.0 + walk * 3.8) * s, base.dy + 0.5 * s), s * 0.95, horseCoat, hoof);

    // Muscular horse barrel / chest / haunches
    canvas.drawOval(
      Rect.fromCenter(center: Offset(base.dx, base.dy - 11.2 * s), width: 21 * s, height: 10.5 * s),
      Paint()..color = horseCoat,
    );
    // Team saddlecloth caparison draped over horse back
    final cloth = Path()
      ..moveTo(base.dx - 5.5 * s, base.dy - 15.8 * s)
      ..lineTo(base.dx + 4.5 * s, base.dy - 15.8 * s)
      ..lineTo(base.dx + 5.5 * s, base.dy - 8.2 * s)
      ..lineTo(base.dx - 6.5 * s, base.dy - 8.2 * s)
      ..close();
    canvas.drawPath(cloth, Paint()..color = a(teamColor));
    if (hasShields) {
      // Gleaming metallic steel/gold horse barding chest armor!
      canvas.drawOval(
        Rect.fromCenter(center: Offset(base.dx + dir * 6.2 * s, base.dy - 11.5 * s), width: 9.5 * s, height: 8.5 * s),
        Paint()..color = a(owner.age == AgeLevel.mythic ? const Color(0xFFFFD54F) : const Color(0xFFCFD8DC)),
      );
    }

    // Arched sculptural horse neck & head
    final neck = Path()
      ..moveTo(base.dx + dir * 5.5 * s, base.dy - 12.5 * s)
      ..lineTo(base.dx + dir * 9.5 * s, base.dy - 20.5 * s)
      ..lineTo(base.dx + dir * 13.8 * s, base.dy - 18.2 * s)
      ..lineTo(base.dx + dir * 12.6 * s, base.dy - 15.6 * s)
      ..lineTo(base.dx + dir * 9.5 * s, base.dy - 10.0 * s)
      ..close();
    canvas.drawPath(neck, Paint()..color = horseCoat);
    // Dark horse mane
    canvas.drawLine(
      Offset(base.dx + dir * 5.8 * s, base.dy - 14.5 * s),
      Offset(base.dx + dir * 9.2 * s, base.dy - 20.8 * s),
      Paint()..color = a(const Color(0xFF3A2010))..strokeWidth = 2.4 * s,
    );

    // Mounted Knight billowing cape + armored torso + crested helm
    final cape = Path()
      ..moveTo(base.dx - dir * 3.0 * s, base.dy - 22.5 * s)
      ..quadraticBezierTo(base.dx - dir * 11.5 * s, base.dy - 18.5 * s,
          base.dx - dir * 12.0 * s, base.dy - 11.5 * s)
      ..lineTo(base.dx - dir * 4.0 * s, base.dy - 14.0 * s)
      ..close();
    canvas.drawPath(cape, Paint()..color = a(teamDark));

    final riderTorso = Path()
      ..moveTo(base.dx - 4.8 * s, base.dy - 23.0 * s)
      ..lineTo(base.dx + 4.0 * s, base.dy - 23.0 * s)
      ..lineTo(base.dx + 3.4 * s, base.dy - 14.2 * s)
      ..lineTo(base.dx - 4.2 * s, base.dy - 14.2 * s)
      ..close();
    canvas.drawPath(
      riderTorso,
      Paint()..color = a(owner.age == AgeLevel.mythic ? const Color(0xFFFFD54F) : const Color(0xFFCFD8DC)),
    );
    // Rider crested helmet
    final headPos = Offset(base.dx - dir * 0.5 * s, base.dy - 26.5 * s);
    canvas.drawCircle(
      headPos,
      4.0 * s,
      Paint()..color = a(owner.age == AgeLevel.mythic ? const Color(0xFFFFD54F) : const Color(0xFFE0E6EC)),
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(headPos.dx - dir * 1.5 * s, headPos.dy - 4.2 * s), width: 7.5 * s, height: 3.4 * s),
      Paint()..color = a(teamColor),
    );

    // Long Couched Cavalry War Lance + Fluttering Pennant!
    final lanceTip = Offset(base.dx + dir * (20.5 + swing * 4.5) * s, base.dy - 23.5 * s);
    canvas.drawLine(
      Offset(base.dx - dir * 4.5 * s, base.dy - 18.0 * s),
      lanceTip,
      Paint()
        ..color = a(hasForging ? const Color(0xFFFFD54F) : const Color(0xFFECEFF1))
        ..strokeWidth = (hasForging ? 2.6 : 2.1) * s,
    );
    final pennant = Path()
      ..moveTo(base.dx + dir * 13.5 * s, base.dy - 21.8 * s)
      ..lineTo(base.dx + dir * 9.0 * s, base.dy - 19.0 * s)
      ..lineTo(base.dx + dir * 13.5 * s, base.dy - 17.8 * s)
      ..close();
    canvas.drawPath(pennant, Paint()..color = a(teamAccent));
    if (hasForging) {
      canvas.drawCircle(lanceTip, 3.4 * s, Paint()..color = a(const Color(0x66FFEB3B)));
    }
  }

  // ==================== SCULPTED MYTHIC MINOTAUR TITAN ====================

  static void _drawSculptedMinotaur(
    Canvas canvas,
    Offset base,
    double s,
    double dir,
    Color teamColor,
    Color teamDark,
    Color teamAccent,
    double walk,
    double swing,
    double alpha,
    PlayerRuntimeState owner,
  ) {
    Color a(Color c) => c.withValues(alpha: alpha);
    final hasForging = owner.completedUpgrades.contains(UpgradeType.forging);
    final hasShields = owner.completedUpgrades.contains(UpgradeType.shields);

    final fur = a(const Color(0xFF6B3F22));
    final furDark = a(const Color(0xFF4A2A14));
    final hoof = a(const Color(0xFF24160D));

    // Massive muscular legs with cloven hooves
    _drawBootedLeg(canvas, Offset(base.dx - 4.0 * s, base.dy - 10 * s),
        Offset(base.dx - 4.8 * s - walk * 3.5 * s, base.dy), s * 1.25, furDark, hoof);
    _drawBootedLeg(canvas, Offset(base.dx + 4.0 * s, base.dy - 10 * s),
        Offset(base.dx + 4.6 * s + walk * 3.5 * s, base.dy), s * 1.25, fur, hoof);

    // Armored leather war loincloth in team color
    final kilt = Path()
      ..moveTo(base.dx - 6.8 * s, base.dy - 11.5 * s)
      ..lineTo(base.dx + 6.8 * s, base.dy - 11.5 * s)
      ..lineTo(base.dx + 7.5 * s, base.dy - 5.5 * s)
      ..lineTo(base.dx - 7.5 * s, base.dy - 5.5 * s)
      ..close();
    canvas.drawPath(kilt, Paint()..color = a(teamColor));

    // Broad muscular titan torso
    final torso = Path()
      ..moveTo(base.dx - 8.5 * s, base.dy - 22.0 * s)
      ..lineTo(base.dx + 8.5 * s, base.dy - 22.0 * s)
      ..lineTo(base.dx + 6.2 * s, base.dy - 10.8 * s)
      ..lineTo(base.dx - 6.2 * s, base.dy - 10.8 * s)
      ..close();
    canvas.drawPath(torso, Paint()..color = fur);

    // Bronze/Gold chest harness or full Golden Mythic Cuirass when Shields researched!
    if (hasShields) {
      final cuirass = Path()
        ..moveTo(base.dx - 7.5 * s, base.dy - 21.0 * s)
        ..lineTo(base.dx + 7.5 * s, base.dy - 21.0 * s)
        ..lineTo(base.dx + 5.5 * s, base.dy - 12.2 * s)
        ..lineTo(base.dx - 5.5 * s, base.dy - 12.2 * s)
        ..close();
      canvas.drawPath(cuirass, Paint()..color = a(const Color(0xFFD4A017)));
    } else {
      canvas.drawLine(
        Offset(base.dx - 6.5 * s, base.dy - 20.5 * s),
        Offset(base.dx + 5.5 * s, base.dy - 11.8 * s),
        Paint()..color = a(const Color(0xFFC59632))..strokeWidth = 2.6 * s,
      );
    }

    // Embossed bronze war shoulder pauldrons
    canvas.drawCircle(Offset(base.dx - 8.0 * s, base.dy - 20.5 * s), 4.6 * s, Paint()..color = a(const Color(0xFFD4A017)));
    canvas.drawCircle(Offset(base.dx - 8.0 * s, base.dy - 20.5 * s), 3.0 * s, Paint()..color = a(teamColor));
    canvas.drawCircle(Offset(base.dx + 8.0 * s, base.dy - 20.5 * s), 4.6 * s, Paint()..color = a(const Color(0xFFD4A017)));
    canvas.drawCircle(Offset(base.dx + 8.0 * s, base.dy - 20.5 * s), 3.0 * s, Paint()..color = a(teamColor));

    // Fierce Bull Head + Curved Ivory Horns + Glowing Eyes!
    final headPos = Offset(base.dx, base.dy - 25.0 * s);
    canvas.drawOval(
      Rect.fromCenter(center: headPos, width: 10.5 * s, height: 9.5 * s),
      Paint()..color = furDark,
    );
    // Snout & bronze nose ring
    canvas.drawOval(
      Rect.fromCenter(center: Offset(headPos.dx + dir * 1.2 * s, headPos.dy + 2.4 * s), width: 6.8 * s, height: 4.5 * s),
      Paint()..color = a(const Color(0xFF3E2210)),
    );
    canvas.drawCircle(
      Offset(headPos.dx + dir * 1.4 * s, headPos.dy + 4.2 * s),
      1.6 * s,
      Paint()..color = a(const Color(0xFFFFD54F))..style = PaintingStyle.stroke..strokeWidth = 1.2 * s,
    );
    // Glowing golden eyes
    canvas.drawCircle(Offset(headPos.dx - 2.0 * s, headPos.dy - 0.5 * s), 1.0 * s, Paint()..color = a(const Color(0xFFFFF176)));
    canvas.drawCircle(Offset(headPos.dx + 2.2 * s, headPos.dy - 0.5 * s), 1.0 * s, Paint()..color = a(const Color(0xFFFFF176)));
    // Thick curved ivory horns
    final hornPaint = Paint()
      ..color = a(const Color(0xFFFFF8E1))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(headPos.dx, headPos.dy - 3.8 * s), width: 20 * s, height: 10.5 * s),
      0.15,
      math.pi - 0.3,
      false,
      hornPaint,
    );

    // Muscular swinging arm + Massive Sculpted Labrys Double-Headed Battle Axe!
    final axeHand = Offset(base.dx + dir * (8.5 + swing * 2.5) * s, base.dy - (15.0 - swing * 3.5) * s);
    _drawTaperedArm(canvas, Offset(base.dx + dir * 7.2 * s, base.dy - 19.5 * s), axeHand, s * 1.2, fur);

    final axeTop = Offset(axeHand.dx + dir * (6.0 + swing * 3.2) * s, axeHand.dy - (10.0 - swing * 5.0) * s);
    canvas.drawLine(
      Offset(axeHand.dx - dir * 3.0 * s, axeHand.dy + 4.5 * s),
      axeTop,
      Paint()..color = a(const Color(0xFF4E342E))..strokeWidth = 3.0 * s,
    );
    if (hasForging) {
      canvas.drawCircle(axeTop, 9.5 * s, Paint()..color = a(const Color(0x66FFAB00)));
    }
    // Sculpted double crescent battle-axe blades!
    final leftBlade = Path()
      ..moveTo(axeTop.dx, axeTop.dy)
      ..quadraticBezierTo(axeTop.dx - 6.5 * s, axeTop.dy - 4.5 * s, axeTop.dx - 5.8 * s, axeTop.dy + 4.8 * s)
      ..close();
    final rightBlade = Path()
      ..moveTo(axeTop.dx, axeTop.dy)
      ..quadraticBezierTo(axeTop.dx + 6.5 * s, axeTop.dy - 4.5 * s, axeTop.dx + 5.8 * s, axeTop.dy + 4.8 * s)
      ..close();
    final bladeColor = a(hasForging ? const Color(0xFFFFD54F) : const Color(0xFFCFD8DC));
    canvas.drawPath(leftBlade, Paint()..color = bladeColor);
    canvas.drawPath(rightBlade, Paint()..color = bladeColor);
    canvas.drawCircle(axeTop, 2.5 * s, Paint()..color = a(teamAccent));
  }

  // ==================== SHARED ANATOMICAL & UI HELPERS ====================

  static void _drawBootedLeg(
    Canvas canvas,
    Offset hip,
    Offset foot,
    double s,
    Color legColor,
    Color bootColor,
  ) {
    final mid = Offset((hip.dx + foot.dx) * 0.5, (hip.dy + foot.dy) * 0.5);
    // Tapered thigh/calf polygon
    final thigh = Path()
      ..moveTo(hip.dx - 2.0 * s, hip.dy)
      ..lineTo(hip.dx + 2.0 * s, hip.dy)
      ..lineTo(mid.dx + 1.6 * s, mid.dy)
      ..lineTo(mid.dx - 1.6 * s, mid.dy)
      ..close();
    canvas.drawPath(thigh, Paint()..color = legColor);
    // Shaded boot / greave
    final boot = Path()
      ..moveTo(mid.dx - 1.7 * s, mid.dy)
      ..lineTo(mid.dx + 1.7 * s, mid.dy)
      ..lineTo(foot.dx + 2.2 * s, foot.dy)
      ..lineTo(foot.dx - 1.8 * s, foot.dy)
      ..close();
    canvas.drawPath(boot, Paint()..color = bootColor);
  }

  static void _drawTaperedArm(
    Canvas canvas,
    Offset shoulder,
    Offset hand,
    double s,
    Color color,
  ) {
    final dx = hand.dx - shoulder.dx;
    final dy = hand.dy - shoulder.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 0.01) return;
    final nx = -dy / len;
    final ny = dx / len;
    final r0 = 2.0 * s;
    final r1 = 1.4 * s;
    final arm = Path()
      ..moveTo(shoulder.dx + nx * r0, shoulder.dy + ny * r0)
      ..lineTo(hand.dx + nx * r1, hand.dy + ny * r1)
      ..lineTo(hand.dx - nx * r1, hand.dy - ny * r1)
      ..lineTo(shoulder.dx - nx * r0, shoulder.dy - ny * r0)
      ..close();
    canvas.drawPath(arm, Paint()..color = color);
    canvas.drawCircle(hand, 1.7 * s, Paint()..color = color);
  }

  /// Floating golden '!' pointer pin hovering over idle local villagers (AoM style!)
  static void _drawIdleExclamationPin(Canvas canvas, Offset center, double z) {
    final r = 8.5 * z.clamp(0.75, 1.35);
    // Downward pointer tail
    final tail = Path()
      ..moveTo(center.dx - r * 0.5, center.dy + r * 0.65)
      ..lineTo(center.dx + r * 0.5, center.dy + r * 0.65)
      ..lineTo(center.dx, center.dy + r * 1.45)
      ..close();
    canvas.drawPath(tail, Paint()..color = const Color(0xFFFFB300));

    // Fiery outer glow + dark bronze medallion + bold '!'
    canvas.drawCircle(center, r * 1.18, Paint()..color = const Color(0x55FF6D00));
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFF281B0E));
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = const Color(0xFFFFD54F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    // Bold golden '!' bar + dot
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(center.dx, center.dy - r * 0.18), width: r * 0.34, height: r * 0.92),
        Radius.circular(r * 0.15),
      ),
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.drawCircle(
      Offset(center.dx, center.dy + r * 0.52),
      r * 0.19,
      Paint()..color = const Color(0xFFFFF59D),
    );
  }

  static void _drawHealthBar(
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
      Rect.fromLTWH(rect.left + 0.6, rect.top + 0.6,
          (rect.width - 1.2) * ratio, rect.height - 1.2),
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

  static Color _shade(Color c, double delta) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness + delta).clamp(0.05, 0.95)).toColor();
  }
}

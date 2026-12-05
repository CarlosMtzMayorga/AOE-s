/// Interactive tactile RTS Minimap with terrain, resources, Fog of War, and viewport box.
library;

import 'package:flutter/material.dart';

import '../../engine/game_map.dart';
import '../../engine/models.dart';
import '../../engine/simulation.dart';
import '../../renderer/iso_camera.dart';

class MinimapWidget extends StatelessWidget {
  final RtsSimulation sim;
  final IsoCamera camera;
  final Size viewportSize;
  final void Function(double wx, double wy) onNavigate;
  final double size;

  const MinimapWidget({
    super.key,
    required this.sim,
    required this.camera,
    required this.viewportSize,
    required this.onNavigate,
    this.size = 132,
  });

  void _handlePointer(Offset localPos) {
    final wx = (localPos.dx / size).clamp(0.0, 1.0) * GameMap.width;
    final wy = (localPos.dy / size).clamp(0.0, 1.0) * GameMap.height;
    onNavigate(wx, wy);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size + 8,
      height: size + 8,
      decoration: BoxDecoration(
        color: const Color(0xFF1C1610),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFC8A054), width: 2.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0xAA000000),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _handlePointer(d.localPosition),
          onPanUpdate: (d) => _handlePointer(d.localPosition),
          child: CustomPaint(
            size: Size(size, size),
            painter: _MinimapPainter(
              sim: sim,
              camera: camera,
              viewportSize: viewportSize,
            ),
          ),
        ),
      ),
    );
  }
}

class _MinimapPainter extends CustomPainter {
  final RtsSimulation sim;
  final IsoCamera camera;
  final Size viewportSize;

  _MinimapPainter({
    required this.sim,
    required this.camera,
    required this.viewportSize,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cellW = size.width / GameMap.width;
    final cellH = size.height / GameMap.height;
    final fog = sim.fogForTeam(sim.localTeam);
    final paint = Paint()..style = PaintingStyle.fill;

    // 1. Terrain + Fog of War
    for (int y = 0; y < GameMap.height; y++) {
      for (int x = 0; x < GameMap.width; x++) {
        final idx = y * GameMap.width + x;
        final f = fog[idx];
        if (f == 0) {
          paint.color = const Color(0xFF12100E);
        } else {
          final base = _terrainColor(sim.map.terrain[idx]);
          paint.color =
              f == 1 ? Color.lerp(base, const Color(0xFF0E131D), 0.55)! : base;
        }
        canvas.drawRect(
          Rect.fromLTWH(x * cellW, y * cellH, cellW + 0.5, cellH + 0.5),
          paint,
        );
      }
    }

    // 2. Explored resources
    for (final r in sim.resources) {
      if (r.isDepleted) continue;
      if (sim.fogStateAt(sim.localTeam, r.tileX, r.tileY) == 0) continue;
      paint.color = switch (r.type) {
        ResourceType.wood => const Color(0xFF235224),
        ResourceType.food => const Color(0xFFD65A31),
        ResourceType.gold => const Color(0xFFFFD54F),
      };
      canvas.drawRect(
        Rect.fromLTWH(r.tileX * cellW, r.tileY * cellH, cellW + 0.8, cellH + 0.8),
        paint,
      );
    }

    // 3. Buildings
    for (final b in sim.buildings) {
      if (!b.isAlive) continue;
      final isAlly = !sim.areEnemies(sim.config.localPlayerId, b.playerId);
      final fogState = sim.fogStateAt(sim.localTeam, b.tileX, b.tileY);
      if (!isAlly && fogState == 0) continue;
      final palette = kPlayerColors[
          sim.players[b.playerId]!.config.colorIndex % kPlayerColors.length];
      paint.color = Color(palette.primaryArgb);
      canvas.drawRect(
        Rect.fromLTWH(
          b.tileX * cellW,
          b.tileY * cellH,
          b.tileSize * cellW + 1.2,
          b.tileSize * cellH + 1.2,
        ),
        paint,
      );
    }

    // 4. Units (enemy only if visible)
    for (final u in sim.units) {
      if (!u.isAlive) continue;
      final isAlly = !sim.areEnemies(sim.config.localPlayerId, u.playerId);
      if (!isAlly && !sim.isVisibleToTeam(sim.localTeam, u.x, u.y)) continue;
      final palette = kPlayerColors[
          sim.players[u.playerId]!.config.colorIndex % kPlayerColors.length];
      paint.color = Color(palette.accentArgb);
      canvas.drawCircle(
        Offset(u.x * cellW, u.y * cellH),
        u.type == UnitType.mythic ? 2.6 : 1.7,
        paint,
      );
    }

    // 5. Camera viewport indicator
    if (viewportSize.width > 0 && viewportSize.height > 0) {
      final tl = camera.screenToWorld(Offset.zero, viewportSize);
      final tr = camera.screenToWorld(Offset(viewportSize.width, 0), viewportSize);
      final br = camera.screenToWorld(
        Offset(viewportSize.width, viewportSize.height),
        viewportSize,
      );
      final bl = camera.screenToWorld(Offset(0, viewportSize.height), viewportSize);
      final path = Path()
        ..moveTo(tl.dx * cellW, tl.dy * cellH)
        ..lineTo(tr.dx * cellW, tr.dy * cellH)
        ..lineTo(br.dx * cellW, br.dy * cellH)
        ..lineTo(bl.dx * cellW, bl.dy * cellH)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xEEFFF8DC)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  static Color _terrainColor(TerrainType t) {
    switch (t) {
      case TerrainType.grass:
        return const Color(0xFF5D8A42);
      case TerrainType.grassLush:
        return const Color(0xFF4C7B37);
      case TerrainType.dirt:
        return const Color(0xFFA68B5B);
      case TerrainType.sand:
        return const Color(0xFFD5BE85);
      case TerrainType.shallowWater:
        return const Color(0xFF4295B5);
      case TerrainType.water:
        return const Color(0xFF1F638C);
      case TerrainType.cliff:
        return const Color(0xFF6B655D);
    }
  }

  @override
  bool shouldRepaint(covariant _MinimapPainter oldDelegate) => true;
}

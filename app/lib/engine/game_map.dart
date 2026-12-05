/// Procedural 48x48 RTS map generator, walkability grid, and A* pathfinder.
library;

import 'dart:collection';
import 'dart:math' as math;

import 'entities.dart';
import 'models.dart';
import 'rng.dart';

class GameMap {
  static const int width = 48;
  static const int height = 48;

  final MapPreset preset;
  final List<TerrainType> terrain;
  final List<double> elevation; // 0..1 subtle painterly shading
  final List<int> tileDecor; // 0 = none, 1..4 = wildflowers/pebbles/tufts
  final List<bool> buildingBlocked;
  final List<bool> resourceBlocked;
  final List<Vec2> spawnPoints;

  GameMap({
    required this.preset,
    required this.terrain,
    required this.elevation,
    required this.tileDecor,
    required this.spawnPoints,
  })  : buildingBlocked = List<bool>.filled(width * height, false),
        resourceBlocked = List<bool>.filled(width * height, false);

  bool inBounds(int tx, int ty) =>
      tx >= 0 && ty >= 0 && tx < width && ty < height;

  int index(int tx, int ty) => ty * width + tx;

  TerrainType terrainAt(int tx, int ty) {
    if (!inBounds(tx, ty)) return TerrainType.water;
    return terrain[index(tx, ty)];
  }

  bool isTerrainWalkable(int tx, int ty) {
    if (!inBounds(tx, ty)) return false;
    final t = terrain[index(tx, ty)];
    return t != TerrainType.water && t != TerrainType.cliff;
  }

  bool isWalkable(int tx, int ty) {
    if (!isTerrainWalkable(tx, ty)) return false;
    final idx = index(tx, ty);
    return !buildingBlocked[idx] && !resourceBlocked[idx];
  }

  bool canPlaceBuilding(int tileX, int tileY, int size) {
    for (int dy = 0; dy < size; dy++) {
      for (int dx = 0; dx < size; dx++) {
        final tx = tileX + dx;
        final ty = tileY + dy;
        if (!inBounds(tx, ty)) return false;
        final t = terrain[index(tx, ty)];
        if (t == TerrainType.water ||
            t == TerrainType.shallowWater ||
            t == TerrainType.cliff) {
          return false;
        }
        final idx = index(tx, ty);
        if (buildingBlocked[idx] || resourceBlocked[idx]) return false;
      }
    }
    return true;
  }

  void setBuildingBlocked(int tileX, int tileY, int size, bool blocked) {
    for (int dy = 0; dy < size; dy++) {
      for (int dx = 0; dx < size; dx++) {
        final tx = tileX + dx;
        final ty = tileY + dy;
        if (inBounds(tx, ty)) {
          buildingBlocked[index(tx, ty)] = blocked;
        }
      }
    }
  }

  void setResourceBlocked(int tileX, int tileY, bool blocked) {
    if (inBounds(tileX, tileY)) {
      resourceBlocked[index(tileX, tileY)] = blocked;
    }
  }

  /// Generates a balanced, scenic Age of Empires / AoM style map deterministically.
  static ({GameMap map, List<ResourceNode> resources}) generate({
    required int seed,
    required MapPreset preset,
    required int playerCount,
  }) {
    final rng = DeterministicRng(seed);
    final terrain = List<TerrainType>.filled(width * height, TerrainType.grass);
    final elevation = List<double>.filled(width * height, 0.45);
    final decor = List<int>.filled(width * height, 0);

    // Subtle organic multi-frequency elevation field
    final phaseA = rng.range(0, math.pi * 2);
    final phaseB = rng.range(0, math.pi * 2);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final idx = y * width + x;
        final n1 = math.sin(x * 0.16 + phaseA) * math.cos(y * 0.16 + phaseB);
        final n2 = math.sin((x + y) * 0.09 - phaseA) * 0.5;
        final e = (0.5 + 0.32 * n1 + 0.18 * n2).clamp(0.0, 1.0);
        elevation[idx] = e;
        if (e > 0.63) {
          terrain[idx] = TerrainType.grassLush;
        } else if (e < 0.25) {
          terrain[idx] = TerrainType.dirt;
        } else {
          terrain[idx] = TerrainType.grass;
        }
        if (rng.nextDouble() < 0.16) {
          decor[idx] = 1 + rng.nextInt(4);
        }
      }
    }

    // Scenic preset water/cliff geography
    if (preset == MapPreset.goldenValley) {
      // Two shimmering corner ponds + golden central plateau
      _carvePond(terrain, 24, 6, 4.2, rng);
      _carvePond(terrain, 24, 41, 4.2, rng);
      // Warm sunlit dirt roads converging toward central plateau
      for (int i = 9; i < 39; i++) {
        _paintSoftRoad(terrain, i, i);
        _paintSoftRoad(terrain, i, height - 1 - i);
      }
    } else if (preset == MapPreset.twinRivers) {
      // Diagonal river across the map with 3 wide shallow fords!
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final dist = ((x + y) - (width - 1)).abs() / 1.414;
          final wave = math.sin(x * 0.22 + phaseA) * 1.4;
          final d = (dist + wave).abs();
          final along = (x - y).abs();
          final isFord = along < 3.5 || (along > 16 && along < 21.5);
          if (d < 2.2) {
            terrain[y * width + x] =
                isFord ? TerrainType.shallowWater : TerrainType.water;
          } else if (d < 3.5) {
            terrain[y * width + x] = TerrainType.sand;
          }
        }
      }
    } else if (preset == MapPreset.titansPass) {
      // Rocky cliffs framing a contested heroic center pass
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final dx = x - 24;
          final dy = y - 24;
          final r = math.sqrt(dx * dx + dy * dy);
          final inNorthWall = (dx.abs() < 2.5 && dy < -7 && dy > -18);
          final inSouthWall = (dx.abs() < 2.5 && dy > 7 && dy < 18);
          if (inNorthWall || inSouthWall) {
            terrain[y * width + x] = TerrainType.cliff;
          } else if (r < 6.5) {
            terrain[y * width + x] = TerrainType.dirt;
          }
        }
      }
      _carvePond(terrain, 6, 24, 3.6, rng);
      _carvePond(terrain, 41, 24, 3.6, rng);
    }

    // Balanced corner/edge spawn points for up to 4 players
    final allSpawns = [
      Vec2(9.0, 9.0),
      Vec2(38.0, 38.0),
      Vec2(38.0, 9.0),
      Vec2(9.0, 38.0),
    ];
    final spawns = allSpawns.take(math.max(2, playerCount)).toList();

    // Flatten and clear lush grass around every player's base
    for (final s in spawns) {
      final sx = s.x.round();
      final sy = s.y.round();
      for (int dy = -6; dy <= 6; dy++) {
        for (int dx = -6; dx <= 6; dx++) {
          final tx = sx + dx;
          final ty = sy + dy;
          if (tx >= 1 && ty >= 1 && tx < width - 1 && ty < height - 1) {
            if (dx * dx + dy * dy <= 38) {
              terrain[ty * width + tx] =
                  (dx * dx + dy * dy <= 10) ? TerrainType.dirt : TerrainType.grass;
            }
          }
        }
      }
    }

    final map = GameMap(
      preset: preset,
      terrain: terrain,
      elevation: elevation,
      tileDecor: decor,
      spawnPoints: spawns,
    );

    final resources = <ResourceNode>[];
    int nextResId = 10000;

    void tryAddResource(int tx, int ty, ResourceType type, int amount) {
      if (!map.inBounds(tx, ty)) return;
      if (tx <= 1 || ty <= 1 || tx >= width - 2 || ty >= height - 2) return;
      final t = map.terrainAt(tx, ty);
      if (t == TerrainType.water ||
          t == TerrainType.shallowWater ||
          t == TerrainType.cliff) {
        return;
      }
      if (map.resourceBlocked[map.index(tx, ty)]) return;
      // Don't place directly on top of a spawn TC footprint
      for (final s in spawns) {
        if ((tx - s.x).abs() < 3.6 && (ty - s.y).abs() < 3.6) return;
      }
      map.setResourceBlocked(tx, ty, true);
      resources.add(ResourceNode(
        id: nextResId++,
        type: type,
        x: tx + 0.5,
        y: ty + 0.5,
        tileX: tx,
        tileY: ty,
        variant: rng.nextInt(3),
        remaining: amount,
      ));
    }

    // Fair guaranteed starting resources near every player's Town Center
    for (final s in spawns) {
      final sx = s.x.round();
      final sy = s.y.round();
      final dirX = sx < 24 ? 1 : -1;
      final dirY = sy < 24 ? 1 : -1;

      // Nearby wood grove (7 trees)
      final woodCenterX = sx - dirX * 5;
      final woodCenterY = sy + dirY * 1;
      for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
          if (rng.nextDouble() < 0.78) {
            tryAddResource(woodCenterX + dx, woodCenterY + dy, ResourceType.wood, 180);
          }
        }
      }

      // Nearby food berry grove (5 bushes)
      final foodX = sx + dirX * 5;
      final foodY = sy - dirY * 2;
      for (final offset in const [
        [0, 0],
        [1, 0],
        [0, 1],
        [-1, 1],
        [1, 1],
      ]) {
        tryAddResource(foodX + offset[0], foodY + offset[1], ResourceType.food, 200);
      }

      // Nearby gold vein (4 rich nodes)
      final goldX = sx + dirX * 2;
      final goldY = sy + dirY * 6;
      for (final offset in const [
        [0, 0],
        [1, 0],
        [0, 1],
        [1, 1],
      ]) {
        tryAddResource(goldX + offset[0], goldY + offset[1], ResourceType.gold, 380);
      }
    }

    // Contested center rich gold & ancient pine groves
    for (final offset in const [
      [23, 23],
      [24, 23],
      [23, 24],
      [24, 24],
      [22, 24],
      [25, 23],
    ]) {
      tryAddResource(offset[0], offset[1], ResourceType.gold, 650);
    }

    // Scenic forest clusters across the map
    for (int grove = 0; grove < 16; grove++) {
      final gx = 4 + rng.nextInt(width - 8);
      final gy = 4 + rng.nextInt(height - 8);
      for (int t = 0; t < 8; t++) {
        final tx = gx + rng.nextInt(5) - 2;
        final ty = gy + rng.nextInt(5) - 2;
        tryAddResource(tx, ty, ResourceType.wood, 180);
      }
    }

    // Extra scattered berry patches and expansion gold veins
    for (int p = 0; p < 6; p++) {
      final bx = 7 + rng.nextInt(width - 14);
      final by = 7 + rng.nextInt(height - 14);
      tryAddResource(bx, by, ResourceType.food, 220);
      tryAddResource(bx + 1, by, ResourceType.food, 220);
      tryAddResource(bx, by + 1, ResourceType.food, 220);
    }
    for (int g = 0; g < 4; g++) {
      final gx = 8 + rng.nextInt(width - 16);
      final gy = 8 + rng.nextInt(height - 16);
      tryAddResource(gx, gy, ResourceType.gold, 420);
      tryAddResource(gx + 1, gy, ResourceType.gold, 420);
    }

    return (map: map, resources: resources);
  }

  static void _carvePond(
    List<TerrainType> terrain,
    int cx,
    int cy,
    double radius,
    DeterministicRng rng,
  ) {
    for (int dy = -6; dy <= 6; dy++) {
      for (int dx = -6; dx <= 6; dx++) {
        final tx = cx + dx;
        final ty = cy + dy;
        if (tx < 0 || ty < 0 || tx >= width || ty >= height) continue;
        final d = math.sqrt(dx * dx + dy * dy) + rng.range(-0.35, 0.35);
        if (d < radius * 0.72) {
          terrain[ty * width + tx] = TerrainType.water;
        } else if (d < radius) {
          terrain[ty * width + tx] = TerrainType.shallowWater;
        } else if (d < radius + 1.1) {
          terrain[ty * width + tx] = TerrainType.sand;
        }
      }
    }
  }

  static void _paintSoftRoad(List<TerrainType> terrain, int x, int y) {
    if (x < 2 || y < 2 || x >= width - 2 || y >= height - 2) return;
    final idx = y * width + x;
    if (terrain[idx] == TerrainType.grass ||
        terrain[idx] == TerrainType.grassLush) {
      terrain[idx] = TerrainType.dirt;
    }
  }

  /// Finds the closest walkable tile to (tx, ty) within maxRadius.
  (int, int)? findNearestWalkable(int tx, int ty, {int maxRadius = 6}) {
    final clampedX = tx.clamp(0, width - 1);
    final clampedY = ty.clamp(0, height - 1);
    if (isWalkable(clampedX, clampedY)) return (clampedX, clampedY);
    for (int r = 1; r <= maxRadius; r++) {
      for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
          if (dx.abs() != r && dy.abs() != r) continue;
          final nx = clampedX + dx;
          final ny = clampedY + dy;
          if (isWalkable(nx, ny)) return (nx, ny);
        }
      }
    }
    return null;
  }

  /// Fast grid A* pathfinder with diagonal movement and node cap for 60 FPS mobile play.
  List<Vec2> findPath(
    double startX,
    double startY,
    double goalX,
    double goalY, {
    int maxExpansions = 320,
  }) {
    final sx = startX.floor().clamp(0, width - 1);
    final sy = startY.floor().clamp(0, height - 1);
    final rawGx = goalX.floor().clamp(0, width - 1);
    final rawGy = goalY.floor().clamp(0, height - 1);

    final nearestGoal = findNearestWalkable(rawGx, rawGy, maxRadius: 5);
    if (nearestGoal == null) {
      return [Vec2(goalX.clamp(0.5, width - 0.5), goalY.clamp(0.5, height - 0.5))];
    }
    final gx = nearestGoal.$1;
    final gy = nearestGoal.$2;
    if (sx == gx && sy == gy) {
      return [Vec2(goalX.clamp(0.5, width - 0.5), goalY.clamp(0.5, height - 0.5))];
    }

    final startIdx = index(sx, sy);
    final goalIdx = index(gx, gy);

    final gScore = <int, double>{startIdx: 0.0};
    final cameFrom = <int, int>{};
    final closed = HashSet<int>();
    final open = <_PathNode>[
      _PathNode(startIdx, _heuristic(sx, sy, gx, gy)),
    ];

    int bestIdx = startIdx;
    double bestDist = _heuristic(sx, sy, gx, gy);
    int expansions = 0;

    const dirs = [
      [1, 0, 1.0],
      [-1, 0, 1.0],
      [0, 1, 1.0],
      [0, -1, 1.0],
      [1, 1, 1.414],
      [-1, 1, 1.414],
      [1, -1, 1.414],
      [-1, -1, 1.414],
    ];

    while (open.isNotEmpty && expansions < maxExpansions) {
      // Pop lowest f-score
      int bestPos = 0;
      for (int i = 1; i < open.length; i++) {
        if (open[i].f < open[bestPos].f) bestPos = i;
      }
      final current = open.removeAt(bestPos);
      if (closed.contains(current.idx)) continue;
      closed.add(current.idx);
      expansions++;

      if (current.idx == goalIdx) {
        bestIdx = goalIdx;
        break;
      }

      final cx = current.idx % width;
      final cy = current.idx ~/ width;
      final h = _heuristic(cx, cy, gx, gy);
      if (h < bestDist) {
        bestDist = h;
        bestIdx = current.idx;
      }

      final currentG = gScore[current.idx]!;

      for (final d in dirs) {
        final dx = d[0] as int;
        final dy = d[1] as int;
        final cost = d[2] as double;
        final nx = cx + dx;
        final ny = cy + dy;
        if (!inBounds(nx, ny)) continue;
        final nIdx = index(nx, ny);
        if (closed.contains(nIdx)) continue;
        if (nIdx != goalIdx && !isWalkable(nx, ny)) continue;
        // Prevent corner clipping diagonally through walls/buildings
        if (dx != 0 && dy != 0) {
          if (!isWalkable(cx + dx, cy) || !isWalkable(cx, cy + dy)) continue;
        }

        final tentativeG = currentG + cost;
        final prevG = gScore[nIdx];
        if (prevG == null || tentativeG < prevG) {
          cameFrom[nIdx] = current.idx;
          gScore[nIdx] = tentativeG;
          open.add(_PathNode(nIdx, tentativeG + _heuristic(nx, ny, gx, gy)));
        }
      }
    }

    final reversed = <Vec2>[];
    int cur = bestIdx;
    while (cur != startIdx && cameFrom.containsKey(cur)) {
      final tx = cur % width;
      final ty = cur ~/ width;
      reversed.add(Vec2(tx + 0.5, ty + 0.5));
      cur = cameFrom[cur]!;
    }
    final result = reversed.reversed.toList();
    if (bestIdx == goalIdx && isWalkable(rawGx, rawGy)) {
      if (result.isNotEmpty) result.removeLast();
      result.add(
        Vec2(goalX.clamp(0.5, width - 0.5), goalY.clamp(0.5, height - 0.5)),
      );
    }
    return result;
  }

  static double _heuristic(int ax, int ay, int bx, int by) {
    final dx = (ax - bx).abs().toDouble();
    final dy = (ay - by).abs().toDouble();
    return (dx + dy) - 0.586 * math.min(dx, dy);
  }
}

class _PathNode {
  final int idx;
  final double f;
  _PathNode(this.idx, this.f);
}

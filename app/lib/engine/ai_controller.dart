/// Deterministic RTS AI Controller (runs identically on all clients in lockstep).
library;

import 'dart:math' as math;

import 'commands.dart';
import 'entities.dart';
import 'models.dart';
import 'simulation.dart';

class RtsAiController {
  final int playerId;
  final AiDifficulty difficulty;
  int _lastDecisionTick = 0;
  int _waveCounter = 0;

  RtsAiController({
    required this.playerId,
    required this.difficulty,
  });

  int get _decisionIntervalTicks {
    switch (difficulty) {
      case AiDifficulty.easy:
        return 75; // every 3.75s
      case AiDifficulty.normal:
        return 42; // every 2.1s
      case AiDifficulty.hard:
        return 24; // every 1.2s
    }
  }

  int get _desiredVillagers {
    switch (difficulty) {
      case AiDifficulty.easy:
        return 6;
      case AiDifficulty.normal:
        return 9;
      case AiDifficulty.hard:
        return 13;
    }
  }

  int get _attackWaveSize {
    switch (difficulty) {
      case AiDifficulty.easy:
        return 4;
      case AiDifficulty.normal:
        return 6;
      case AiDifficulty.hard:
        return 8;
    }
  }

  List<GameCommand> think(RtsSimulation sim) {
    if (sim.tick - _lastDecisionTick < _decisionIntervalTicks) return const [];
    _lastDecisionTick = sim.tick;

    final player = sim.players[playerId];
    if (player == null || player.defeated) return const [];

    final cmds = <GameCommand>[];

    final myBuildings =
        sim.buildings.where((b) => b.playerId == playerId && b.isAlive).toList();
    final myUnits =
        sim.units.where((u) => u.playerId == playerId && u.isAlive).toList();
    if (myBuildings.isEmpty && myUnits.isEmpty) return const [];

    final tc = myBuildings
        .where((b) => b.type == BuildingType.townCenter && b.isComplete)
        .firstOrNull;
    final villagers =
        myUnits.where((u) => u.type == UnitType.villager).toList();
    final military =
        myUnits.where((u) => u.type != UnitType.villager).toList();

    final popUsed = sim.populationUsed(playerId);
    final popCap = sim.populationCap(playerId);

    // 1. Train villagers up to target count
    if (tc != null &&
        villagers.length + tc.trainQueue.length < _desiredVillagers &&
        tc.trainQueue.length < 2 &&
        popUsed + 1 <= popCap &&
        player.resources.canAfford(kUnitSpecs[UnitType.villager]!.cost)) {
      cmds.add(GameCommand(
        type: CommandType.train,
        playerId: playerId,
        targetId: tc.id,
        unitType: UnitType.villager,
      ));
    }

    // 2. Finish any incomplete buildings
    final incomplete = myBuildings.where((b) => !b.isComplete).firstOrNull;
    if (incomplete != null && villagers.isNotEmpty) {
      final builders = villagers.where((v) => v.buildTargetId == incomplete.id);
      if (builders.isEmpty) {
        final chosen = villagers.first;
        cmds.add(GameCommand(
          type: CommandType.repair,
          playerId: playerId,
          entityIds: [chosen.id],
          targetId: incomplete.id,
        ));
      }
    }

    // 3. Assign idle villagers with balanced Wood / Food / Gold ratio
    final idleVillagers = villagers
        .where((v) =>
            v.targetResourceId < 0 &&
            v.buildTargetId < 0 &&
            !v.hasMoveOrder &&
            !v.returningToDropOff)
        .toList();
    for (int i = 0; i < idleVillagers.length; i++) {
      final v = idleVillagers[i];
      final desiredRes = _pickNeededResource(sim, player, i);
      final node = _findClosestResource(sim, v.x, v.y, desiredRes);
      if (node != null) {
        cmds.add(GameCommand(
          type: CommandType.gather,
          playerId: playerId,
          entityIds: [v.id],
          targetId: node.id,
        ));
      }
    }

    // 4. Construct key buildings if missing
    if (tc != null && villagers.isNotEmpty && incomplete == null) {
      final hasBarracks =
          myBuildings.any((b) => b.type == BuildingType.barracks);
      final hasRange =
          myBuildings.any((b) => b.type == BuildingType.archeryRange);
      final hasBlacksmith =
          myBuildings.any((b) => b.type == BuildingType.blacksmith);
      final towerCount =
          myBuildings.where((b) => b.type == BuildingType.tower).length;

      BuildingType? toBuild;
      if (popCap - popUsed <= 2 && popCap < RtsSimulation.maxPopulation) {
        toBuild = BuildingType.house;
      } else if (!hasBarracks) {
        toBuild = BuildingType.barracks;
      } else if (!hasRange && villagers.length >= 5) {
        toBuild = BuildingType.archeryRange;
      } else if (!hasBlacksmith && villagers.length >= 6) {
        toBuild = BuildingType.blacksmith;
      } else if (towerCount < (difficulty == AiDifficulty.hard ? 2 : 1) &&
          military.length >= 3) {
        toBuild = BuildingType.tower;
      }

      if (toBuild != null &&
          player.resources.canAfford(kBuildingSpecs[toBuild]!.cost)) {
        final spot = _findBuildSpot(sim, tc.centerX, tc.centerY, toBuild);
        if (spot != null) {
          cmds.add(GameCommand(
            type: CommandType.build,
            playerId: playerId,
            entityIds: [villagers.first.id],
            buildingType: toBuild,
            targetX: spot.$1.toDouble(),
            targetY: spot.$2.toDouble(),
          ));
        }
      }
    }

    // 5. Advance Ages at Town Center, research Blacksmith upgrades & Tower upgrades!
    if (tc != null && tc.activeResearch == null) {
      if (player.age == AgeLevel.archaic &&
          villagers.length >= 6 &&
          player.resources.canAfford(kUpgradeSpecs[UpgradeType.ageClassical]!.cost)) {
        cmds.add(GameCommand(
          type: CommandType.upgrade,
          playerId: playerId,
          targetId: tc.id,
          upgradeType: UpgradeType.ageClassical,
        ));
      } else if (player.age == AgeLevel.classical &&
          military.length >= 4 &&
          player.resources.canAfford(kUpgradeSpecs[UpgradeType.ageMythic]!.cost)) {
        cmds.add(GameCommand(
          type: CommandType.upgrade,
          playerId: playerId,
          targetId: tc.id,
          upgradeType: UpgradeType.ageMythic,
        ));
      }
    }

    final blacksmith = myBuildings
        .where((b) =>
            b.type == BuildingType.blacksmith &&
            b.isComplete &&
            b.activeResearch == null)
        .firstOrNull;
    if (blacksmith != null) {
      for (final upg in blacksmith.spec.upgrades) {
        final spec = kUpgradeSpecs[upg]!;
        if (!player.completedUpgrades.contains(upg) &&
            player.hasAge(spec.requiredAge) &&
            player.resources.canAfford(spec.cost)) {
          cmds.add(GameCommand(
            type: CommandType.upgrade,
            playerId: playerId,
            targetId: blacksmith.id,
            upgradeType: upg,
          ));
          break;
        }
      }
    }

    final tower = myBuildings
        .where((b) =>
            b.type == BuildingType.tower &&
            b.isComplete &&
            b.activeResearch == null)
        .firstOrNull;
    if (tower != null) {
      for (final upg in tower.spec.upgrades) {
        final spec = kUpgradeSpecs[upg]!;
        final prereqOk = spec.prerequisite == null ||
            player.completedUpgrades.contains(spec.prerequisite);
        if (!player.completedUpgrades.contains(upg) &&
            prereqOk &&
            player.hasAge(spec.requiredAge) &&
            player.resources.canAfford(spec.cost)) {
          cmds.add(GameCommand(
            type: CommandType.upgrade,
            playerId: playerId,
            targetId: tower.id,
            upgradeType: upg,
          ));
          break;
        }
      }
    }

    // 6. Train balanced military army (Infantry, Archers, Cavalry in Age II, Minotaur in Age III!)
    for (final b in myBuildings) {
      if (!b.isComplete || b.trainQueue.length >= 2) continue;
      if (b.type == BuildingType.barracks) {
        final wantMythic = player.hasAge(AgeLevel.mythic) &&
            military.length >= 4 &&
            player.resources.canAfford(kUnitSpecs[UnitType.mythic]!.cost) &&
            popUsed + kUnitSpecs[UnitType.mythic]!.popCost <= popCap;
        final unitToTrain = wantMythic ? UnitType.mythic : UnitType.infantry;
        final spec = kUnitSpecs[unitToTrain]!;
        if (player.hasAge(spec.requiredAge) &&
            popUsed + spec.popCost <= popCap &&
            player.resources.canAfford(spec.cost)) {
          cmds.add(GameCommand(
            type: CommandType.train,
            playerId: playerId,
            targetId: b.id,
            unitType: unitToTrain,
          ));
        }
      } else if (b.type == BuildingType.archeryRange) {
        final archerCount =
            military.where((u) => u.type == UnitType.archer).length;
        final cavCount =
            military.where((u) => u.type == UnitType.cavalry).length;
        final canTrainCav = player.hasAge(AgeLevel.classical);
        final unitToTrain = (canTrainCav && cavCount < archerCount ~/ 2)
            ? UnitType.cavalry
            : UnitType.archer;
        final spec = kUnitSpecs[unitToTrain]!;
        if (player.hasAge(spec.requiredAge) &&
            popUsed + spec.popCost <= popCap &&
            player.resources.canAfford(spec.cost)) {
          cmds.add(GameCommand(
            type: CommandType.train,
            playerId: playerId,
            targetId: b.id,
            unitType: unitToTrain,
          ));
        }
      }
    }

    // 7. Base defense: if enemy is near our base, rally military to defend
    if (tc != null && military.isNotEmpty) {
      final threat = sim.findClosestEnemyUnit(
        playerId,
        tc.centerX,
        tc.centerY,
        11.0,
      );
      if (threat != null) {
        final idleOrFree = military
            .where((u) => u.targetUnitId < 0 && u.targetBuildingId < 0)
            .map((u) => u.id)
            .toList();
        if (idleOrFree.isNotEmpty) {
          cmds.add(GameCommand(
            type: CommandType.attackMove,
            playerId: playerId,
            entityIds: idleOrFree,
            targetX: threat.x,
            targetY: threat.y,
          ));
          return cmds;
        }
      }
    }

    // 8. Launch coordinated attack wave when army reaches threshold
    final idleMilitary = military
        .where((u) =>
            u.targetUnitId < 0 && u.targetBuildingId < 0 && !u.hasMoveOrder)
        .toList();
    if (idleMilitary.length >= _attackWaveSize) {
      final target = _pickEnemyTarget(sim);
      if (target != null) {
        _waveCounter++;
        cmds.add(GameCommand(
          type: CommandType.attackMove,
          playerId: playerId,
          entityIds: idleMilitary.map((u) => u.id).toList(),
          targetX: target.$1,
          targetY: target.$2,
        ));
      }
    }

    return cmds;
  }

  ResourceType _pickNeededResource(
    RtsSimulation sim,
    PlayerRuntimeState player,
    int offset,
  ) {
    final r = player.resources;
    if (r.food < 120) return ResourceType.food;
    if (r.wood < 140) return ResourceType.wood;
    if (r.gold < 110) return ResourceType.gold;
    final cycle = (sim.tick + offset + _waveCounter) % 3;
    return ResourceType.values[cycle];
  }

  ResourceNode? _findClosestResource(
    RtsSimulation sim,
    double x,
    double y,
    ResourceType type,
  ) {
    ResourceNode? best;
    double bestDist = double.infinity;
    for (final r in sim.resources) {
      if (r.isDepleted || r.type != type) continue;
      final dx = r.x - x;
      final dy = r.y - y;
      final d = dx * dx + dy * dy;
      if (d < bestDist) {
        bestDist = d;
        best = r;
      }
    }
    return best;
  }

  (int, int)? _findBuildSpot(
    RtsSimulation sim,
    double baseX,
    double baseY,
    BuildingType type,
  ) {
    final size = kBuildingSpecs[type]!.tileSize;
    final bx = baseX.round();
    final by = baseY.round();
    for (int radius = 4; radius <= 11; radius += 1) {
      for (int angleStep = 0; angleStep < 16; angleStep++) {
        final angle = angleStep * (math.pi * 2 / 16) + (type.index * 0.4);
        final tx = bx + (math.cos(angle) * radius).round();
        final ty = by + (math.sin(angle) * radius).round();
        if (sim.map.canPlaceBuilding(tx, ty, size)) {
          return (tx, ty);
        }
      }
    }
    return null;
  }

  (double, double)? _pickEnemyTarget(RtsSimulation sim) {
    for (final b in sim.buildings) {
      if (b.isAlive && sim.areEnemies(playerId, b.playerId)) {
        return (b.centerX, b.centerY);
      }
    }
    for (final u in sim.units) {
      if (u.isAlive && sim.areEnemies(playerId, u.playerId)) {
        return (u.x, u.y);
      }
    }
    return null;
  }
}

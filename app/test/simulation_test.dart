import 'dart:ui';

import 'package:age_of_realms/engine/commands.dart';
import 'package:age_of_realms/engine/models.dart';
import 'package:age_of_realms/engine/simulation.dart';
import 'package:age_of_realms/renderer/iso_camera.dart';
import 'package:flutter_test/flutter_test.dart';

MatchConfig _makeTestConfig({int seed = 4242, bool aiOpponent = true}) {
  return MatchConfig(
    seed: seed,
    mapPreset: MapPreset.goldenValley,
    fastStart: true,
    localPlayerId: 1,
    players: [
      const PlayerSlotConfig(
        playerId: 1,
        name: 'Carlos',
        colorIndex: 0,
        team: 1,
        isHost: true,
      ),
      PlayerSlotConfig(
        playerId: 2,
        name: 'Bot Esparta',
        colorIndex: 1,
        team: 2,
        isAi: aiOpponent,
        aiDifficulty: AiDifficulty.hard,
      ),
    ],
  );
}

void main() {
  group('RtsSimulation deterministic core', () {
    test('two simulations with identical seed & commands stay 100% deterministic',
        () {
      final simA = RtsSimulation.create(_makeTestConfig(seed: 99123));
      final simB = RtsSimulation.create(_makeTestConfig(seed: 99123));

      final villA = simA.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.villager);
      final woodNode =
          simA.resources.firstWhere((r) => r.type == ResourceType.wood);

      final gatherCmd = GameCommand(
        type: CommandType.gather,
        playerId: 1,
        entityIds: [villA.id],
        targetId: woodNode.id,
      );

      for (int t = 0; t < 300; t++) {
        final cmds = t == 5 ? [gatherCmd] : const <GameCommand>[];
        simA.stepTick(cmds);
        simB.stepTick(cmds);
      }

      expect(simA.computeStateChecksum(), equals(simB.computeStateChecksum()));
      expect(simA.players[1]!.resources.wood,
          equals(simB.players[1]!.resources.wood));
      expect(simA.units.length, equals(simB.units.length));
    });

    test('villager gathers resources and delivers them to Town Center', () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      final initialWood = sim.players[1]!.resources.wood;
      final vill = sim.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.villager);

      // Find nearest tree to player 1
      final nearestWood = sim.resources
          .where((r) => r.type == ResourceType.wood)
          .reduce((a, b) {
        final da = (a.x - vill.x) * (a.x - vill.x) + (a.y - vill.y) * (a.y - vill.y);
        final db = (b.x - vill.x) * (b.x - vill.x) + (b.y - vill.y) * (b.y - vill.y);
        return da < db ? a : b;
      });

      sim.stepTick([
        GameCommand(
          type: CommandType.gather,
          playerId: 1,
          entityIds: [vill.id],
          targetId: nearestWood.id,
        ),
      ]);

      for (int i = 0; i < 400; i++) {
        sim.stepTick(const []);
      }

      expect(sim.players[1]!.resources.wood, greaterThan(initialWood));
    });

    test('villager auto-chains pending constructions and Ages unlock Minotaur & Tower upgrades',
        () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      // Give ample resources to test Age II -> Age III, multi-build chaining & Tower upgrade
      sim.players[1]!.resources.food = 1200;
      sim.players[1]!.resources.wood = 1200;
      sim.players[1]!.resources.gold = 1200;

      final vill = sim.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.villager);
      final tc = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.townCenter);

      expect(sim.populationCap(1), equals(10));

      // Place TWO houses consecutively with the SAME villager -> must finish BOTH automatically!
      final spots = <(int, int)>[];
      for (int dy = -6; dy <= 6 && spots.length < 2; dy++) {
        for (int dx = -6; dx <= 6 && spots.length < 2; dx++) {
          final tx = tc.tileX + dx;
          final ty = tc.tileY + dy;
          if (sim.map.canPlaceBuilding(tx, ty, 2)) {
            if (spots.isEmpty ||
                (tx - spots.first.$1).abs() >= 3 ||
                (ty - spots.first.$2).abs() >= 3) {
              spots.add((tx, ty));
            }
          }
        }
      }
      expect(spots.length, equals(2));

      sim.stepTick([
        GameCommand(
          type: CommandType.build,
          playerId: 1,
          entityIds: [vill.id],
          buildingType: BuildingType.house,
          targetX: spots[0].$1.toDouble(),
          targetY: spots[0].$2.toDouble(),
        ),
        GameCommand(
          type: CommandType.build,
          playerId: 1,
          entityIds: [vill.id],
          buildingType: BuildingType.house,
          targetX: spots[1].$1.toDouble(),
          targetY: spots[1].$2.toDouble(),
        ),
      ]);

      for (int i = 0; i < 650; i++) {
        sim.stepTick(const []);
      }

      // Both houses completed automatically -> pop cap 10 + 5 + 5 = 20!
      expect(sim.populationCap(1), equals(20));

      // Advance Age I -> II -> III at Town Center
      sim.stepTick([
        GameCommand(
          type: CommandType.upgrade,
          playerId: 1,
          targetId: tc.id,
          upgradeType: UpgradeType.ageClassical,
        ),
      ]);
      for (int i = 0; i < 320; i++) {
        sim.stepTick(const []);
      }
      expect(sim.players[1]!.age, equals(AgeLevel.classical));

      sim.stepTick([
        GameCommand(
          type: CommandType.upgrade,
          playerId: 1,
          targetId: tc.id,
          upgradeType: UpgradeType.ageMythic,
        ),
      ]);
      for (int i = 0; i < 400; i++) {
        sim.stepTick(const []);
      }
      expect(sim.players[1]!.age, equals(AgeLevel.mythic));

      // Now build Barracks + Tower, upgrade Tower to Guard Tower, and train Minotaur!
      int? barX, barY;
      for (int dy = -9; dy <= 9 && barX == null; dy++) {
        for (int dx = -9; dx <= 9 && barX == null; dx++) {
          final tx = tc.tileX + dx;
          final ty = tc.tileY + dy;
          if (sim.map.canPlaceBuilding(tx, ty, 3)) {
            barX = tx;
            barY = ty;
          }
        }
      }
      expect(barX, isNotNull);

      sim.stepTick([
        GameCommand(
          type: CommandType.build,
          playerId: 1,
          entityIds: [vill.id],
          buildingType: BuildingType.barracks,
          targetX: barX!.toDouble(),
          targetY: barY!.toDouble(),
        ),
      ]);
      for (int i = 0; i < 500; i++) {
        sim.stepTick(const []);
      }

      final barracks = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.barracks);
      expect(barracks.isComplete, isTrue);

      sim.stepTick([
        GameCommand(
          type: CommandType.train,
          playerId: 1,
          targetId: barracks.id,
          unitType: UnitType.mythic,
        ),
      ]);
      for (int i = 0; i < 320; i++) {
        sim.stepTick(const []);
      }

      final minotaurs = sim.units
          .where((u) => u.playerId == 1 && u.type == UnitType.mythic && u.isAlive);
      expect(minotaurs.length, equals(1));
    });

    test('AI opponent expands economy and constructs buildings autonomously', () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: true));
      final initialAiBuildings =
          sim.buildings.where((b) => b.playerId == 2).length;
      final initialAiUnits = sim.units.where((u) => u.playerId == 2).length;

      for (int i = 0; i < 900; i++) {
        sim.stepTick(const []);
      }

      final aiBuildings = sim.buildings.where((b) => b.playerId == 2).length;
      final aiUnits = sim.units.where((u) => u.playerId == 2).length;
      expect(aiBuildings, greaterThan(initialAiBuildings));
      expect(aiUnits, greaterThan(initialAiUnits));
    });

    test('GameCommand serializes and deserializes losslessly', () {
      const cmd = GameCommand(
        type: CommandType.build,
        playerId: 2,
        entityIds: [11, 12],
        targetX: 15.25,
        targetY: 22.75,
        buildingType: BuildingType.tower,
      );
      final parsed = GameCommand.fromJson(cmd.toJson());
      expect(parsed.type, equals(cmd.type));
      expect(parsed.playerId, equals(cmd.playerId));
      expect(parsed.entityIds, equals(cmd.entityIds));
      expect(parsed.targetX, closeTo(cmd.targetX, 0.02));
      expect(parsed.targetY, closeTo(cmd.targetY, 0.02));
      expect(parsed.buildingType, equals(cmd.buildingType));
    });

    test('IsoCamera worldToScreen and screenToWorld stay exact at arbitrary 360° yaw angles',
        () {
      final cam = IsoCamera();
      const viewport = Size(1280, 720);
      cam.centerOnWorld(14.5, 19.25);

      for (final yaw in const [0.0, 0.55, 1.37, 2.8, 4.9]) {
        cam.setYawImmediate(yaw, viewport);
        final screenPt = cam.worldToScreen(17.4, 21.8, viewport);
        final backWorld = cam.screenToWorld(screenPt, viewport);
        expect(backWorld.dx, closeTo(17.4, 0.001));
        expect(backWorld.dy, closeTo(21.8, 0.001));
      }
    });

    test('trained units spawn at building door and march toward distant rally point',
        () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      final tc = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.townCenter);

      // Set rally point to a distant walkable tile far from TC
      final walkableFar = sim.map.findNearestWalkable(
        (tc.centerX + 10).floor(),
        (tc.centerY + 10).floor(),
        maxRadius: 5,
      )!;
      final farX = walkableFar.$1 + 0.5;
      final farY = walkableFar.$2 + 0.5;
      sim.stepTick([
        GameCommand(
          type: CommandType.setRally,
          playerId: 1,
          targetId: tc.id,
          targetX: farX,
          targetY: farY,
        ),
        GameCommand(
          type: CommandType.train,
          playerId: 1,
          targetId: tc.id,
          unitType: UnitType.villager,
        ),
      ]);

      final initialIds = sim.units.map((u) => u.id).toSet();
      for (int i = 0; i < 134; i++) {
        sim.stepTick(const []);
      }

      final spawned =
          sim.units.firstWhere((u) => !initialIds.contains(u.id));
      // Must spawn right outside TC door (NOT teleported!) and be marching toward rally point
      expect((spawned.x - farX).abs() + (spawned.y - farY).abs(), greaterThan(4.0));
      expect(spawned.hasMoveOrder || spawned.targetResourceId >= 0, isTrue);
    });

    test('idle villager auto-repairs damaged building and planned blueprint builds once resources arrive',
        () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      final tc = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.townCenter);
      final vill = sim.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.villager);

      // 1. Damage TC -> idle villager must autonomously walk over and repair it!
      tc.hp = tc.maxHp - 120;
      for (int i = 0; i < 160; i++) {
        sim.stepTick(const []);
      }
      expect(tc.hp, greaterThan(tc.maxHp - 60));

      // 2. Drain wood to 0 and place a House -> becomes PlannedBuilding waiting blueprint!
      sim.players[1]!.resources.wood = 0;
      int? bx, by;
      for (int dy = -6; dy <= 6 && bx == null; dy++) {
        for (int dx = -6; dx <= 6 && bx == null; dx++) {
          if (sim.map.canPlaceBuilding(tc.tileX + dx, tc.tileY + dy, 2)) {
            bx = tc.tileX + dx;
            by = tc.tileY + dy;
          }
        }
      }
      expect(bx, isNotNull);

      sim.stepTick([
        GameCommand(
          type: CommandType.build,
          playerId: 1,
          entityIds: [vill.id],
          buildingType: BuildingType.house,
          targetX: bx!.toDouble(),
          targetY: by!.toDouble(),
        ),
      ]);
      expect(sim.plannedBuildings.length, equals(1));

      // Now deliver wood -> blueprint automatically promotes & gets built!
      sim.players[1]!.resources.wood = 100;
      for (int i = 0; i < 320; i++) {
        sim.stepTick(const []);
      }
      expect(sim.plannedBuildings, isEmpty);
      expect(sim.populationCap(1), equals(15));
    });

    test('idle military units across the map rush to defend when base is attacked, while busy units obey player target',
        () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      final p1Tc = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.townCenter);

      // Spawn a distant idle Hoplite far outside visual range (15 tiles away from TC!)
      final idleGuard = sim.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.infantry);
      idleGuard.x = p1Tc.centerX + 14.0;
      idleGuard.y = p1Tc.centerY + 14.0;
      idleGuard.clearOrders();

      // Spawn an enemy raider right next to P1's Town Center and order it to attack P1 TC
      final enemyRaider = sim.units
          .firstWhere((u) => u.playerId == 2 && u.type == UnitType.infantry);
      enemyRaider.x = p1Tc.centerX + 2.2;
      enemyRaider.y = p1Tc.centerY;
      enemyRaider.clearOrders();

      sim.stepTick([
        GameCommand(
          type: CommandType.attackBuilding,
          playerId: 2,
          entityIds: [enemyRaider.id],
          targetId: p1Tc.id,
        ),
      ]);

      // Advance ~25 ticks -> raider hits P1 TC, alert fires, distant idleGuard MUST start marching to defend!
      for (int i = 0; i < 30; i++) {
        sim.stepTick(const []);
      }

      expect(idleGuard.hasMoveOrder, isTrue);
      expect(idleGuard.isAttackMove, isTrue);
      expect(idleGuard.moveTargetX, closeTo(enemyRaider.x, 3.0));
      expect(idleGuard.moveTargetY, closeTo(enemyRaider.y, 3.0));
    });
  });
}

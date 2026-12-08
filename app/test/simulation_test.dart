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

    test('building a house raises population cap and barracks trains Minotaur',
        () {
      final sim = RtsSimulation.create(_makeTestConfig(aiOpponent: false));
      final vill = sim.units
          .firstWhere((u) => u.playerId == 1 && u.type == UnitType.villager);
      final tc = sim.buildings
          .firstWhere((b) => b.playerId == 1 && b.type == BuildingType.townCenter);

      final initialPopCap = sim.populationCap(1);
      expect(initialPopCap, equals(10));

      // Find valid tile near TC for a House
      int? buildX, buildY;
      for (int dy = -6; dy <= 6 && buildX == null; dy++) {
        for (int dx = -6; dx <= 6 && buildX == null; dx++) {
          final tx = tc.tileX + dx;
          final ty = tc.tileY + dy;
          if (sim.map.canPlaceBuilding(tx, ty, 2)) {
            buildX = tx;
            buildY = ty;
          }
        }
      }
      expect(buildX, isNotNull);

      sim.stepTick([
        GameCommand(
          type: CommandType.build,
          playerId: 1,
          entityIds: [vill.id],
          buildingType: BuildingType.house,
          targetX: buildX!.toDouble(),
          targetY: buildY!.toDouble(),
        ),
      ]);

      for (int i = 0; i < 350; i++) {
        sim.stepTick(const []);
      }

      expect(sim.populationCap(1), equals(15));

      // Now build Barracks and train a Mythic Minotaur
      int? barX, barY;
      for (int dy = -8; dy <= 8 && barX == null; dy++) {
        for (int dx = -8; dx <= 8 && barX == null; dx++) {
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

    test('IsoCamera worldToScreen and screenToWorld stay exact at all 4 rotation angles',
        () {
      final cam = IsoCamera();
      const viewport = Size(1280, 720);
      cam.centerOnWorld(14.5, 19.25);

      for (int step = 0; step < 4; step++) {
        final screenPt = cam.worldToScreen(17.4, 21.8, viewport);
        final backWorld = cam.screenToWorld(screenPt, viewport);
        expect(backWorld.dx, closeTo(17.4, 0.001));
        expect(backWorld.dy, closeTo(21.8, 0.001));
        cam.rotateBy(1, viewport);
      }
      expect(cam.rotationStep, equals(0));
    });
  });
}

/// Core deterministic RTS simulation engine (pure Dart, zero UI dependency).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'ai_controller.dart';
import 'commands.dart';
import 'entities.dart';
import 'game_map.dart';
import 'models.dart';
import 'rng.dart';

class RtsSimulation {
  static const double tickDuration = 0.05; // 20 simulation ticks/sec
  static const int maxPopulation = 60;

  final MatchConfig config;
  final DeterministicRng rng;
  final GameMap map;

  final Map<int, PlayerRuntimeState> players = {};
  final List<UnitEntity> units = [];
  final List<BuildingEntity> buildings = [];
  final List<PlannedBuilding> plannedBuildings = [];
  final List<ResourceNode> resources = [];
  final List<ProjectileEntity> projectiles = [];
  final List<VisualEffect> effects = [];
  final List<SoundCue> pendingSounds = [];
  final List<RtsAiController> _aiControllers = [];

  /// Fog of war per team: 0 = unexplored, 1 = explored, 2 = visible.
  final Map<int, Uint8List> _fogByTeam = {};

  int tick = 0;
  int _nextEntityId = 1;
  int? winningTeam;
  bool isMatchOver = false;

  RtsSimulation._({
    required this.config,
    required this.rng,
    required this.map,
    required List<ResourceNode> initialResources,
  }) {
    resources.addAll(initialResources);
    _initializePlayers();
    updateFogOfWar();
  }

  factory RtsSimulation.create(MatchConfig config) {
    final generated = GameMap.generate(
      seed: config.seed,
      preset: config.mapPreset,
      playerCount: config.players.length,
    );
    return RtsSimulation._(
      config: config,
      rng: DeterministicRng(config.seed ^ 0x5A17),
      map: generated.map,
      initialResources: generated.resources,
    );
  }

  double get matchTimeSeconds => tick * tickDuration;

  PlayerRuntimeState get localPlayer =>
      players[config.localPlayerId] ?? players.values.first;

  int get localTeam => localPlayer.config.team;

  Uint8List fogForTeam(int team) =>
      _fogByTeam.putIfAbsent(team, () => Uint8List(GameMap.width * GameMap.height));

  int fogStateAt(int team, int tx, int ty) {
    if (!map.inBounds(tx, ty)) return 0;
    return fogForTeam(team)[map.index(tx, ty)];
  }

  bool isVisibleToTeam(int team, double x, double y) {
    return fogStateAt(team, x.floor(), y.floor()) == 2;
  }

  bool areEnemies(int playerA, int playerB) {
    if (playerA == playerB) return false;
    final a = players[playerA];
    final b = players[playerB];
    if (a == null || b == null) return false;
    return a.config.team != b.config.team;
  }

  void _initializePlayers() {
    for (int i = 0; i < config.players.length; i++) {
      final slot = config.players[i];
      final startWood = config.fastStart ? 500 : 250;
      final startFood = config.fastStart ? 500 : 250;
      final startGold = config.fastStart ? 350 : 150;
      players[slot.playerId] = PlayerRuntimeState(
        config: slot,
        resources: ResourcePool(
          wood: startWood,
          food: startFood,
          gold: startGold,
        ),
      );
      _fogByTeam.putIfAbsent(
        slot.team,
        () => Uint8List(GameMap.width * GameMap.height),
      );

      final spawn = map.spawnPoints[i % map.spawnPoints.length];
      final tcX = (spawn.x - 1.5).round().clamp(2, GameMap.width - 5);
      final tcY = (spawn.y - 1.5).round().clamp(2, GameMap.height - 5);

      final tc = _spawnBuilding(
        playerId: slot.playerId,
        type: BuildingType.townCenter,
        tileX: tcX,
        tileY: tcY,
        complete: true,
      );

      // Spawn 3 starting villagers + 1 starting scout/hoplite in fastStart
      final offsets = const [
        [-0.9, 2.2],
        [0.4, 2.5],
        [1.7, 2.2],
      ];
      for (final o in offsets) {
        _spawnUnit(
          playerId: slot.playerId,
          type: UnitType.villager,
          x: tc.centerX + o[0],
          y: tc.centerY + o[1],
        );
      }
      if (config.fastStart) {
        _spawnUnit(
          playerId: slot.playerId,
          type: UnitType.infantry,
          x: tc.centerX + 2.5,
          y: tc.centerY + 0.2,
        );
      }

      if (slot.isAi) {
        _aiControllers.add(RtsAiController(
          playerId: slot.playerId,
          difficulty: slot.aiDifficulty,
        ));
      }
    }
  }

  UnitEntity _spawnUnit({
    required int playerId,
    required UnitType type,
    required double x,
    required double y,
  }) {
    final spec = kUnitSpecs[type]!;
    final u = UnitEntity(
      id: _nextEntityId++,
      playerId: playerId,
      type: type,
      x: x.clamp(1.0, GameMap.width - 1.0),
      y: y.clamp(1.0, GameMap.height - 1.0),
      maxHp: spec.maxHp,
    );
    units.add(u);
    return u;
  }

  BuildingEntity _spawnBuilding({
    required int playerId,
    required BuildingType type,
    required int tileX,
    required int tileY,
    required bool complete,
  }) {
    final spec = kBuildingSpecs[type]!;
    final p = players[playerId];
    var computedMaxHp = spec.maxHp * (p?.ageBuildingHpMultiplier ?? 1.0);
    if (type == BuildingType.tower && p != null) {
      computedMaxHp += p.towerHpBonus;
    }
    final b = BuildingEntity(
      id: _nextEntityId++,
      playerId: playerId,
      type: type,
      tileX: tileX,
      tileY: tileY,
      tileSize: spec.tileSize,
      maxHp: computedMaxHp,
      isComplete: complete,
    );
    buildings.add(b);
    map.setBuildingBlocked(tileX, tileY, spec.tileSize, true);
    return b;
  }

  int populationUsed(int playerId) {
    int total = 0;
    for (final u in units) {
      if (u.playerId == playerId && u.isAlive) {
        total += u.spec.popCost;
      }
    }
    for (final b in buildings) {
      if (b.playerId == playerId && b.isAlive) {
        for (final item in b.trainQueue) {
          total += kUnitSpecs[item.unitType]!.popCost;
        }
      }
    }
    return total;
  }

  int populationCap(int playerId) {
    int cap = 0;
    for (final b in buildings) {
      if (b.playerId == playerId && b.isAlive && b.isComplete) {
        cap += b.spec.popBonus;
      }
    }
    return cap.clamp(0, maxPopulation);
  }

  /// Advances the simulation by one fixed deterministic tick.
  void stepTick(List<GameCommand> commands) {
    if (isMatchOver) {
      _updateVisualEffects(tickDuration);
      return;
    }

    tick++;

    // 1. Apply external player commands
    for (final cmd in commands) {
      _applyCommand(cmd);
    }

    // 2. Run deterministic AI controllers
    for (final ai in _aiControllers) {
      final aiCmds = ai.think(this);
      for (final cmd in aiCmds) {
        _applyCommand(cmd);
      }
    }

    // 2b. Promote any PlannedBuilding blueprints whose resources have now arrived!
    _processPlannedBlueprints();

    // 3. Update buildings (training, upgrades, defensive towers)
    _updateBuildings(tickDuration);

    // 4. Update units (movement, gathering, building, combat, separation)
    _updateUnits(tickDuration);

    // 5. Update projectiles
    _updateProjectiles(tickDuration);

    // 6. Clean up dead units/buildings/depleted resources
    _cleanupDeadEntities();

    // 7. Update visual effects
    _updateVisualEffects(tickDuration);

    // 8. Refresh Fog of War every 4 ticks (5 Hz)
    if (tick % 4 == 0) {
      updateFogOfWar();
    }

    // 9. Check victory condition every 10 ticks
    if (tick % 10 == 0) {
      _checkVictoryConditions();
    }
  }

  void _applyCommand(GameCommand cmd) {
    final player = players[cmd.playerId];
    if (player == null || player.defeated) return;

    switch (cmd.type) {
      case CommandType.move:
      case CommandType.attackMove:
        final isAtkMove = cmd.type == CommandType.attackMove;
        final selected = _findOwnedUnits(cmd.playerId, cmd.entityIds);
        if (selected.isEmpty) return;
        final cols = math.max(1, math.sqrt(selected.length).ceil());
        for (int i = 0; i < selected.length; i++) {
          final u = selected[i];
          u.clearOrders();
          final offsetX = ((i % cols) - (cols - 1) / 2.0) * 0.9;
          final offsetY = ((i ~/ cols) - (cols - 1) / 2.0) * 0.9;
          final tx = (cmd.targetX + offsetX).clamp(1.0, GameMap.width - 1.0);
          final ty = (cmd.targetY + offsetY).clamp(1.0, GameMap.height - 1.0);
          u.moveTargetX = tx;
          u.moveTargetY = ty;
          u.hasMoveOrder = true;
          u.isAttackMove = isAtkMove;
          u.path = map.findPath(u.x, u.y, tx, ty);
          u.pathIndex = 0;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: isAtkMove ? VfxKind.attackRipple : VfxKind.moveRipple,
            x: cmd.targetX,
            y: cmd.targetY,
            colorArgb: isAtkMove ? 0xFFFF5252 : 0xFF69F0AE,
            maxAge: 0.65,
          ));
          _queueLocalSound(cmd.playerId, SoundCue.cmdOrder);
        }

      case CommandType.gather:
        final node = findResourceById(cmd.targetId);
        if (node == null || node.isDepleted) return;
        final selected = _findOwnedUnits(cmd.playerId, cmd.entityIds);
        for (final u in selected) {
          if (u.type != UnitType.villager) continue;
          u.clearOrders();
          u.targetResourceId = node.id;
          u.path = map.findPath(u.x, u.y, node.x, node.y);
          u.pathIndex = 0;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.gatherRipple,
            x: node.x,
            y: node.y,
            colorArgb: 0xFFFFD54F,
            maxAge: 0.7,
          ));
          _queueLocalSound(cmd.playerId, SoundCue.cmdOrder);
        }

      case CommandType.attackUnit:
        final target = findUnitById(cmd.targetId);
        if (target == null || !target.isAlive) return;
        final selected = _findOwnedUnits(cmd.playerId, cmd.entityIds);
        for (final u in selected) {
          u.clearOrders();
          u.targetUnitId = target.id;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.attackRipple,
            x: target.x,
            y: target.y,
            colorArgb: 0xFFFF5252,
            maxAge: 0.65,
          ));
          _queueLocalSound(cmd.playerId, SoundCue.cmdOrder);
        }

      case CommandType.attackBuilding:
        final target = findBuildingById(cmd.targetId);
        if (target == null || !target.isAlive) return;
        final selected = _findOwnedUnits(cmd.playerId, cmd.entityIds);
        for (final u in selected) {
          u.clearOrders();
          u.targetBuildingId = target.id;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.attackRipple,
            x: target.centerX,
            y: target.centerY,
            colorArgb: 0xFFFF5252,
            maxAge: 0.65,
          ));
          _queueLocalSound(cmd.playerId, SoundCue.cmdOrder);
        }

      case CommandType.build:
        final bType = cmd.buildingType;
        if (bType == null) return;
        final spec = kBuildingSpecs[bType]!;
        final tx = cmd.targetX.floor();
        final ty = cmd.targetY.floor();
        if (!map.canPlaceBuilding(tx, ty, spec.tileSize)) return;
        if (_overlapsPlannedBlueprint(tx, ty, spec.tileSize)) return;

        final builders = _findOwnedUnits(cmd.playerId, cmd.entityIds)
            .where((u) => u.type == UnitType.villager)
            .toList();

        // If player doesn't have enough resources yet -> place a Waiting Blueprint!
        // Villagers walk to wait nearby and automatically build it the instant resources arrive.
        if (!player.resources.canAfford(spec.cost)) {
          final plan = PlannedBuilding(
            id: _nextEntityId++,
            playerId: cmd.playerId,
            type: bType,
            tileX: tx,
            tileY: ty,
            tileSize: spec.tileSize,
            assignedVillagerIds: builders.map((v) => v.id).toList(),
          );
          plannedBuildings.add(plan);
          for (final v in builders) {
            final currentSite =
                v.buildTargetId >= 0 ? findBuildingById(v.buildTargetId) : null;
            if (currentSite != null &&
                currentSite.isAlive &&
                !currentSite.isComplete) {
              continue;
            }
            v.clearOrders();
            v.moveTargetX = (plan.centerX).clamp(1.0, GameMap.width - 1.0);
            v.moveTargetY =
                (plan.tileY + plan.tileSize + 0.6).clamp(1.0, GameMap.height - 1.0);
            v.hasMoveOrder = true;
            v.path = map.findPath(v.x, v.y, v.moveTargetX, v.moveTargetY);
            v.pathIndex = 0;
          }
          if (cmd.playerId == config.localPlayerId) {
            effects.add(VisualEffect(
              kind: VfxKind.floatingText,
              x: plan.centerX,
              y: plan.centerY - 0.6,
              colorArgb: 0xFFFFD54F,
              maxAge: 1.5,
              text: 'Planeado (esperando recursos)',
            ));
            _queueLocalSound(cmd.playerId, SoundCue.uiClick);
          }
          return;
        }

        player.resources.spend(spec.cost);
        final b = _spawnBuilding(
          playerId: cmd.playerId,
          type: bType,
          tileX: tx,
          tileY: ty,
          complete: false,
        );
        for (final v in builders) {
          final currentSite =
              v.buildTargetId >= 0 ? findBuildingById(v.buildTargetId) : null;
          if (currentSite != null &&
              currentSite.isAlive &&
              !currentSite.isComplete) {
            continue;
          }
          v.clearOrders();
          v.buildTargetId = b.id;
          v.path = map.findPath(v.x, v.y, b.centerX, b.centerY);
          v.pathIndex = 0;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.buildRipple,
            x: b.centerX,
            y: b.centerY,
            colorArgb: 0xFF40C4FF,
            maxAge: 0.75,
          ));
          _queueLocalSound(cmd.playerId, SoundCue.cmdOrder);
        }

      case CommandType.repair:
        final b = findBuildingById(cmd.targetId);
        if (b == null || !b.isAlive || b.playerId != cmd.playerId) return;
        final builders = _findOwnedUnits(cmd.playerId, cmd.entityIds)
            .where((u) => u.type == UnitType.villager)
            .toList();
        for (final v in builders) {
          // If the villager is already constructing an unfinished building, let them
          // finish it first — they will automatically chain to this pending site next!
          final currentSite =
              v.buildTargetId >= 0 ? findBuildingById(v.buildTargetId) : null;
          if (currentSite != null &&
              currentSite.isAlive &&
              !currentSite.isComplete) {
            continue;
          }
          v.clearOrders();
          v.buildTargetId = b.id;
          v.path = map.findPath(v.x, v.y, b.centerX, b.centerY);
          v.pathIndex = 0;
        }
        if (cmd.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.buildRipple,
            x: b.centerX,
            y: b.centerY,
            colorArgb: 0xFF40C4FF,
            maxAge: 0.65,
          ));
        }

      case CommandType.train:
        final b = findBuildingById(cmd.targetId);
        final uType = cmd.unitType;
        if (b == null ||
            !b.isAlive ||
            !b.isComplete ||
            b.playerId != cmd.playerId ||
            uType == null) {
          return;
        }
        if (!b.spec.trainableUnits.contains(uType)) return;
        if (b.trainQueue.length >= 5) return;
        final uSpec = kUnitSpecs[uType]!;
        if (!player.hasAge(uSpec.requiredAge)) return;
        if (populationUsed(cmd.playerId) + uSpec.popCost >
            populationCap(cmd.playerId)) {
          return;
        }
        if (!player.resources.spend(uSpec.cost)) return;
        b.trainQueue.add(
          TrainQueueItem(unitType: uType, totalTime: uSpec.trainTime),
        );
        _queueLocalSound(cmd.playerId, SoundCue.uiClick);

      case CommandType.upgrade:
        final b = findBuildingById(cmd.targetId);
        final upg = cmd.upgradeType;
        if (b == null ||
            !b.isAlive ||
            !b.isComplete ||
            b.playerId != cmd.playerId ||
            b.activeResearch != null ||
            upg == null) {
          return;
        }
        if (!b.spec.upgrades.contains(upg)) return;
        if (player.completedUpgrades.contains(upg)) return;
        // Prevent duplicate research of the same upgrade on another building
        final alreadyResearching = buildings.any((other) =>
            other.playerId == cmd.playerId &&
            other.isAlive &&
            other.activeResearch?.upgradeType == upg);
        if (alreadyResearching) return;
        final uSpec = kUpgradeSpecs[upg]!;
        if (!player.hasAge(uSpec.requiredAge)) return;
        if (uSpec.prerequisite != null &&
            !player.completedUpgrades.contains(uSpec.prerequisite)) {
          return;
        }
        if (!player.resources.spend(uSpec.cost)) return;
        b.activeResearch =
            ResearchState(upgradeType: upg, totalTime: uSpec.researchTime);
        _queueLocalSound(cmd.playerId, SoundCue.uiClick);

      case CommandType.setRally:
        final b = findBuildingById(cmd.targetId);
        if (b == null || !b.isAlive || b.playerId != cmd.playerId) return;
        b.rallyX = cmd.targetX.clamp(1.0, GameMap.width - 1.0);
        b.rallyY = cmd.targetY.clamp(1.0, GameMap.height - 1.0);

      case CommandType.stop:
        for (final u in _findOwnedUnits(cmd.playerId, cmd.entityIds)) {
          u.clearOrders();
          u.animState = UnitAnimState.idle;
        }

      case CommandType.deleteEntity:
        for (final id in cmd.entityIds) {
          plannedBuildings
              .removeWhere((p) => p.id == id && p.playerId == cmd.playerId);
          final u = findUnitById(id);
          if (u != null && u.playerId == cmd.playerId) {
            u.hp = 0;
          }
          final b = findBuildingById(id);
          if (b != null && b.playerId == cmd.playerId) {
            b.hp = 0;
          }
        }

      case CommandType.surrender:
        player.defeated = true;
        _checkVictoryConditions();
    }
  }

  void _updateBuildings(double dt) {
    for (final b in buildings) {
      if (!b.isAlive || !b.isComplete) continue;
      final player = players[b.playerId];
      if (player == null) continue;

      // 1. Unit training queue: ALWAYS spawn right outside building's front door and RUN to rally point!
      if (b.trainQueue.isNotEmpty) {
        final item = b.trainQueue.first;
        item.remainingTime -= dt;
        if (item.remainingTime <= 0) {
          b.trainQueue.removeAt(0);
          final doorTile = map.findNearestWalkable(
            b.centerX.floor(),
            (b.tileY + b.tileSize).clamp(0, GameMap.height - 1),
            maxRadius: 4,
          );
          final sx = doorTile != null ? doorTile.$1 + 0.5 : b.centerX;
          final sy = doorTile != null
              ? doorTile.$2 + 0.5
              : (b.tileY + b.tileSize + 0.5).clamp(1.0, GameMap.height - 1.0);
          final spawned = _spawnUnit(
            playerId: b.playerId,
            type: item.unitType,
            x: sx,
            y: sy,
          );

          // If a Villager's Town Center rally point is on a Resource node -> auto-gather it!
          bool ralliedToResource = false;
          if (spawned.type == UnitType.villager) {
            for (final r in resources) {
              if (r.isDepleted) continue;
              if (_distanceSq(r.x, r.y, b.rallyX, b.rallyY) <= 1.35 * 1.35) {
                spawned.targetResourceId = r.id;
                spawned.path = map.findPath(sx, sy, r.x, r.y);
                spawned.pathIndex = 0;
                ralliedToResource = true;
                break;
              }
            }
          }

          if (!ralliedToResource &&
              (_distanceSq(sx, sy, b.rallyX, b.rallyY) > 0.65 * 0.65)) {
            spawned.moveTargetX = b.rallyX;
            spawned.moveTargetY = b.rallyY;
            spawned.hasMoveOrder = true;
            spawned.path = map.findPath(sx, sy, b.rallyX, b.rallyY);
            spawned.pathIndex = 0;
          }
          player.score += 15;
          if (item.unitType == UnitType.mythic) {
            _queueLocalSound(b.playerId, SoundCue.horn);
          } else {
            _queueLocalSound(b.playerId, SoundCue.trainDone);
          }
        }
      }

      // 2. Building research (Blacksmith, Tower upgrades, Town Center Age advance!)
      if (b.activeResearch != null) {
        b.activeResearch!.remainingTime -= dt;
        if (b.activeResearch!.remainingTime <= 0) {
          final done = b.activeResearch!.upgradeType;
          b.activeResearch = null;
          player.completedUpgrades.add(done);
          player.score += 75;

          // Apply Age Progression or Tower Upgrade immediate boosts!
          if (done == UpgradeType.ageClassical &&
              player.age == AgeLevel.archaic) {
            player.age = AgeLevel.classical;
            _applyBuildingHpBoost(b.playerId, 1.15);
            _queueLocalSound(b.playerId, SoundCue.horn);
          } else if (done == UpgradeType.ageMythic) {
            player.age = AgeLevel.mythic;
            _applyBuildingHpBoost(b.playerId, 1.13);
            _queueLocalSound(b.playerId, SoundCue.victory);
          } else if (done == UpgradeType.guardTower) {
            _applyTowerUpgradeBoost(b.playerId, 260.0);
          } else if (done == UpgradeType.mythicKeep) {
            _applyTowerUpgradeBoost(b.playerId, 400.0);
          }

          if (b.playerId == config.localPlayerId) {
            final banner = switch (done) {
              UpgradeType.ageClassical => '¡EDAD CLÁSICA ALCANZADA!',
              UpgradeType.ageMythic => '¡EDAD MÍTICA ALCANZADA!',
              _ => '¡${kUpgradeSpecs[done]!.nameEs}!',
            };
            effects.add(VisualEffect(
              kind: VfxKind.floatingText,
              x: b.centerX,
              y: b.centerY - 0.8,
              colorArgb: 0xFFFFD54F,
              maxAge: 2.0,
              text: banner,
            ));
            if (done != UpgradeType.ageClassical &&
                done != UpgradeType.ageMythic) {
              _queueLocalSound(b.playerId, SoundCue.buildDone);
            }
          }
        }
      }

      // 3. Automated Tower & Town Center arrows (scaled with Tower Upgrades!)
      if (b.spec.attack > 0) {
        if (b.attackCooldownTimer > 0) {
          b.attackCooldownTimer -= dt;
        } else {
          final isTower = b.type == BuildingType.tower;
          final range = b.spec.attackRange +
              (isTower ? player.towerRangeBonus : player.rangedRangeBonus);
          final target =
              findClosestEnemyUnit(b.playerId, b.centerX, b.centerY, range);
          if (target != null) {
            b.attackCooldownTimer = b.spec.attackCooldown *
                (isTower ? player.towerCooldownMultiplier : 1.0);
            final hasFire =
                player.completedUpgrades.contains(UpgradeType.fireArrows) ||
                    (isTower && player.towerLevel >= 2);
            final dmg = b.spec.attack +
                (isTower ? player.towerAttackBonus : player.rangedAttackBonus);
            projectiles.add(ProjectileEntity(
              id: _nextEntityId++,
              ownerPlayerId: b.playerId,
              kind: hasFire ? ProjectileKind.fireArrow : ProjectileKind.towerBolt,
              startX: b.centerX,
              startY: b.centerY - 0.4,
              targetX: target.x,
              targetY: target.y,
              targetUnitId: target.id,
              targetBuildingId: -1,
              damage: dmg,
              duration: 0.30,
            ));
            if (isVisibleToTeam(localTeam, b.centerX, b.centerY)) {
              pendingSounds.add(SoundCue.arrow);
            }
          }
        }
      }
    }
  }

  void _updateUnits(double dt) {
    for (final u in units) {
      if (u.animState == UnitAnimState.dying) {
        u.deathTimer -= dt;
        continue;
      }
      if (u.hp <= 0) {
        u.animState = UnitAnimState.dying;
        u.deathTimer = 0.6;
        continue;
      }

      u.animTime += dt;
      if (u.attackCooldownTimer > 0) u.attackCooldownTimer -= dt;
      if (u.hitFlashTimer > 0) u.hitFlashTimer -= dt;

      // Priority 1: Build / Repair target building
      if (u.buildTargetId >= 0) {
        _stepVillagerBuild(u, dt);
        continue;
      }

      // Priority 2: Gather resource
      if (u.targetResourceId >= 0 || u.returningToDropOff) {
        _stepVillagerGather(u, dt);
        continue;
      }

      // Priority 3: Attack specific enemy unit
      if (u.targetUnitId >= 0) {
        _stepUnitCombatUnit(u, dt);
        continue;
      }

      // Priority 4: Attack specific enemy building
      if (u.targetBuildingId >= 0) {
        _stepUnitCombatBuilding(u, dt);
        continue;
      }

      // Priority 5: Move or Attack-Move
      if (u.hasMoveOrder) {
        if (u.isAttackMove && u.type != UnitType.villager) {
          final enemy = findClosestEnemyUnit(
            u.playerId,
            u.x,
            u.y,
            math.max(5.5, u.spec.range + 2.0),
          );
          if (enemy != null) {
            u.targetUnitId = enemy.id;
            continue;
          }
          final enemyBld = findClosestEnemyBuilding(u.playerId, u.x, u.y, 5.5);
          if (enemyBld != null) {
            u.targetBuildingId = enemyBld.id;
            continue;
          }
        }
        final arrived = _stepMoveAlongPath(u, dt);
        if (arrived) {
          u.hasMoveOrder = false;
          u.isAttackMove = false;
          u.animState = UnitAnimState.idle;
        }
        continue;
      }

      // Priority 6: Idle unit autonomous AI!
      // - Idle Military auto-aggro nearby enemies AND automatically march to defend
      //   when any allied unit/building is under attack (ONLY if player gave no other order!)
      // - Idle Villagers automatically construct unfinished buildings OR repair damaged buildings!
      u.animState = UnitAnimState.idle;
      if (u.type != UnitType.villager && tick % 5 == (u.id % 5)) {
        final enemy = findClosestEnemyUnit(
          u.playerId,
          u.x,
          u.y,
          math.max(5.2, u.spec.range + 1.0),
        );
        if (enemy != null) {
          u.targetUnitId = enemy.id;
        } else {
          final ownerState = players[u.playerId];
          if (ownerState != null &&
              tick - ownerState.lastAttackAlertTick <= 140) {
            // Check if there is still a living enemy near the distress point
            final threat = findClosestEnemyUnit(
              u.playerId,
              ownerState.lastAttackAlertX,
              ownerState.lastAttackAlertY,
              10.0,
            );
            if (threat != null) {
              u.moveTargetX = threat.x;
              u.moveTargetY = threat.y;
              u.hasMoveOrder = true;
              u.isAttackMove = true;
              u.path = map.findPath(u.x, u.y, threat.x, threat.y);
              u.pathIndex = 0;
            }
          }
        }
      } else if (u.type == UnitType.villager && tick % 12 == (u.id % 12)) {
        _assignNextPendingConstructionOrRepair(u);
      }
    }

    // Soft separation force between overlapping living units
    for (int i = 0; i < units.length; i++) {
      final a = units[i];
      if (!a.isAlive) continue;
      for (int j = i + 1; j < units.length; j++) {
        final b = units[j];
        if (!b.isAlive) continue;
        final dx = a.x - b.x;
        final dy = a.y - b.y;
        final distSq = dx * dx + dy * dy;
        const minDist = 0.56;
        if (distSq > 0.0001 && distSq < minDist * minDist) {
          final dist = math.sqrt(distSq);
          final push = (minDist - dist) * 0.22;
          final nx = dx / dist;
          final ny = dy / dist;
          _nudgeUnit(a, nx * push, ny * push);
          _nudgeUnit(b, -nx * push, -ny * push);
        }
      }
    }
  }

  void _nudgeUnit(UnitEntity u, double dx, double dy) {
    final nx = (u.x + dx).clamp(0.8, GameMap.width - 0.8);
    final ny = (u.y + dy).clamp(0.8, GameMap.height - 0.8);
    if (map.isWalkable(nx.floor(), ny.floor())) {
      u.x = nx;
      u.y = ny;
    }
  }

  bool _stepMoveAlongPath(UnitEntity u, double dt) {
    if (u.path.isEmpty || u.pathIndex >= u.path.length) {
      return _moveDirectlyTowards(u, u.moveTargetX, u.moveTargetY, dt, 0.2);
    }
    final wp = u.path[u.pathIndex];
    final reached = _moveDirectlyTowards(u, wp.x, wp.y, dt, 0.22);
    if (reached) {
      u.pathIndex++;
      if (u.pathIndex >= u.path.length) return true;
    }
    return false;
  }

  bool _moveDirectlyTowards(
    UnitEntity u,
    double tx,
    double ty,
    double dt,
    double stopDist,
  ) {
    final dx = tx - u.x;
    final dy = ty - u.y;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist <= stopDist) return true;
    final step = u.spec.speed * dt;
    final ratio = math.min(1.0, step / dist);
    final nx = (u.x + dx * ratio).clamp(0.6, GameMap.width - 0.6);
    final ny = (u.y + dy * ratio).clamp(0.6, GameMap.height - 0.6);
    u.facingX = dx;
    u.facingY = dy;
    u.animState = UnitAnimState.move;
    if (map.isTerrainWalkable(nx.floor(), ny.floor())) {
      u.x = nx;
      u.y = ny;
    } else {
      return true;
    }
    return false;
  }

  void _stepVillagerBuild(UnitEntity u, double dt) {
    final b = findBuildingById(u.buildTargetId);
    if (b == null || !b.isAlive || (b.isComplete && b.hp >= b.maxHp)) {
      _assignNextPendingConstruction(u);
      return;
    }
    final dist = _distance(u.x, u.y, b.centerX, b.centerY);
    final buildRange = b.tileSize * 0.65 + 0.9;
    if (dist > buildRange) {
      if (u.path.isEmpty || u.pathIndex >= u.path.length) {
        u.path = map.findPath(u.x, u.y, b.centerX, b.centerY);
        u.pathIndex = 0;
      }
      _stepMoveAlongPath(u, dt);
      return;
    }

    u.facingX = b.centerX - u.x;
    u.facingY = b.centerY - u.y;
    u.animState = UnitAnimState.build;

    if (!b.isComplete) {
      final deltaProgress = dt / b.spec.buildTime;
      b.buildProgress = (b.buildProgress + deltaProgress).clamp(0.0, 1.0);
      b.hp = math.min(b.maxHp, b.hp + b.maxHp * 0.88 * deltaProgress);
      if (b.buildProgress >= 1.0) {
        b.isComplete = true;
        b.hp = b.maxHp;
        players[b.playerId]?.score += 40;
        _queueLocalSound(b.playerId, SoundCue.buildDone);
        if (b.playerId == config.localPlayerId) {
          effects.add(VisualEffect(
            kind: VfxKind.floatingText,
            x: b.centerX,
            y: b.centerY - 0.6,
            colorArgb: 0xFF81C784,
            maxAge: 1.3,
            text: '${b.spec.nameEs} listo',
          ));
        }
        // Automatically continue constructing any other pending building nearby!
        _assignNextPendingConstruction(u);
      }
    } else {
      // Repair existing building
      b.hp = math.min(b.maxHp, b.hp + 25.0 * dt);
      if (b.hp >= b.maxHp) {
        _assignNextPendingConstruction(u);
      }
    }
  }

  void _assignNextPendingConstruction(UnitEntity u) {
    _assignNextPendingConstructionOrRepair(u);
  }

  /// Builder/Maintenance Villager AI:
  /// 1. First prioritizes any unfinished allied building within 20 tiles
  /// 2. Otherwise automatically walks to repair any damaged allied building within 16 tiles!
  void _assignNextPendingConstructionOrRepair(UnitEntity u) {
    BuildingEntity? nextUnfinished;
    double bestUnfinishedSq = 20.0 * 20.0;

    BuildingEntity? nextDamaged;
    double bestDamagedSq = 16.0 * 16.0;

    for (final other in buildings) {
      if (other.playerId != u.playerId || !other.isAlive) continue;
      final dSq = _distanceSq(u.x, u.y, other.centerX, other.centerY);
      if (!other.isComplete) {
        if (dSq < bestUnfinishedSq) {
          bestUnfinishedSq = dSq;
          nextUnfinished = other;
        }
      } else if (other.hp < other.maxHp - 1.0) {
        if (dSq < bestDamagedSq) {
          bestDamagedSq = dSq;
          nextDamaged = other;
        }
      }
    }

    final target = nextUnfinished ?? nextDamaged;
    if (target != null) {
      u.buildTargetId = target.id;
      u.path = map.findPath(u.x, u.y, target.centerX, target.centerY);
      u.pathIndex = 0;
    } else {
      u.buildTargetId = -1;
      u.path = [];
      u.pathIndex = 0;
      u.animState = UnitAnimState.idle;
    }
  }

  bool _overlapsPlannedBlueprint(int tileX, int tileY, int size) {
    for (final p in plannedBuildings) {
      final overlapX = tileX < p.tileX + p.tileSize && tileX + size > p.tileX;
      final overlapY = tileY < p.tileY + p.tileSize && tileY + size > p.tileY;
      if (overlapX && overlapY) return true;
    }
    return false;
  }

  /// Automatically converts waiting PlannedBuilding blueprints into live construction sites
  /// the exact tick the player has enough resources, sending waiting/idle villagers to build them!
  void _processPlannedBlueprints() {
    for (int i = 0; i < plannedBuildings.length; i++) {
      final plan = plannedBuildings[i];
      final player = players[plan.playerId];
      if (player == null || player.defeated) {
        plannedBuildings.removeAt(i--);
        continue;
      }
      if (!map.canPlaceBuilding(plan.tileX, plan.tileY, plan.tileSize)) {
        plannedBuildings.removeAt(i--);
        continue;
      }
      if (!player.resources.canAfford(plan.spec.cost)) continue;

      // Resources arrived! Spend & start real construction!
      player.resources.spend(plan.spec.cost);
      plannedBuildings.removeAt(i--);

      final b = _spawnBuilding(
        playerId: plan.playerId,
        type: plan.type,
        tileX: plan.tileX,
        tileY: plan.tileY,
        complete: false,
      );

      // Send assigned villagers (or nearest idle villager) to build immediately!
      final assigned = _findOwnedUnits(plan.playerId, plan.assignedVillagerIds)
          .where((u) => u.type == UnitType.villager)
          .toList();
      bool sentAny = false;
      for (final v in assigned) {
        if (v.buildTargetId >= 0) continue;
        v.clearOrders();
        v.buildTargetId = b.id;
        v.path = map.findPath(v.x, v.y, b.centerX, b.centerY);
        v.pathIndex = 0;
        sentAny = true;
      }
      if (!sentAny) {
        UnitEntity? nearestFree;
        double bestD = double.infinity;
        for (final v in units) {
          if (v.playerId != plan.playerId ||
              !v.isAlive ||
              v.type != UnitType.villager ||
              v.buildTargetId >= 0) {
            continue;
          }
          final d = _distanceSq(v.x, v.y, b.centerX, b.centerY);
          if (d < bestD) {
            bestD = d;
            nearestFree = v;
          }
        }
        if (nearestFree != null) {
          nearestFree.clearOrders();
          nearestFree.buildTargetId = b.id;
          nearestFree.path =
              map.findPath(nearestFree.x, nearestFree.y, b.centerX, b.centerY);
          nearestFree.pathIndex = 0;
        }
      }

      if (plan.playerId == config.localPlayerId) {
        effects.add(VisualEffect(
          kind: VfxKind.buildRipple,
          x: b.centerX,
          y: b.centerY,
          colorArgb: 0xFF40C4FF,
          maxAge: 0.75,
        ));
        effects.add(VisualEffect(
          kind: VfxKind.floatingText,
          x: b.centerX,
          y: b.centerY - 0.6,
          colorArgb: 0xFF81C784,
          maxAge: 1.4,
          text: '¡Iniciando ${b.spec.nameEs}!',
        ));
        _queueLocalSound(plan.playerId, SoundCue.cmdOrder);
      }
    }
  }

  void _applyBuildingHpBoost(int playerId, double factor) {
    for (final b in buildings) {
      if (b.playerId != playerId || !b.isAlive) continue;
      final added = b.maxHp * (factor - 1.0);
      b.maxHp += added;
      b.hp = math.min(b.maxHp, b.hp + added);
    }
  }

  void _applyTowerUpgradeBoost(int playerId, double bonusHp) {
    for (final b in buildings) {
      if (b.playerId != playerId || !b.isAlive || b.type != BuildingType.tower) {
        continue;
      }
      b.maxHp += bonusHp;
      b.hp = math.min(b.maxHp, b.hp + bonusHp);
    }
  }

  void _stepVillagerGather(UnitEntity u, double dt) {
    final player = players[u.playerId]!;

    // Returning to nearest drop-off Town Center
    if (u.returningToDropOff) {
      final tc = _findNearestDropOff(u.playerId, u.x, u.y);
      if (tc == null) {
        u.returningToDropOff = false;
        u.targetResourceId = -1;
        return;
      }
      final dist = _distance(u.x, u.y, tc.centerX, tc.centerY);
      if (dist > tc.tileSize * 0.65 + 0.9) {
        if (u.path.isEmpty || u.pathIndex >= u.path.length) {
          u.path = map.findPath(u.x, u.y, tc.centerX, tc.centerY);
          u.pathIndex = 0;
        }
        _stepMoveAlongPath(u, dt);
        return;
      }

      // Drop off!
      if (u.carryingType != null && u.carryingAmount > 0) {
        player.resources.add(u.carryingType!, u.carryingAmount);
        player.score += u.carryingAmount;
        if (u.playerId == config.localPlayerId) {
          final color = switch (u.carryingType!) {
            ResourceType.wood => 0xFFA5D6A7,
            ResourceType.food => 0xFFFFAB91,
            ResourceType.gold => 0xFFFFE082,
          };
          effects.add(VisualEffect(
            kind: VfxKind.floatingText,
            x: tc.centerX,
            y: tc.centerY - 0.8,
            colorArgb: color,
            maxAge: 1.1,
            text: '+${u.carryingAmount}',
          ));
        }
        u.carryingAmount = 0;
      }
      u.returningToDropOff = false;
      u.path = [];
      u.pathIndex = 0;
      return;
    }

    var node = findResourceById(u.targetResourceId);
    if (node == null || node.isDepleted) {
      // Auto-find nearby node of same type!
      final desiredType = u.carryingType;
      if (desiredType != null) {
        node = _findNearbySameResource(u.x, u.y, desiredType, 8.0);
        if (node != null) {
          u.targetResourceId = node.id;
          u.path = map.findPath(u.x, u.y, node.x, node.y);
          u.pathIndex = 0;
        } else {
          u.targetResourceId = -1;
          if (u.carryingAmount > 0) u.returningToDropOff = true;
          return;
        }
      } else {
        u.targetResourceId = -1;
        return;
      }
    }

    final dist = _distance(u.x, u.y, node.x, node.y);
    if (dist > 1.35) {
      if (u.path.isEmpty || u.pathIndex >= u.path.length) {
        u.path = map.findPath(u.x, u.y, node.x, node.y);
        u.pathIndex = 0;
      }
      _stepMoveAlongPath(u, dt);
      return;
    }

    u.facingX = node.x - u.x;
    u.facingY = node.y - u.y;
    u.animState = UnitAnimState.gather;

    if (u.carryingType != node.type) {
      u.carryingType = node.type;
      u.carryingAmount = 0;
    }

    final rate = 2.6 * player.gatherRateMultiplier; // units/sec
    u.gatherAccumulator += rate * dt;
    if (u.gatherAccumulator >= 1.0) {
      final take = math.min(u.gatherAccumulator.floor(), node.remaining);
      u.gatherAccumulator -= take;
      node.remaining -= take;
      u.carryingAmount += take;

      if (tick % 16 == (u.id % 16) &&
          isVisibleToTeam(localTeam, node.x, node.y)) {
        effects.add(VisualEffect(
          kind: node.type == ResourceType.gold
              ? VfxKind.goldSpark
              : VfxKind.woodChip,
          x: node.x,
          y: node.y,
          colorArgb: node.type == ResourceType.gold ? 0xFFFFD54F : 0xFF8D6E63,
          maxAge: 0.4,
        ));
        if (u.playerId == config.localPlayerId) {
          pendingSounds.add(
            node.type == ResourceType.gold ? SoundCue.mine : SoundCue.chop,
          );
        }
      }

      if (node.isDepleted) {
        map.setResourceBlocked(node.tileX, node.tileY, false);
      }

      if (u.carryingAmount >= player.carryCapacity || node.isDepleted) {
        u.returningToDropOff = true;
        u.path = [];
        u.pathIndex = 0;
      }
    }
  }

  void _stepUnitCombatUnit(UnitEntity u, double dt) {
    final target = findUnitById(u.targetUnitId);
    if (target == null || !target.isAlive) {
      u.targetUnitId = -1;
      u.animState = UnitAnimState.idle;
      return;
    }
    final player = players[u.playerId]!;
    final effectiveRange =
        u.spec.range + (u.spec.isRanged ? player.rangedRangeBonus : 0.0);
    final dist = _distance(u.x, u.y, target.x, target.y);

    if (dist > effectiveRange) {
      _moveDirectlyTowards(u, target.x, target.y, dt, effectiveRange * 0.9);
      return;
    }

    u.facingX = target.x - u.x;
    u.facingY = target.y - u.y;
    u.animState = UnitAnimState.attack;

    if (u.attackCooldownTimer <= 0) {
      u.attackCooldownTimer = u.spec.attackCooldown;
      if (u.spec.isRanged) {
        final hasFire =
            player.completedUpgrades.contains(UpgradeType.fireArrows);
        projectiles.add(ProjectileEntity(
          id: _nextEntityId++,
          ownerPlayerId: u.playerId,
          kind: hasFire ? ProjectileKind.fireArrow : ProjectileKind.arrow,
          startX: u.x,
          startY: u.y - 0.25,
          targetX: target.x,
          targetY: target.y,
          targetUnitId: target.id,
          targetBuildingId: -1,
          damage: u.spec.attack + player.rangedAttackBonus,
          bonusAgainst: u.spec.bonusAgainst,
          bonusDamage: u.spec.bonusDamage,
          duration: (dist / 16.0).clamp(0.18, 0.42),
        ));
        if (isVisibleToTeam(localTeam, u.x, u.y)) {
          pendingSounds.add(SoundCue.arrow);
        }
      } else {
        final baseDmg = u.spec.attack + player.meleeAttackBonus;
        _dealUnitDamage(
          attackerPlayerId: u.playerId,
          target: target,
          rawDamage: baseDmg,
          bonusAgainst: u.spec.bonusAgainst,
          bonusDamage: u.spec.bonusDamage,
        );
        // Minotaur Mythic Splash Cleave!
        if (u.spec.splashRadius > 0) {
          effects.add(VisualEffect(
            kind: VfxKind.mythicShockwave,
            x: target.x,
            y: target.y,
            colorArgb: 0xFFFFB300,
            maxAge: 0.55,
          ));
          for (final other in units) {
            if (other.id == target.id || !other.isAlive) continue;
            if (!areEnemies(u.playerId, other.playerId)) continue;
            if (_distance(target.x, target.y, other.x, other.y) <=
                u.spec.splashRadius) {
              _dealUnitDamage(
                attackerPlayerId: u.playerId,
                target: other,
                rawDamage: baseDmg * 0.55,
              );
            }
          }
        }
        if (isVisibleToTeam(localTeam, target.x, target.y)) {
          pendingSounds.add(SoundCue.sword);
        }
      }
    }
  }

  void _stepUnitCombatBuilding(UnitEntity u, double dt) {
    final target = findBuildingById(u.targetBuildingId);
    if (target == null || !target.isAlive) {
      u.targetBuildingId = -1;
      u.animState = UnitAnimState.idle;
      return;
    }
    final player = players[u.playerId]!;
    final effectiveRange = u.spec.range +
        target.tileSize * 0.55 +
        (u.spec.isRanged ? player.rangedRangeBonus : 0.0);
    final dist = _distance(u.x, u.y, target.centerX, target.centerY);
    if (dist > effectiveRange) {
      if (u.path.isEmpty || u.pathIndex >= u.path.length) {
        u.path = map.findPath(u.x, u.y, target.centerX, target.centerY);
        u.pathIndex = 0;
      }
      _stepMoveAlongPath(u, dt);
      return;
    }

    u.facingX = target.centerX - u.x;
    u.facingY = target.centerY - u.y;
    u.animState = UnitAnimState.attack;

    if (u.attackCooldownTimer <= 0) {
      u.attackCooldownTimer = u.spec.attackCooldown;
      final bonusSiege = u.type == UnitType.mythic
          ? 18.0
          : (u.type == UnitType.infantry ? 5.0 : 0.0);
      final dmg = u.spec.attack +
          (u.spec.isRanged ? player.rangedAttackBonus : player.meleeAttackBonus) +
          bonusSiege;

      if (u.spec.isRanged) {
        final hasFire =
            player.completedUpgrades.contains(UpgradeType.fireArrows);
        projectiles.add(ProjectileEntity(
          id: _nextEntityId++,
          ownerPlayerId: u.playerId,
          kind: hasFire ? ProjectileKind.fireArrow : ProjectileKind.arrow,
          startX: u.x,
          startY: u.y - 0.25,
          targetX: target.centerX,
          targetY: target.centerY,
          targetUnitId: -1,
          targetBuildingId: target.id,
          damage: dmg,
          duration: 0.3,
        ));
      } else {
        target.hp -= dmg;
        _triggerUnderAttackAlert(
          defenderPlayerId: target.playerId,
          x: u.x,
          y: u.y,
          attackerUnitId: u.id,
        );
        effects.add(VisualEffect(
          kind: VfxKind.hitSpark,
          x: target.centerX,
          y: target.centerY,
          colorArgb: 0xFFFF8A65,
          maxAge: 0.35,
        ));
        if (isVisibleToTeam(localTeam, target.centerX, target.centerY)) {
          pendingSounds.add(SoundCue.sword);
        }
      }
    }
  }

  void _dealUnitDamage({
    required int attackerPlayerId,
    required UnitEntity target,
    required double rawDamage,
    UnitType? bonusAgainst,
    double bonusDamage = 0,
  }) {
    final defender = players[target.playerId];
    final armor = target.spec.armor + (defender?.armorBonus ?? 0);
    final bonus = (bonusAgainst == target.type) ? bonusDamage : 0.0;
    final finalDmg = math.max(2.0, rawDamage + bonus - armor);
    target.hp -= finalDmg;
    target.hitFlashTimer = 0.16;

    _triggerUnderAttackAlert(
      defenderPlayerId: target.playerId,
      x: target.x,
      y: target.y,
    );

    effects.add(VisualEffect(
      kind: VfxKind.hitSpark,
      x: target.x,
      y: target.y,
      colorArgb: 0xFFFFAB40,
      maxAge: 0.32,
    ));

    if (target.hp <= 0) {
      players[attackerPlayerId]?.score += 35;
    }
  }

  void _updateProjectiles(double dt) {
    for (int i = projectiles.length - 1; i >= 0; i--) {
      final p = projectiles[i];
      p.progress += dt / p.duration;

      double tx = p.targetX;
      double ty = p.targetY;
      if (p.targetUnitId >= 0) {
        final u = findUnitById(p.targetUnitId);
        if (u != null && u.isAlive) {
          tx = u.x;
          ty = u.y;
        }
      }

      final t = p.progress.clamp(0.0, 1.0);
      p.x = p.startX + (tx - p.startX) * t;
      p.y = p.startY + (ty - p.startY) * t;

      if (p.progress >= 1.0) {
        if (p.targetUnitId >= 0) {
          final target = findUnitById(p.targetUnitId);
          if (target != null && target.isAlive) {
            _dealUnitDamage(
              attackerPlayerId: p.ownerPlayerId,
              target: target,
              rawDamage: p.damage,
              bonusAgainst: p.bonusAgainst,
              bonusDamage: p.bonusDamage,
            );
          }
        } else if (p.targetBuildingId >= 0) {
          final b = findBuildingById(p.targetBuildingId);
          if (b != null && b.isAlive) {
            b.hp -= p.damage;
            _triggerUnderAttackAlert(
              defenderPlayerId: b.playerId,
              x: p.startX,
              y: p.startY,
            );
            effects.add(VisualEffect(
              kind: VfxKind.hitSpark,
              x: b.centerX,
              y: b.centerY,
              colorArgb: 0xFFFF8A65,
              maxAge: 0.3,
            ));
          }
        }
        projectiles.removeAt(i);
      }
    }
  }

  void _cleanupDeadEntities() {
    units.removeWhere((u) => u.isDeadAndGone);

    for (int i = buildings.length - 1; i >= 0; i--) {
      final b = buildings[i];
      if (!b.isAlive) {
        map.setBuildingBlocked(b.tileX, b.tileY, b.tileSize, false);
        buildings.removeAt(i);
      }
    }

    resources.removeWhere((r) => r.isDepleted);
  }

  void _updateVisualEffects(double dt) {
    for (int i = effects.length - 1; i >= 0; i--) {
      effects[i].age += dt;
      if (effects[i].isExpired) {
        effects.removeAt(i);
      }
    }
  }

  /// Refreshes three-state Fog of War (0=unexplored, 1=explored, 2=visible) per team.
  void updateFogOfWar() {
    for (final fog in _fogByTeam.values) {
      for (int i = 0; i < fog.length; i++) {
        if (fog[i] == 2) fog[i] = 1;
      }
    }

    void revealCircle(int team, double cx, double cy, double radius) {
      final fog = fogForTeam(team);
      final rCeil = radius.ceil();
      final rSq = radius * radius;
      final minX = (cx.floor() - rCeil).clamp(0, GameMap.width - 1);
      final maxX = (cx.floor() + rCeil).clamp(0, GameMap.width - 1);
      final minY = (cy.floor() - rCeil).clamp(0, GameMap.height - 1);
      final maxY = (cy.floor() + rCeil).clamp(0, GameMap.height - 1);

      for (int ty = minY; ty <= maxY; ty++) {
        final dy = (ty + 0.5) - cy;
        final rowOffset = ty * GameMap.width;
        for (int tx = minX; tx <= maxX; tx++) {
          final dx = (tx + 0.5) - cx;
          if (dx * dx + dy * dy <= rSq) {
            fog[rowOffset + tx] = 2;
          }
        }
      }
    }

    for (final b in buildings) {
      if (!b.isAlive) continue;
      final team = players[b.playerId]?.config.team;
      if (team != null) {
        revealCircle(team, b.centerX, b.centerY, b.spec.visionRadius);
      }
    }
    for (final u in units) {
      if (!u.isAlive) continue;
      final team = players[u.playerId]?.config.team;
      if (team != null) {
        revealCircle(team, u.x, u.y, u.spec.visionRadius);
      }
    }
  }

  void _checkVictoryConditions() {
    final activeTeams = <int>{};
    for (final p in players.values) {
      if (p.defeated) continue;
      final hasBuilding =
          buildings.any((b) => b.playerId == p.config.playerId && b.isAlive);
      final hasUnit =
          units.any((u) => u.playerId == p.config.playerId && u.isAlive);
      if (!hasBuilding && !hasUnit) {
        p.defeated = true;
      } else {
        activeTeams.add(p.config.team);
      }
    }

    if (activeTeams.length <= 1 && players.length > 1) {
      isMatchOver = true;
      winningTeam = activeTeams.isEmpty ? null : activeTeams.first;
      pendingSounds.add(SoundCue.victory);
    }
  }

  /// Lightweight deterministic state hash for lockstep desync detection.
  int computeStateChecksum() {
    int h = tick * 31;
    for (final p in players.values) {
      h = (h * 31 + p.resources.wood + p.resources.food * 3 + p.resources.gold * 7) &
          0x7FFFFFFF;
    }
    for (final u in units) {
      h = (h * 31 + u.id + (u.x * 10).round() + (u.y * 10).round() + u.hp.round()) &
          0x7FFFFFFF;
    }
    for (final b in buildings) {
      h = (h * 31 + b.id + b.hp.round()) & 0x7FFFFFFF;
    }
    return h;
  }

  // --- Query helpers ---

  List<UnitEntity> _findOwnedUnits(int playerId, List<int> ids) {
    final idSet = ids.toSet();
    return units
        .where((u) => u.playerId == playerId && u.isAlive && idSet.contains(u.id))
        .toList();
  }

  UnitEntity? findUnitById(int id) {
    for (final u in units) {
      if (u.id == id) return u;
    }
    return null;
  }

  BuildingEntity? findBuildingById(int id) {
    for (final b in buildings) {
      if (b.id == id) return b;
    }
    return null;
  }

  ResourceNode? findResourceById(int id) {
    for (final r in resources) {
      if (r.id == id) return r;
    }
    return null;
  }

  BuildingEntity? _findNearestDropOff(int playerId, double x, double y) {
    BuildingEntity? best;
    double bestDist = double.infinity;
    for (final b in buildings) {
      if (b.playerId == playerId &&
          b.isAlive &&
          b.isComplete &&
          b.spec.isDropOff) {
        final d = _distanceSq(x, y, b.centerX, b.centerY);
        if (d < bestDist) {
          bestDist = d;
          best = b;
        }
      }
    }
    return best;
  }

  ResourceNode? _findNearbySameResource(
    double x,
    double y,
    ResourceType type,
    double maxDist,
  ) {
    ResourceNode? best;
    double bestDist = maxDist * maxDist;
    for (final r in resources) {
      if (r.isDepleted || r.type != type) continue;
      final d = _distanceSq(x, y, r.x, r.y);
      if (d < bestDist) {
        bestDist = d;
        best = r;
      }
    }
    return best;
  }

  UnitEntity? findClosestEnemyUnit(
    int playerId,
    double x,
    double y,
    double maxRadius,
  ) {
    UnitEntity? best;
    double bestDist = maxRadius * maxRadius;
    for (final u in units) {
      if (!u.isAlive || !areEnemies(playerId, u.playerId)) continue;
      final d = _distanceSq(x, y, u.x, u.y);
      if (d < bestDist) {
        bestDist = d;
        best = u;
      }
    }
    return best;
  }

  BuildingEntity? findClosestEnemyBuilding(
    int playerId,
    double x,
    double y,
    double maxRadius,
  ) {
    BuildingEntity? best;
    double bestDist = maxRadius * maxRadius;
    for (final b in buildings) {
      if (!b.isAlive || !areEnemies(playerId, b.playerId)) continue;
      final d = _distanceSq(x, y, b.centerX, b.centerY);
      if (d < bestDist) {
        bestDist = d;
        best = b;
      }
    }
    return best;
  }

  bool hasWallAt(int playerId, int tx, int ty) {
    for (final b in buildings) {
      if (b.playerId == playerId &&
          b.isAlive &&
          b.type == BuildingType.wall &&
          b.tileX == tx &&
          b.tileY == ty) {
        return true;
      }
    }
    return false;
  }

  void _queueLocalSound(int playerId, SoundCue cue) {
    if (playerId == config.localPlayerId) {
      pendingSounds.add(cue);
    }
  }

  /// Notifies the defender's empire (and allies on the same team) that an attack is occurring,
  /// so idle military units across the map automatically rush to defend!
  void _triggerUnderAttackAlert({
    required int defenderPlayerId,
    required double x,
    required double y,
    int attackerUnitId = -1,
  }) {
    final defender = players[defenderPlayerId];
    if (defender == null) return;
    final wasQuiet = tick - defender.lastAttackAlertTick > 160;
    defender.lastAttackAlertTick = tick;
    defender.lastAttackAlertX = x;
    defender.lastAttackAlertY = y;
    defender.lastAttackAlertAttackerId = attackerUnitId;

    if (defenderPlayerId == config.localPlayerId && wasQuiet) {
      effects.add(VisualEffect(
        kind: VfxKind.attackRipple,
        x: x,
        y: y,
        colorArgb: 0xFFFF1744,
        maxAge: 0.9,
      ));
      effects.add(VisualEffect(
        kind: VfxKind.floatingText,
        x: x,
        y: y - 0.8,
        colorArgb: 0xFFFF8A80,
        maxAge: 1.6,
        text: '¡Bajo ataque!',
      ));
    }
  }

  static double _distance(double ax, double ay, double bx, double by) {
    final dx = ax - bx;
    final dy = ay - by;
    return math.sqrt(dx * dx + dy * dy);
  }

  static double _distanceSq(double ax, double ay, double bx, double by) {
    final dx = ax - bx;
    final dy = ay - by;
    return dx * dx + dy * dy;
  }
}

/// Core runtime entities for units, buildings, resource nodes, projectiles, and VFX.
library;

import 'models.dart';

class Vec2 {
  double x;
  double y;

  Vec2(this.x, this.y);

  double distanceTo(Vec2 other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return _sqrt(dx * dx + dy * dy);
  }

  double distanceSquaredTo(double ox, double oy) {
    final dx = x - ox;
    final dy = y - oy;
    return dx * dx + dy * dy;
  }

  static double _sqrt(double v) => v <= 0 ? 0 : _fastSqrt(v);

  static double _fastSqrt(double v) {
    // dart:math sqrt is imported in callers; keep Vec2 dependency-free using Newton
    double x = v;
    for (int i = 0; i < 8; i++) {
      x = 0.5 * (x + v / x);
    }
    return x;
  }
}

class ResourceNode {
  final int id;
  final ResourceType type;
  final double x;
  final double y;
  final int tileX;
  final int tileY;
  final int variant; // visual variation (pine/oak, berry cluster, gold crystal)
  int remaining;
  final int maxAmount;

  ResourceNode({
    required this.id,
    required this.type,
    required this.x,
    required this.y,
    required this.tileX,
    required this.tileY,
    required this.variant,
    required this.remaining,
  }) : maxAmount = remaining;

  bool get isDepleted => remaining <= 0;
}

class TrainQueueItem {
  final UnitType unitType;
  double remainingTime;
  final double totalTime;

  TrainQueueItem({
    required this.unitType,
    required this.totalTime,
  }) : remainingTime = totalTime;

  double get progress => 1.0 - (remainingTime / totalTime).clamp(0.0, 1.0);
}

class ResearchState {
  final UpgradeType upgradeType;
  double remainingTime;
  final double totalTime;

  ResearchState({
    required this.upgradeType,
    required this.totalTime,
  }) : remainingTime = totalTime;

  double get progress => 1.0 - (remainingTime / totalTime).clamp(0.0, 1.0);
}

class BuildingEntity {
  final int id;
  final int playerId;
  final BuildingType type;
  final int tileX;
  final int tileY;
  final int tileSize;
  double hp;
  double maxHp;
  bool isComplete;
  double buildProgress; // 0..1
  double rallyX;
  double rallyY;
  double attackCooldownTimer = 0;
  final List<TrainQueueItem> trainQueue = [];
  ResearchState? activeResearch;

  BuildingEntity({
    required this.id,
    required this.playerId,
    required this.type,
    required this.tileX,
    required this.tileY,
    required this.tileSize,
    required this.maxHp,
    required this.isComplete,
  })  : hp = isComplete ? maxHp : (maxHp * 0.12),
        buildProgress = isComplete ? 1.0 : 0.0,
        rallyX = tileX + tileSize * 0.5,
        rallyY = tileY + tileSize + 0.9;

  double get centerX => tileX + tileSize * 0.5;
  double get centerY => tileY + tileSize * 0.5;
  bool get isAlive => hp > 0;
  BuildingSpec get spec => kBuildingSpecs[type]!;
}

/// A queued construction blueprint waiting until the player accumulates enough resources.
class PlannedBuilding {
  final int id;
  final int playerId;
  final BuildingType type;
  final int tileX;
  final int tileY;
  final int tileSize;
  final List<int> assignedVillagerIds;

  PlannedBuilding({
    required this.id,
    required this.playerId,
    required this.type,
    required this.tileX,
    required this.tileY,
    required this.tileSize,
    required this.assignedVillagerIds,
  });

  double get centerX => tileX + tileSize * 0.5;
  double get centerY => tileY + tileSize * 0.5;
  BuildingSpec get spec => kBuildingSpecs[type]!;
}

class UnitEntity {
  final int id;
  final int playerId;
  final UnitType type;
  double x;
  double y;
  double hp;
  final double maxHp;

  // Facing direction (-1 left, 1 right) & animation phase
  double facingX = 1.0;
  double facingY = 1.0;
  UnitAnimState animState = UnitAnimState.idle;
  double animTime = 0.0;
  double deathTimer = 0.0;

  // Pathing & Orders
  List<Vec2> path = [];
  int pathIndex = 0;
  double moveTargetX = 0;
  double moveTargetY = 0;
  bool hasMoveOrder = false;
  bool isAttackMove = false;

  int targetUnitId = -1;
  int targetBuildingId = -1;
  int targetResourceId = -1;
  int buildTargetId = -1;

  // Villager gathering state
  ResourceType? carryingType;
  int carryingAmount = 0;
  bool returningToDropOff = false;
  double gatherAccumulator = 0.0;

  // Combat cooldown
  double attackCooldownTimer = 0.0;
  double hitFlashTimer = 0.0;

  UnitEntity({
    required this.id,
    required this.playerId,
    required this.type,
    required this.x,
    required this.y,
    required this.maxHp,
  }) : hp = maxHp;

  bool get isAlive => hp > 0 && animState != UnitAnimState.dying;
  bool get isDeadAndGone => animState == UnitAnimState.dying && deathTimer <= 0;
  UnitSpec get spec => kUnitSpecs[type]!;

  void clearOrders() {
    path = [];
    pathIndex = 0;
    hasMoveOrder = false;
    isAttackMove = false;
    targetUnitId = -1;
    targetBuildingId = -1;
    targetResourceId = -1;
    buildTargetId = -1;
    returningToDropOff = false;
  }
}

enum ProjectileKind { arrow, fireArrow, towerBolt }

class ProjectileEntity {
  final int id;
  final int ownerPlayerId;
  final ProjectileKind kind;
  double x;
  double y;
  final double startX;
  final double startY;
  final double targetX;
  final double targetY;
  final int targetUnitId;
  final int targetBuildingId;
  final double damage;
  final UnitType? bonusAgainst;
  final double bonusDamage;
  double progress = 0.0; // 0..1
  final double duration;

  ProjectileEntity({
    required this.id,
    required this.ownerPlayerId,
    required this.kind,
    required this.startX,
    required this.startY,
    required this.targetX,
    required this.targetY,
    required this.targetUnitId,
    required this.targetBuildingId,
    required this.damage,
    required this.duration,
    this.bonusAgainst,
    this.bonusDamage = 0,
  })  : x = startX,
        y = startY;
}

enum VfxKind {
  moveRipple,
  attackRipple,
  gatherRipple,
  buildRipple,
  hitSpark,
  mythicShockwave,
  woodChip,
  goldSpark,
  floatingText,
}

class VisualEffect {
  final VfxKind kind;
  final double x;
  final double y;
  final int colorArgb;
  final String? text;
  double age = 0.0;
  final double maxAge;

  VisualEffect({
    required this.kind,
    required this.x,
    required this.y,
    required this.colorArgb,
    required this.maxAge,
    this.text,
  });

  double get t => (age / maxAge).clamp(0.0, 1.0);
  bool get isExpired => age >= maxAge;
}

enum SoundCue {
  uiClick,
  cmdOrder,
  chop,
  mine,
  sword,
  arrow,
  buildDone,
  horn,
  trainDone,
  victory,
}

class PlayerRuntimeState {
  final PlayerSlotConfig config;
  final ResourcePool resources;
  final Set<UpgradeType> completedUpgrades = {};
  AgeLevel age = AgeLevel.archaic;
  bool defeated = false;
  int score = 0;

  // Under-attack distress call for idle military auto-defense
  int lastAttackAlertTick = -9999;
  double lastAttackAlertX = 0.0;
  double lastAttackAlertY = 0.0;
  int lastAttackAlertAttackerId = -1;

  PlayerRuntimeState({
    required this.config,
    required this.resources,
  });

  bool hasAge(AgeLevel required) => age.index >= required.index;

  int get towerLevel {
    if (completedUpgrades.contains(UpgradeType.mythicKeep)) return 2;
    if (completedUpgrades.contains(UpgradeType.guardTower)) return 1;
    return 0;
  }

  double get ageAttackMultiplier =>
      age == AgeLevel.mythic ? 1.2 : (age == AgeLevel.classical ? 1.08 : 1.0);
  double get ageBuildingHpMultiplier =>
      age == AgeLevel.mythic ? 1.3 : (age == AgeLevel.classical ? 1.15 : 1.0);

  int get meleeAttackBonus =>
      (completedUpgrades.contains(UpgradeType.forging) ? 4 : 0) +
      (age == AgeLevel.mythic ? 3 : 0);
  int get armorBonus =>
      (completedUpgrades.contains(UpgradeType.shields) ? 2 : 0) +
      (age == AgeLevel.mythic ? 1 : 0);
  double get gatherRateMultiplier =>
      completedUpgrades.contains(UpgradeType.gatheringTools) ? 1.35 : 1.0;
  int get carryCapacity =>
      completedUpgrades.contains(UpgradeType.gatheringTools) ? 15 : 10;
  int get rangedAttackBonus =>
      (completedUpgrades.contains(UpgradeType.fireArrows) ? 4 : 0) +
      (age == AgeLevel.mythic ? 2 : 0);
  double get rangedRangeBonus =>
      completedUpgrades.contains(UpgradeType.fireArrows) ? 1.4 : 0.0;

  double get towerAttackBonus =>
      (towerLevel == 2 ? 16.0 : (towerLevel == 1 ? 6.0 : 0.0)) +
      rangedAttackBonus;
  double get towerRangeBonus =>
      (towerLevel == 2 ? 2.5 : (towerLevel == 1 ? 1.2 : 0.0)) +
      rangedRangeBonus;
  double get towerCooldownMultiplier => towerLevel == 2 ? 0.72 : 1.0;
  double get towerHpBonus =>
      towerLevel == 2 ? 660.0 : (towerLevel == 1 ? 260.0 : 0.0);
}

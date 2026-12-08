/// Core data definitions, stats, and match configuration for Age of Realms.
library;

enum ResourceType { wood, food, gold }

enum TerrainType { grass, grassLush, dirt, sand, shallowWater, water, cliff }

enum UnitType { villager, infantry, archer, cavalry, mythic }

enum BuildingType {
  townCenter,
  house,
  barracks,
  archeryRange,
  blacksmith,
  tower,
  wall,
}

enum UpgradeType {
  forging,
  shields,
  gatheringTools,
  fireArrows,
  guardTower,
  mythicKeep,
  ageClassical,
  ageMythic,
}

enum AgeLevel { archaic, classical, mythic }

String ageNameEs(AgeLevel age) => switch (age) {
      AgeLevel.archaic => 'I. Arcaica',
      AgeLevel.classical => 'II. Clásica',
      AgeLevel.mythic => 'III. Mítica',
    };

enum MapPreset { goldenValley, twinRivers, titansPass }

enum AiDifficulty { easy, normal, hard }

enum UnitAnimState { idle, move, gather, build, attack, dying }

class ResourceCost {
  final int wood;
  final int food;
  final int gold;

  const ResourceCost({this.wood = 0, this.food = 0, this.gold = 0});

  bool canAfford(ResourcePool pool) =>
      pool.wood >= wood && pool.food >= food && pool.gold >= gold;

  String shortLabel() {
    final parts = <String>[];
    if (wood > 0) parts.add('${wood}M');
    if (food > 0) parts.add('${food}A');
    if (gold > 0) parts.add('${gold}O');
    return parts.join(' ');
  }
}

class ResourcePool {
  int wood;
  int food;
  int gold;

  ResourcePool({this.wood = 250, this.food = 250, this.gold = 150});

  bool canAfford(ResourceCost cost) => cost.canAfford(this);

  bool spend(ResourceCost cost) {
    if (!canAfford(cost)) return false;
    wood -= cost.wood;
    food -= cost.food;
    gold -= cost.gold;
    return true;
  }

  void add(ResourceType type, int amount) {
    switch (type) {
      case ResourceType.wood:
        wood += amount;
      case ResourceType.food:
        food += amount;
      case ResourceType.gold:
        gold += amount;
    }
  }

  void refund(ResourceCost cost) {
    wood += cost.wood;
    food += cost.food;
    gold += cost.gold;
  }
}

class UnitSpec {
  final UnitType type;
  final String nameEs;
  final String shortDescEs;
  final ResourceCost cost;
  final double maxHp;
  final double attack;
  final double armor;
  final double range;
  final double speed; // tiles per second
  final double attackCooldown; // seconds
  final double visionRadius; // tiles
  final double trainTime; // seconds
  final int popCost;
  final bool isRanged;
  final double splashRadius;
  final UnitType? bonusAgainst;
  final double bonusDamage;
  final AgeLevel requiredAge;

  const UnitSpec({
    required this.type,
    required this.nameEs,
    required this.shortDescEs,
    required this.cost,
    required this.maxHp,
    required this.attack,
    required this.armor,
    required this.range,
    required this.speed,
    required this.attackCooldown,
    required this.visionRadius,
    required this.trainTime,
    this.popCost = 1,
    this.isRanged = false,
    this.splashRadius = 0.0,
    this.bonusAgainst,
    this.bonusDamage = 0.0,
    this.requiredAge = AgeLevel.archaic,
  });
}

class BuildingSpec {
  final BuildingType type;
  final String nameEs;
  final String shortDescEs;
  final ResourceCost cost;
  final double maxHp;
  final int tileSize; // 1, 2, or 3
  final double buildTime; // seconds
  final double visionRadius;
  final int popBonus;
  final double attack;
  final double attackRange;
  final double attackCooldown;
  final bool isDropOff;
  final List<UnitType> trainableUnits;
  final List<UpgradeType> upgrades;
  final AgeLevel requiredAge;

  const BuildingSpec({
    required this.type,
    required this.nameEs,
    required this.shortDescEs,
    required this.cost,
    required this.maxHp,
    required this.tileSize,
    required this.buildTime,
    required this.visionRadius,
    this.popBonus = 0,
    this.attack = 0,
    this.attackRange = 0,
    this.attackCooldown = 1.5,
    this.isDropOff = false,
    this.trainableUnits = const [],
    this.upgrades = const [],
    this.requiredAge = AgeLevel.archaic,
  });
}

class UpgradeSpec {
  final UpgradeType type;
  final String nameEs;
  final String descEs;
  final ResourceCost cost;
  final double researchTime;
  final AgeLevel requiredAge;
  final UpgradeType? prerequisite;

  const UpgradeSpec({
    required this.type,
    required this.nameEs,
    required this.descEs,
    required this.cost,
    required this.researchTime,
    this.requiredAge = AgeLevel.archaic,
    this.prerequisite,
  });
}

const Map<UnitType, UnitSpec> kUnitSpecs = {
  UnitType.villager: UnitSpec(
    type: UnitType.villager,
    nameEs: 'Aldeano',
    shortDescEs: 'Recolecta recursos y construye edificios',
    cost: ResourceCost(food: 50),
    maxHp: 45,
    attack: 4,
    armor: 0,
    range: 0.9,
    speed: 2.35,
    attackCooldown: 1.4,
    visionRadius: 5.5,
    trainTime: 6.5,
  ),
  UnitType.infantry: UnitSpec(
    type: UnitType.infantry,
    nameEs: 'Hoplita',
    shortDescEs: 'Infantería resistente, fuerte vs caballería',
    cost: ResourceCost(food: 60, gold: 25),
    maxHp: 95,
    attack: 12,
    armor: 2,
    range: 1.0,
    speed: 2.45,
    attackCooldown: 1.15,
    visionRadius: 6.0,
    trainTime: 7.5,
    bonusAgainst: UnitType.cavalry,
    bonusDamage: 6,
  ),
  UnitType.archer: UnitSpec(
    type: UnitType.archer,
    nameEs: 'Arquero',
    shortDescEs: 'Ataque a distancia, fuerte vs infantería',
    cost: ResourceCost(wood: 45, gold: 35),
    maxHp: 62,
    attack: 11,
    armor: 0,
    range: 5.2,
    speed: 2.55,
    attackCooldown: 1.35,
    visionRadius: 7.2,
    trainTime: 8.0,
    isRanged: true,
    bonusAgainst: UnitType.infantry,
    bonusDamage: 5,
  ),
  UnitType.cavalry: UnitSpec(
    type: UnitType.cavalry,
    nameEs: 'Jinete',
    shortDescEs: 'Caballería veloz, fuerte vs arqueros',
    cost: ResourceCost(food: 75, gold: 50),
    maxHp: 130,
    attack: 15,
    armor: 2,
    range: 1.15,
    speed: 3.65,
    attackCooldown: 1.2,
    visionRadius: 6.8,
    trainTime: 9.5,
    popCost: 2,
    bonusAgainst: UnitType.archer,
    bonusDamage: 7,
    requiredAge: AgeLevel.classical,
  ),
  UnitType.mythic: UnitSpec(
    type: UnitType.mythic,
    nameEs: 'Minotauro',
    shortDescEs: 'Unidad mítica: embestida con daño en área',
    cost: ResourceCost(food: 110, gold: 120),
    maxHp: 260,
    attack: 26,
    armor: 4,
    range: 1.3,
    speed: 2.85,
    attackCooldown: 1.45,
    visionRadius: 7.0,
    trainTime: 13.0,
    popCost: 3,
    splashRadius: 1.65,
    requiredAge: AgeLevel.mythic,
  ),
};

const Map<BuildingType, BuildingSpec> kBuildingSpecs = {
  BuildingType.townCenter: BuildingSpec(
    type: BuildingType.townCenter,
    nameEs: 'Centro Urbano',
    shortDescEs: 'Entrena aldeanos y recibe recursos',
    cost: ResourceCost(wood: 250, gold: 100),
    maxHp: 1200,
    tileSize: 3,
    buildTime: 22.0,
    visionRadius: 9.0,
    popBonus: 10,
    attack: 12,
    attackRange: 6.2,
    attackCooldown: 1.5,
    isDropOff: true,
    trainableUnits: [UnitType.villager],
    upgrades: [UpgradeType.ageClassical, UpgradeType.ageMythic],
  ),
  BuildingType.house: BuildingSpec(
    type: BuildingType.house,
    nameEs: 'Casa',
    shortDescEs: '+5 límite de población',
    cost: ResourceCost(wood: 35),
    maxHp: 320,
    tileSize: 2,
    buildTime: 7.0,
    visionRadius: 5.0,
    popBonus: 5,
  ),
  BuildingType.barracks: BuildingSpec(
    type: BuildingType.barracks,
    nameEs: 'Cuartel',
    shortDescEs: 'Entrena Hoplitas y Minotauros',
    cost: ResourceCost(wood: 140),
    maxHp: 680,
    tileSize: 3,
    buildTime: 13.0,
    visionRadius: 6.0,
    trainableUnits: [UnitType.infantry, UnitType.mythic],
  ),
  BuildingType.archeryRange: BuildingSpec(
    type: BuildingType.archeryRange,
    nameEs: 'Campo Militar',
    shortDescEs: 'Entrena Arqueros y Jinetes',
    cost: ResourceCost(wood: 150, gold: 30),
    maxHp: 640,
    tileSize: 3,
    buildTime: 13.5,
    visionRadius: 6.0,
    trainableUnits: [UnitType.archer, UnitType.cavalry],
  ),
  BuildingType.blacksmith: BuildingSpec(
    type: BuildingType.blacksmith,
    nameEs: 'Herrería',
    shortDescEs: 'Mejoras de ataque, armadura y recolección',
    cost: ResourceCost(wood: 130, gold: 40),
    maxHp: 560,
    tileSize: 2,
    buildTime: 12.0,
    visionRadius: 5.5,
    upgrades: [
      UpgradeType.forging,
      UpgradeType.shields,
      UpgradeType.gatheringTools,
      UpgradeType.fireArrows,
    ],
  ),
  BuildingType.tower: BuildingSpec(
    type: BuildingType.tower,
    nameEs: 'Torre',
    shortDescEs: 'Defensa automática con mejoras de fortaleza',
    cost: ResourceCost(wood: 85, gold: 55),
    maxHp: 540,
    tileSize: 2,
    buildTime: 11.0,
    visionRadius: 9.5,
    attack: 16,
    attackRange: 7.2,
    attackCooldown: 1.25,
    upgrades: [UpgradeType.guardTower, UpgradeType.mythicKeep],
  ),
  BuildingType.wall: BuildingSpec(
    type: BuildingType.wall,
    nameEs: 'Muro',
    shortDescEs: 'Barrera defensiva conectable',
    cost: ResourceCost(wood: 12, gold: 8),
    maxHp: 420,
    tileSize: 1,
    buildTime: 3.5,
    visionRadius: 3.5,
  ),
};

const Map<UpgradeType, UpgradeSpec> kUpgradeSpecs = {
  UpgradeType.forging: UpgradeSpec(
    type: UpgradeType.forging,
    nameEs: 'Forja de Bronce',
    descEs: '+4 ataque a infantería, caballería y míticos',
    cost: ResourceCost(food: 100, gold: 80),
    researchTime: 12.0,
  ),
  UpgradeType.shields: UpgradeSpec(
    type: UpgradeType.shields,
    nameEs: 'Escudos Reforzados',
    descEs: '+2 armadura a todas tus unidades',
    cost: ResourceCost(food: 90, gold: 90),
    researchTime: 12.0,
  ),
  UpgradeType.gatheringTools: UpgradeSpec(
    type: UpgradeType.gatheringTools,
    nameEs: 'Hachas y Picos',
    descEs: '+35% velocidad de recolección y +5 carga',
    cost: ResourceCost(wood: 90, food: 80),
    researchTime: 10.0,
  ),
  UpgradeType.fireArrows: UpgradeSpec(
    type: UpgradeType.fireArrows,
    nameEs: 'Flechas de Fuego',
    descEs: '+4 daño y +1.4 alcance a arqueros y torres',
    cost: ResourceCost(wood: 110, gold: 100),
    researchTime: 13.0,
    requiredAge: AgeLevel.classical,
  ),
  UpgradeType.guardTower: UpgradeSpec(
    type: UpgradeType.guardTower,
    nameEs: 'Torre Guardia',
    descEs: '+260 HP, +6 daño y +1.2 alcance a todas las Torres',
    cost: ResourceCost(wood: 95, gold: 80),
    researchTime: 11.0,
    requiredAge: AgeLevel.classical,
  ),
  UpgradeType.mythicKeep: UpgradeSpec(
    type: UpgradeType.mythicKeep,
    nameEs: 'Fortaleza Mítica',
    descEs: '+400 HP, +10 daño, disparo rápido y brasero mítico',
    cost: ResourceCost(wood: 150, gold: 160),
    researchTime: 14.0,
    requiredAge: AgeLevel.mythic,
    prerequisite: UpgradeType.guardTower,
  ),
  UpgradeType.ageClassical: UpgradeSpec(
    type: UpgradeType.ageClassical,
    nameEs: 'Edad Clásica',
    descEs: 'Avanza a Edad II: desbloquea Jinetes, Torre Guardia y +15% HP',
    cost: ResourceCost(food: 220, gold: 120),
    researchTime: 14.0,
    requiredAge: AgeLevel.archaic,
  ),
  UpgradeType.ageMythic: UpgradeSpec(
    type: UpgradeType.ageMythic,
    nameEs: 'Edad Mítica',
    descEs: 'Avanza a Edad III: desbloquea Minotauro, Fortaleza Mítica y +20% ataque',
    cost: ResourceCost(food: 360, gold: 260),
    researchTime: 18.0,
    requiredAge: AgeLevel.classical,
    prerequisite: UpgradeType.ageClassical,
  ),
};

class PlayerColorPalette {
  final int index;
  final String nameEs;
  final int primaryArgb;
  final int accentArgb;

  const PlayerColorPalette({
    required this.index,
    required this.nameEs,
    required this.primaryArgb,
    required this.accentArgb,
  });
}

const List<PlayerColorPalette> kPlayerColors = [
  PlayerColorPalette(
    index: 0,
    nameEs: 'Azul Real',
    primaryArgb: 0xFF2B6CB0,
    accentArgb: 0xFF90CDF4,
  ),
  PlayerColorPalette(
    index: 1,
    nameEs: 'Carmesí',
    primaryArgb: 0xFFC53030,
    accentArgb: 0xFFFEB2B2,
  ),
  PlayerColorPalette(
    index: 2,
    nameEs: 'Esmeralda',
    primaryArgb: 0xFF2F855A,
    accentArgb: 0xFF9AE6B4,
  ),
  PlayerColorPalette(
    index: 3,
    nameEs: 'Ámbar Solar',
    primaryArgb: 0xFFD69E2E,
    accentArgb: 0xFFFAF089,
  ),
  PlayerColorPalette(
    index: 4,
    nameEs: 'Púrpura',
    primaryArgb: 0xFF6B46C1,
    accentArgb: 0xFFD6BCFA,
  ),
  PlayerColorPalette(
    index: 5,
    nameEs: 'Turquesa',
    primaryArgb: 0xFF0987A0,
    accentArgb: 0xFF9DECF9,
  ),
];

class PlayerSlotConfig {
  final int playerId;
  final String name;
  final int colorIndex;
  final int team; // 1..4 (different team = enemy)
  final bool isAi;
  final AiDifficulty aiDifficulty;
  final bool isHost;
  final bool isReady;

  const PlayerSlotConfig({
    required this.playerId,
    required this.name,
    required this.colorIndex,
    required this.team,
    this.isAi = false,
    this.aiDifficulty = AiDifficulty.normal,
    this.isHost = false,
    this.isReady = true,
  });

  PlayerSlotConfig copyWith({
    int? playerId,
    String? name,
    int? colorIndex,
    int? team,
    bool? isAi,
    AiDifficulty? aiDifficulty,
    bool? isHost,
    bool? isReady,
  }) {
    return PlayerSlotConfig(
      playerId: playerId ?? this.playerId,
      name: name ?? this.name,
      colorIndex: colorIndex ?? this.colorIndex,
      team: team ?? this.team,
      isAi: isAi ?? this.isAi,
      aiDifficulty: aiDifficulty ?? this.aiDifficulty,
      isHost: isHost ?? this.isHost,
      isReady: isReady ?? this.isReady,
    );
  }

  Map<String, dynamic> toJson() => {
        'playerId': playerId,
        'name': name,
        'colorIndex': colorIndex,
        'team': team,
        'isAi': isAi,
        'aiDifficulty': aiDifficulty.index,
        'isHost': isHost,
        'isReady': isReady,
      };

  factory PlayerSlotConfig.fromJson(Map<String, dynamic> json) =>
      PlayerSlotConfig(
        playerId: json['playerId'] as int,
        name: json['name'] as String,
        colorIndex: (json['colorIndex'] as int?) ?? 0,
        team: (json['team'] as int?) ?? 1,
        isAi: (json['isAi'] as bool?) ?? false,
        aiDifficulty: AiDifficulty
            .values[(json['aiDifficulty'] as int?) ?? AiDifficulty.normal.index],
        isHost: (json['isHost'] as bool?) ?? false,
        isReady: (json['isReady'] as bool?) ?? true,
      );
}

class MatchConfig {
  final int seed;
  final MapPreset mapPreset;
  final bool fastStart;
  final List<PlayerSlotConfig> players;
  final int localPlayerId;
  final bool isMultiplayer;

  const MatchConfig({
    required this.seed,
    required this.mapPreset,
    this.fastStart = false,
    required this.players,
    required this.localPlayerId,
    this.isMultiplayer = false,
  });

  Map<String, dynamic> toJson() => {
        'seed': seed,
        'mapPreset': mapPreset.index,
        'fastStart': fastStart,
        'players': players.map((p) => p.toJson()).toList(),
        'isMultiplayer': isMultiplayer,
      };

  factory MatchConfig.fromJson(
    Map<String, dynamic> json, {
    required int localPlayerId,
  }) {
    return MatchConfig(
      seed: json['seed'] as int,
      mapPreset: MapPreset.values[(json['mapPreset'] as int?) ?? 0],
      fastStart: (json['fastStart'] as bool?) ?? false,
      players: (json['players'] as List<dynamic>)
          .map((e) => PlayerSlotConfig.fromJson(e as Map<String, dynamic>))
          .toList(),
      localPlayerId: localPlayerId,
      isMultiplayer: (json['isMultiplayer'] as bool?) ?? true,
    );
  }
}

String mapPresetNameEs(MapPreset preset) {
  switch (preset) {
    case MapPreset.goldenValley:
      return 'Valle Dorado';
    case MapPreset.twinRivers:
      return 'Ríos Gemelos';
    case MapPreset.titansPass:
      return 'Paso de Titanes';
  }
}

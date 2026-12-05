/// Deterministic, compact network commands for lockstep / input-sync RTS play.
library;

import 'models.dart';

enum CommandType {
  move,
  attackMove,
  gather,
  attackUnit,
  attackBuilding,
  build,
  repair,
  train,
  upgrade,
  setRally,
  stop,
  deleteEntity,
  surrender,
}

class GameCommand {
  final CommandType type;
  final int playerId;
  final List<int> entityIds;
  final double targetX;
  final double targetY;
  final int targetId;
  final BuildingType? buildingType;
  final UnitType? unitType;
  final UpgradeType? upgradeType;

  const GameCommand({
    required this.type,
    required this.playerId,
    this.entityIds = const [],
    this.targetX = 0,
    this.targetY = 0,
    this.targetId = -1,
    this.buildingType,
    this.unitType,
    this.upgradeType,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      't': type.index,
      'p': playerId,
    };
    if (entityIds.isNotEmpty) map['e'] = entityIds;
    if (targetX != 0 || targetY != 0) {
      map['x'] = (targetX * 100).round() / 100.0;
      map['y'] = (targetY * 100).round() / 100.0;
    }
    if (targetId >= 0) map['id'] = targetId;
    if (buildingType != null) map['b'] = buildingType!.index;
    if (unitType != null) map['u'] = unitType!.index;
    if (upgradeType != null) map['g'] = upgradeType!.index;
    return map;
  }

  factory GameCommand.fromJson(Map<String, dynamic> json) {
    return GameCommand(
      type: CommandType.values[json['t'] as int],
      playerId: json['p'] as int,
      entityIds: (json['e'] as List<dynamic>?)
              ?.map((v) => v as int)
              .toList() ??
          const [],
      targetX: (json['x'] as num?)?.toDouble() ?? 0.0,
      targetY: (json['y'] as num?)?.toDouble() ?? 0.0,
      targetId: (json['id'] as int?) ?? -1,
      buildingType: json['b'] != null
          ? BuildingType.values[json['b'] as int]
          : null,
      unitType: json['u'] != null ? UnitType.values[json['u'] as int] : null,
      upgradeType: json['g'] != null
          ? UpgradeType.values[json['g'] as int]
          : null,
    );
  }
}

/// A synchronized batch of commands executed on a specific simulation tick.
class CommandTurnPacket {
  final int executeTick;
  final List<GameCommand> commands;

  const CommandTurnPacket({
    required this.executeTick,
    required this.commands,
  });

  Map<String, dynamic> toJson() => {
        'tick': executeTick,
        'cmds': commands.map((c) => c.toJson()).toList(),
      };

  factory CommandTurnPacket.fromJson(Map<String, dynamic> json) =>
      CommandTurnPacket(
        executeTick: json['tick'] as int,
        commands: (json['cmds'] as List<dynamic>? ?? const [])
            .map((e) => GameCommand.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

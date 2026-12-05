/// Decoupled network transport contracts shared by Solo, WiFi LAN, and Online Room modes.
library;

import '../engine/commands.dart';
import '../engine/models.dart';

class LobbyState {
  final String roomCode;
  final String roomName;
  final bool isLan;
  final String? hostAddress;
  final MapPreset mapPreset;
  final bool fastStart;
  final int hostPlayerId;
  final List<PlayerSlotConfig> players;

  const LobbyState({
    required this.roomCode,
    required this.roomName,
    required this.isLan,
    this.hostAddress,
    required this.mapPreset,
    required this.fastStart,
    required this.hostPlayerId,
    required this.players,
  });

  LobbyState copyWith({
    String? roomCode,
    String? roomName,
    bool? isLan,
    String? hostAddress,
    MapPreset? mapPreset,
    bool? fastStart,
    int? hostPlayerId,
    List<PlayerSlotConfig>? players,
  }) {
    return LobbyState(
      roomCode: roomCode ?? this.roomCode,
      roomName: roomName ?? this.roomName,
      isLan: isLan ?? this.isLan,
      hostAddress: hostAddress ?? this.hostAddress,
      mapPreset: mapPreset ?? this.mapPreset,
      fastStart: fastStart ?? this.fastStart,
      hostPlayerId: hostPlayerId ?? this.hostPlayerId,
      players: players ?? this.players,
    );
  }

  Map<String, dynamic> toJson() => {
        'roomCode': roomCode,
        'roomName': roomName,
        'isLan': isLan,
        'hostAddress': hostAddress,
        'mapPreset': mapPreset.index,
        'fastStart': fastStart,
        'hostPlayerId': hostPlayerId,
        'players': players.map((p) => p.toJson()).toList(),
      };

  factory LobbyState.fromJson(Map<String, dynamic> json) => LobbyState(
        roomCode: (json['roomCode'] as String?) ?? '',
        roomName: (json['roomName'] as String?) ?? 'Sala',
        isLan: (json['isLan'] as bool?) ?? false,
        hostAddress: json['hostAddress'] as String?,
        mapPreset: MapPreset.values[(json['mapPreset'] as int?) ?? 0],
        fastStart: (json['fastStart'] as bool?) ?? false,
        hostPlayerId: (json['hostPlayerId'] as int?) ?? 1,
        players: (json['players'] as List<dynamic>? ?? const [])
            .map((e) => PlayerSlotConfig.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class DiscoveredLanRoom {
  final String roomName;
  final String hostName;
  final String hostIp;
  final int port;
  final int playerCount;
  final int maxPlayers;
  final MapPreset mapPreset;
  final int lastSeenMs;

  const DiscoveredLanRoom({
    required this.roomName,
    required this.hostName,
    required this.hostIp,
    required this.port,
    required this.playerCount,
    required this.maxPlayers,
    required this.mapPreset,
    required this.lastSeenMs,
  });
}

abstract class GameSessionTransport {
  Stream<LobbyState> get lobbyStream;
  Stream<MatchConfig> get matchStartStream;
  Stream<CommandTurnPacket> get turnStream;
  Stream<String> get statusStream;

  LobbyState? get currentLobby;
  int get localPlayerId;
  bool get isHost;
  bool get isMultiplayer;

  Future<void> updateLocalPlayer({
    String? name,
    int? colorIndex,
    int? team,
    bool? isReady,
  });

  Future<void> updateSlot({
    required int playerId,
    int? colorIndex,
    int? team,
    AiDifficulty? aiDifficulty,
  });

  Future<void> updateMatchSettings({
    MapPreset? mapPreset,
    bool? fastStart,
  });

  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal});
  Future<void> removeSlot(int playerId);
  Future<void> startMatch();
  void sendCommand(GameCommand cmd);
  Future<void> dispose();
}

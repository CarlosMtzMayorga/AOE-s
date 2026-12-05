/// Stub for WiFi LAN UDP/Host transport when running in browser preview.
/// Native Android (.apk) uses lan_transport_io.dart with full UDP discovery & host server.
library;

import 'dart:async';

import '../engine/commands.dart';
import '../engine/models.dart';
import 'transport.dart';

const int kLanDiscoveryPort = 45677;
const int kLanGamePort = 45678;

class LanDiscoveryService {
  final _ctrl = StreamController<List<DiscoveredLanRoom>>.broadcast();
  Stream<List<DiscoveredLanRoom>> get roomsStream => _ctrl.stream;
  List<DiscoveredLanRoom> get rooms => const [];
  Future<void> start() async {}
  Future<void> dispose() async => _ctrl.close();
}

class LanHostTransport implements GameSessionTransport {
  static Future<LanHostTransport> start({
    required String hostName,
    int colorIndex = 0,
    int port = kLanGamePort,
  }) async {
    throw UnsupportedError(
      'WiFi Local (LAN) requiere la app Android (.apk). En esta vista previa usa Escaramuza Solo u Online (Código).',
    );
  }

  @override
  Stream<LobbyState> get lobbyStream => const Stream.empty();
  @override
  Stream<MatchConfig> get matchStartStream => const Stream.empty();
  @override
  Stream<CommandTurnPacket> get turnStream => const Stream.empty();
  @override
  Stream<String> get statusStream => const Stream.empty();
  @override
  Stream<ChatMessage> get chatStream => const Stream.empty();
  @override
  LobbyState? get currentLobby => null;
  @override
  List<ChatMessage> get chatHistory => const [];
  @override
  int get localPlayerId => 1;
  @override
  bool get isHost => true;
  @override
  bool get isMultiplayer => true;
  @override
  Future<void> updateLocalPlayer({String? name, int? colorIndex, int? team, bool? isReady}) async {}
  @override
  Future<void> updateSlot({required int playerId, int? colorIndex, int? team, AiDifficulty? aiDifficulty}) async {}
  @override
  Future<void> updateMatchSettings({MapPreset? mapPreset, bool? fastStart}) async {}
  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {}
  @override
  Future<void> removeSlot(int playerId) async {}
  @override
  Future<void> startMatch() async {}
  @override
  void sendCommand(GameCommand cmd) {}
  @override
  void sendChat(String text, {bool teamOnly = false}) {}
  @override
  Future<void> dispose() async {}
}

class LanClientTransport implements GameSessionTransport {
  static Future<LanClientTransport> connect({
    required String hostIp,
    int port = kLanGamePort,
    required String playerName,
    int colorIndex = 1,
  }) async {
    throw UnsupportedError(
      'WiFi Local (LAN) requiere la app Android (.apk). En esta vista previa usa Escaramuza Solo u Online (Código).',
    );
  }

  @override
  Stream<LobbyState> get lobbyStream => const Stream.empty();
  @override
  Stream<MatchConfig> get matchStartStream => const Stream.empty();
  @override
  Stream<CommandTurnPacket> get turnStream => const Stream.empty();
  @override
  Stream<String> get statusStream => const Stream.empty();
  @override
  Stream<ChatMessage> get chatStream => const Stream.empty();
  @override
  LobbyState? get currentLobby => null;
  @override
  List<ChatMessage> get chatHistory => const [];
  @override
  int get localPlayerId => 2;
  @override
  bool get isHost => false;
  @override
  bool get isMultiplayer => true;
  @override
  Future<void> updateLocalPlayer({String? name, int? colorIndex, int? team, bool? isReady}) async {}
  @override
  Future<void> updateSlot({required int playerId, int? colorIndex, int? team, AiDifficulty? aiDifficulty}) async {}
  @override
  Future<void> updateMatchSettings({MapPreset? mapPreset, bool? fastStart}) async {}
  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {}
  @override
  Future<void> removeSlot(int playerId) async {}
  @override
  Future<void> startMatch() async {}
  @override
  void sendCommand(GameCommand cmd) {}
  @override
  void sendChat(String text, {bool teamOnly = false}) {}
  @override
  Future<void> dispose() async {}
}

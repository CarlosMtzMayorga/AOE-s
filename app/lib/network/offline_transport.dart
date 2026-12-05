/// Instant local transport for Solo Skirmish vs AI bots.
library;

import 'dart:async';
import 'dart:math';

import '../engine/commands.dart';
import '../engine/models.dart';
import 'transport.dart';

class OfflineSessionTransport implements GameSessionTransport {
  final _lobbyCtrl = StreamController<LobbyState>.broadcast();
  final _matchCtrl = StreamController<MatchConfig>.broadcast();
  final _turnCtrl = StreamController<CommandTurnPacket>.broadcast();
  final _statusCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<ChatMessage>.broadcast();
  final List<ChatMessage> _chatHistory = [];

  LobbyState _lobby;
  int _nextId = 3;
  final List<GameCommand> _pendingCommands = [];

  OfflineSessionTransport({
    required String playerName,
    int colorIndex = 0,
  }) : _lobby = LobbyState(
          roomCode: 'LOCAL',
          roomName: 'Escaramuza Local',
          isLan: false,
          mapPreset: MapPreset.goldenValley,
          fastStart: false,
          hostPlayerId: 1,
          players: [
            PlayerSlotConfig(
              playerId: 1,
              name: playerName,
              colorIndex: colorIndex,
              team: 1,
              isHost: true,
            ),
            PlayerSlotConfig(
              playerId: 2,
              name: 'Bot Esparta',
              colorIndex: (colorIndex + 1) % kPlayerColors.length,
              team: 2,
              isAi: true,
              aiDifficulty: AiDifficulty.normal,
            ),
          ],
        );

  @override
  Stream<LobbyState> get lobbyStream => _lobbyCtrl.stream;
  @override
  Stream<MatchConfig> get matchStartStream => _matchCtrl.stream;
  @override
  Stream<CommandTurnPacket> get turnStream => _turnCtrl.stream;
  @override
  Stream<String> get statusStream => _statusCtrl.stream;
  @override
  Stream<ChatMessage> get chatStream => _chatCtrl.stream;

  @override
  LobbyState get currentLobby => _lobby;
  @override
  List<ChatMessage> get chatHistory => List.unmodifiable(_chatHistory);
  @override
  int get localPlayerId => 1;
  @override
  bool get isHost => true;
  @override
  bool get isMultiplayer => false;

  void _emitLobby() {
    if (!_lobbyCtrl.isClosed) _lobbyCtrl.add(_lobby);
  }

  @override
  Future<void> updateLocalPlayer({
    String? name,
    int? colorIndex,
    int? team,
    bool? isReady,
  }) async {
    _lobby = _lobby.copyWith(
      players: _lobby.players.map((p) {
        if (p.playerId != localPlayerId) return p;
        return p.copyWith(
          name: name,
          colorIndex: colorIndex,
          team: team,
          isReady: isReady,
        );
      }).toList(),
    );
    _emitLobby();
  }

  @override
  Future<void> updateSlot({
    required int playerId,
    int? colorIndex,
    int? team,
    AiDifficulty? aiDifficulty,
  }) async {
    _lobby = _lobby.copyWith(
      players: _lobby.players.map((p) {
        if (p.playerId != playerId) return p;
        return p.copyWith(
          colorIndex: colorIndex,
          team: team,
          aiDifficulty: aiDifficulty,
        );
      }).toList(),
    );
    _emitLobby();
  }

  @override
  Future<void> updateMatchSettings({
    MapPreset? mapPreset,
    bool? fastStart,
  }) async {
    _lobby = _lobby.copyWith(mapPreset: mapPreset, fastStart: fastStart);
    _emitLobby();
  }

  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {
    if (_lobby.players.length >= 4) return;
    const botNames = ['Bot Esparta', 'Bot Atenas', 'Bot Troya', 'Bot Olimpo'];
    final usedColors = _lobby.players.map((p) => p.colorIndex).toSet();
    int color = 0;
    for (int i = 0; i < kPlayerColors.length; i++) {
      if (!usedColors.contains(i)) {
        color = i;
        break;
      }
    }
    final id = _nextId++;
    final newBot = PlayerSlotConfig(
      playerId: id,
      name: botNames[(id - 2).clamp(0, botNames.length - 1)],
      colorIndex: color,
      team: _lobby.players.length + 1,
      isAi: true,
      aiDifficulty: difficulty,
    );
    _lobby = _lobby.copyWith(players: [..._lobby.players, newBot]);
    _emitLobby();
  }

  @override
  Future<void> removeSlot(int playerId) async {
    if (playerId == localPlayerId) return;
    _lobby = _lobby.copyWith(
      players: _lobby.players.where((p) => p.playerId != playerId).toList(),
    );
    _emitLobby();
  }

  @override
  Future<void> startMatch() async {
    final seed = Random().nextInt(0x7FFFFFFF);
    _matchCtrl.add(MatchConfig(
      seed: seed,
      mapPreset: _lobby.mapPreset,
      fastStart: _lobby.fastStart,
      players: _lobby.players,
      localPlayerId: localPlayerId,
      isMultiplayer: false,
    ));
  }

  @override
  void sendCommand(GameCommand cmd) {
    _pendingCommands.add(cmd);
  }

  @override
  void sendChat(String text, {bool teamOnly = false}) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    final me = _lobby.players.firstWhere(
      (p) => p.playerId == localPlayerId,
      orElse: () => _lobby.players.first,
    );
    final msg = ChatMessage(
      senderId: me.playerId,
      senderName: me.name,
      colorIndex: me.colorIndex,
      text: cleaned.length > 140 ? cleaned.substring(0, 140) : cleaned,
      teamOnly: teamOnly,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    _chatHistory.add(msg);
    if (_chatHistory.length > 50) _chatHistory.removeAt(0);
    if (!_chatCtrl.isClosed) _chatCtrl.add(msg);
  }

  List<GameCommand> drainOfflineCommands() {
    if (_pendingCommands.isEmpty) return const [];
    final copy = List<GameCommand>.from(_pendingCommands);
    _pendingCommands.clear();
    return copy;
  }

  @override
  Future<void> dispose() async {
    await _lobbyCtrl.close();
    await _matchCtrl.close();
    await _turnCtrl.close();
    await _statusCtrl.close();
    await _chatCtrl.close();
  }
}

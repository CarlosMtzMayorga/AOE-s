/// Internet (Online Room Code) multiplayer transport via lightweight WebSocket relay.
/// Works seamlessly across Android 4G/5G/WiFi and desktop preview via web_socket_channel.
library;

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../engine/commands.dart';
import '../engine/models.dart';
import 'transport.dart';

class OnlineSessionTransport implements GameSessionTransport {
  static const String compileTimeDefaultUrl = String.fromEnvironment(
    'DEFAULT_SERVER_URL',
    defaultValue: 'ws://localhost:8080',
  );

  final _lobbyCtrl = StreamController<LobbyState>.broadcast();
  final _matchCtrl = StreamController<MatchConfig>.broadcast();
  final _turnCtrl = StreamController<CommandTurnPacket>.broadcast();
  final _statusCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<ChatMessage>.broadcast();
  final List<ChatMessage> _chatHistory = [];

  final WebSocketChannel _channel;
  int _localPlayerId = 1;
  LobbyState? _lobby;

  OnlineSessionTransport._(this._channel);

  static Future<OnlineSessionTransport> createRoom({
    required String serverUrl,
    required String playerName,
    int colorIndex = 0,
  }) {
    return _connectAndHandshake(
      serverUrl: serverUrl,
      handshake: {
        'type': 'create_room',
        'name': playerName,
        'colorIndex': colorIndex,
      },
    );
  }

  static Future<OnlineSessionTransport> joinRoom({
    required String serverUrl,
    required String roomCode,
    required String playerName,
    int colorIndex = 1,
  }) {
    return _connectAndHandshake(
      serverUrl: serverUrl,
      handshake: {
        'type': 'join_room',
        'roomCode': roomCode.trim().toUpperCase(),
        'name': playerName,
        'colorIndex': colorIndex,
      },
    );
  }

  static Future<OnlineSessionTransport> _connectAndHandshake({
    required String serverUrl,
    required Map<String, dynamic> handshake,
  }) async {
    final normalized = _normalizeWsUrl(serverUrl);
    final channel = WebSocketChannel.connect(Uri.parse(normalized));
    await channel.ready.timeout(const Duration(seconds: 7));

    final transport = OnlineSessionTransport._(channel);
    final ready = Completer<void>();

    channel.stream.listen(
      (raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final type = msg['type'] as String?;
        if (type == 'welcome') {
          transport._localPlayerId = msg['playerId'] as int;
          transport._lobby =
              LobbyState.fromJson(msg['lobby'] as Map<String, dynamic>);
          if (!transport._lobbyCtrl.isClosed) {
            transport._lobbyCtrl.add(transport._lobby!);
          }
          if (!ready.isCompleted) ready.complete();
        } else if (type == 'lobby') {
          transport._lobby =
              LobbyState.fromJson(msg['lobby'] as Map<String, dynamic>);
          if (!transport._lobbyCtrl.isClosed) {
            transport._lobbyCtrl.add(transport._lobby!);
          }
        } else if (type == 'match_start') {
          final cfg = MatchConfig.fromJson(
            msg['config'] as Map<String, dynamic>,
            localPlayerId: transport._localPlayerId,
          );
          if (!transport._matchCtrl.isClosed) transport._matchCtrl.add(cfg);
        } else if (type == 'turn') {
          final pkt = CommandTurnPacket.fromJson(
            msg['packet'] as Map<String, dynamic>,
          );
          if (!transport._turnCtrl.isClosed) transport._turnCtrl.add(pkt);
        } else if (type == 'chat') {
          final chat =
              ChatMessage.fromJson(msg['msg'] as Map<String, dynamic>);
          transport._chatHistory.add(chat);
          if (transport._chatHistory.length > 50) {
            transport._chatHistory.removeAt(0);
          }
          if (!transport._chatCtrl.isClosed) transport._chatCtrl.add(chat);
        } else if (type == 'error') {
          final err = (msg['message'] as String?) ?? 'Error del servidor';
          if (!ready.isCompleted) ready.completeError(Exception(err));
          if (!transport._statusCtrl.isClosed) transport._statusCtrl.add(err);
        }
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(Exception('Conexión cerrada por el servidor'));
        }
        if (!transport._statusCtrl.isClosed) {
          transport._statusCtrl.add('Desconectado del servidor Online');
        }
      },
      onError: (Object err) {
        if (!ready.isCompleted) ready.completeError(err);
      },
    );

    channel.sink.add(jsonEncode(handshake));
    await ready.future.timeout(const Duration(seconds: 7));
    return transport;
  }

  static String _normalizeWsUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.startsWith('https://')) {
      return trimmed.replaceFirst('https://', 'wss://');
    }
    if (trimmed.startsWith('http://')) {
      return trimmed.replaceFirst('http://', 'ws://');
    }
    if (!trimmed.startsWith('ws://') && !trimmed.startsWith('wss://')) {
      return 'wss://$trimmed';
    }
    return trimmed;
  }

  void _send(Map<String, dynamic> payload) {
    try {
      _channel.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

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
  LobbyState? get currentLobby => _lobby;
  @override
  List<ChatMessage> get chatHistory => List.unmodifiable(_chatHistory);
  @override
  int get localPlayerId => _localPlayerId;
  @override
  bool get isHost => _lobby?.hostPlayerId == _localPlayerId;
  @override
  bool get isMultiplayer => true;

  @override
  Future<void> updateLocalPlayer({
    String? name,
    int? colorIndex,
    int? team,
    bool? isReady,
  }) async {
    _send({
      'type': 'update_player',
      'name': ?name,
      'colorIndex': ?colorIndex,
      'team': ?team,
      'isReady': ?isReady,
    });
  }

  @override
  Future<void> updateSlot({
    required int playerId,
    int? colorIndex,
    int? team,
    AiDifficulty? aiDifficulty,
  }) async {
    _send({
      'type': 'update_slot',
      'playerId': playerId,
      'colorIndex': ?colorIndex,
      'team': ?team,
      if (aiDifficulty != null) 'aiDifficulty': aiDifficulty.index,
    });
  }

  @override
  Future<void> updateMatchSettings({
    MapPreset? mapPreset,
    bool? fastStart,
  }) async {
    _send({
      'type': 'update_settings',
      if (mapPreset != null) 'mapPreset': mapPreset.index,
      'fastStart': ?fastStart,
    });
  }

  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {
    _send({'type': 'add_ai', 'difficulty': difficulty.index});
  }

  @override
  Future<void> removeSlot(int playerId) async {
    _send({'type': 'remove_slot', 'playerId': playerId});
  }

  @override
  Future<void> startMatch() async {
    _send({'type': 'start_match'});
  }

  @override
  void sendCommand(GameCommand cmd) {
    _send({'type': 'cmd', 'cmd': cmd.toJson()});
  }

  @override
  void sendChat(String text, {bool teamOnly = false}) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    _send({
      'type': 'chat',
      'text': cleaned.length > 140 ? cleaned.substring(0, 140) : cleaned,
      'teamOnly': teamOnly,
    });
  }

  @override
  Future<void> dispose() async {
    await _channel.sink.close();
    await _lobbyCtrl.close();
    await _matchCtrl.close();
    await _turnCtrl.close();
    await _statusCtrl.close();
    await _chatCtrl.close();
  }
}

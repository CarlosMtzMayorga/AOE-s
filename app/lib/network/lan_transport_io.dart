/// WiFi Local (LAN) multiplayer transport:
/// - UDP broadcast discovery on port 45677 (with Android WifiManager MulticastLock)
/// - Embedded WebSocket host server on port 45678
/// - 100ms (2-tick) authoritative deterministic lockstep turn broadcaster
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../engine/commands.dart';
import '../engine/models.dart';
import 'transport.dart';

const int kLanDiscoveryPort = 45677;
const int kLanGamePort = 45678;

class AndroidWifiHelper {
  static const _channel = MethodChannel('com.carlosmtz.ageofrealms/platform');

  static Future<void> acquireMulticastLock() async {
    try {
      await _channel.invokeMethod('acquireMulticastLock');
    } catch (_) {
      // Safe no-op on non-Android platforms / tests
    }
  }

  static Future<void> releaseMulticastLock() async {
    try {
      await _channel.invokeMethod('releaseMulticastLock');
    } catch (_) {}
  }

  static Future<String> getLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            return addr.address;
          }
        }
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  static Future<List<InternetAddress>> getBroadcastAddresses() async {
    final targets = <String>{'255.255.255.255'};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
          }
        }
      }
    } catch (_) {}
    return targets.map(InternetAddress.new).toList();
  }
}

/// Discovers LAN games broadcasted over local WiFi via UDP.
class LanDiscoveryService {
  RawDatagramSocket? _socket;
  Timer? _pruneTimer;
  final Map<String, DiscoveredLanRoom> _rooms = {};
  final _ctrl = StreamController<List<DiscoveredLanRoom>>.broadcast();

  Stream<List<DiscoveredLanRoom>> get roomsStream => _ctrl.stream;
  List<DiscoveredLanRoom> get rooms => _rooms.values.toList();

  Future<void> start() async {
    await AndroidWifiHelper.acquireMulticastLock();
    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        kLanDiscoveryPort,
        reuseAddress: true,
        reusePort: false,
      );
      _socket!.broadcastEnabled = true;
      _socket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = _socket!.receive();
        if (dg == null) return;
        try {
          final data = jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
          if (data['type'] != 'aor_lan_beacon') return;
          final hostIp = (data['ip'] as String?) ?? dg.address.address;
          final port = (data['port'] as int?) ?? kLanGamePort;
          final key = '$hostIp:$port';
          _rooms[key] = DiscoveredLanRoom(
            roomName: (data['roomName'] as String?) ?? 'Sala WiFi',
            hostName: (data['hostName'] as String?) ?? 'Anfitrión',
            hostIp: hostIp,
            port: port,
            playerCount: (data['playerCount'] as int?) ?? 1,
            maxPlayers: (data['maxPlayers'] as int?) ?? 4,
            mapPreset: MapPreset.values[
                ((data['mapPreset'] as int?) ?? 0).clamp(0, MapPreset.values.length - 1)],
            lastSeenMs: DateTime.now().millisecondsSinceEpoch,
          );
          _emit();
        } catch (_) {}
      });

      _pruneTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final before = _rooms.length;
        _rooms.removeWhere((_, r) => now - r.lastSeenMs > 4500);
        if (_rooms.length != before) _emit();
      });
    } catch (_) {
      // Fallback: user can still enter Direct IP
    }
  }

  void _emit() {
    if (!_ctrl.isClosed) {
      _ctrl.add(_rooms.values.toList());
    }
  }

  Future<void> dispose() async {
    _pruneTimer?.cancel();
    _socket?.close();
    await AndroidWifiHelper.releaseMulticastLock();
    await _ctrl.close();
  }
}

/// Embedded WebSocket host running directly on the host's Android device + UDP beacon.
class LanHostTransport implements GameSessionTransport {
  final _lobbyCtrl = StreamController<LobbyState>.broadcast();
  final _matchCtrl = StreamController<MatchConfig>.broadcast();
  final _turnCtrl = StreamController<CommandTurnPacket>.broadcast();
  final _statusCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<ChatMessage>.broadcast();
  final List<ChatMessage> _chatHistory = [];

  HttpServer? _httpServer;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;
  Timer? _turnTimer;

  final Map<int, WebSocket> _clients = {};
  final List<GameCommand> _pendingTurnCmds = [];
  int _nextPlayerId = 2;
  int _currentScheduledTick = 0;
  bool _inMatch = false;
  late LobbyState _lobby;

  LanHostTransport._();

  static Future<LanHostTransport> start({
    required String hostName,
    int colorIndex = 0,
    int port = kLanGamePort,
  }) async {
    final host = LanHostTransport._();
    final ip = await AndroidWifiHelper.getLocalIpv4();
    host._lobby = LobbyState(
      roomCode: '$ip:$port',
      roomName: 'Sala de $hostName',
      isLan: true,
      hostAddress: ip,
      mapPreset: MapPreset.goldenValley,
      fastStart: false,
      hostPlayerId: 1,
      players: [
        PlayerSlotConfig(
          playerId: 1,
          name: hostName,
          colorIndex: colorIndex,
          team: 1,
          isHost: true,
        ),
      ],
    );

    host._httpServer = await HttpServer.bind(InternetAddress.anyIPv4, port);
    host._httpServer!.listen(host._handleHttpRequest);

    await host._startUdpBeacon(ip, port);
    return host;
  }

  Future<void> _startUdpBeacon(String ip, int port) async {
    try {
      _beaconSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _beaconSocket!.broadcastEnabled = true;
      final broadcastTargets = await AndroidWifiHelper.getBroadcastAddresses();

      _beaconTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
        if (_inMatch || _beaconSocket == null) return;
        final hostSlot = _lobby.players.firstWhere(
          (p) => p.playerId == 1,
          orElse: () => _lobby.players.first,
        );
        final payload = utf8.encode(jsonEncode({
          'type': 'aor_lan_beacon',
          'roomName': _lobby.roomName,
          'hostName': hostSlot.name,
          'ip': ip,
          'port': port,
          'playerCount': _lobby.players.length,
          'maxPlayers': 4,
          'mapPreset': _lobby.mapPreset.index,
        }));
        for (final target in broadcastTargets) {
          try {
            _beaconSocket!.send(payload, target, kLanDiscoveryPort);
          } catch (_) {}
        }
      });
    } catch (_) {}
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response
        ..statusCode = HttpStatus.ok
        ..write('Age of Realms LAN Host')
        ..close();
      return;
    }

    final ws = await WebSocketTransformer.upgrade(req);
    if (_inMatch || _lobby.players.length >= 4) {
      ws.add(jsonEncode({
        'type': 'error',
        'message': _inMatch ? 'La partida ya comenzó' : 'La sala está llena',
      }));
      await ws.close();
      return;
    }

    final assignedId = _nextPlayerId++;
    _clients[assignedId] = ws;

    final usedColors = _lobby.players.map((p) => p.colorIndex).toSet();
    int freeColor = 0;
    for (int i = 0; i < kPlayerColors.length; i++) {
      if (!usedColors.contains(i)) {
        freeColor = i;
        break;
      }
    }

    final newSlot = PlayerSlotConfig(
      playerId: assignedId,
      name: 'Jugador $assignedId',
      colorIndex: freeColor,
      team: _lobby.players.length + 1,
      isHost: false,
    );
    _lobby = _lobby.copyWith(players: [..._lobby.players, newSlot]);

    ws.add(jsonEncode({
      'type': 'welcome',
      'playerId': assignedId,
      'lobby': _lobby.toJson(),
    }));
    _broadcastLobby();

    ws.listen(
      (raw) => _handleClientMessage(assignedId, raw as String),
      onDone: () => _handleClientDisconnect(assignedId),
      onError: (_) => _handleClientDisconnect(assignedId),
    );
  }

  void _handleClientMessage(int playerId, String raw) {
    try {
      final msg = jsonDecode(raw) as Map<String, dynamic>;
      final type = msg['type'] as String?;
      if (type == 'update_player') {
        _lobby = _lobby.copyWith(
          players: _lobby.players.map((p) {
            if (p.playerId != playerId) return p;
            return p.copyWith(
              name: (msg['name'] as String?) ?? p.name,
              colorIndex: (msg['colorIndex'] as int?) ?? p.colorIndex,
              team: (msg['team'] as int?) ?? p.team,
              isReady: (msg['isReady'] as bool?) ?? p.isReady,
            );
          }).toList(),
        );
        _broadcastLobby();
      } else if (type == 'cmd') {
        final cmd = GameCommand.fromJson(msg['cmd'] as Map<String, dynamic>);
        if (cmd.playerId == playerId) {
          _pendingTurnCmds.add(cmd);
        }
      } else if (type == 'chat') {
        final text = ((msg['text'] as String?) ?? '').trim();
        final teamOnly = (msg['teamOnly'] as bool?) ?? false;
        if (text.isNotEmpty) {
          _dispatchChat(playerId, text, teamOnly: teamOnly);
        }
      }
    } catch (_) {}
  }

  void _dispatchChat(int senderId, String text, {required bool teamOnly}) {
    final sender = _lobby.players.firstWhere(
      (p) => p.playerId == senderId,
      orElse: () => _lobby.players.first,
    );
    final chat = ChatMessage(
      senderId: sender.playerId,
      senderName: sender.name,
      colorIndex: sender.colorIndex,
      text: text.length > 140 ? text.substring(0, 140) : text,
      teamOnly: teamOnly,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    final payload = jsonEncode({'type': 'chat', 'msg': chat.toJson()});
    final hostSlot = _lobby.players.firstWhere(
      (p) => p.playerId == 1,
      orElse: () => _lobby.players.first,
    );
    if (!teamOnly || hostSlot.team == sender.team) {
      _chatHistory.add(chat);
      if (_chatHistory.length > 50) _chatHistory.removeAt(0);
      if (!_chatCtrl.isClosed) _chatCtrl.add(chat);
    }
    for (final entry in _clients.entries) {
      final recipient = _lobby.players
          .where((p) => p.playerId == entry.key)
          .firstOrNull;
      if (recipient == null) continue;
      if (teamOnly && recipient.team != sender.team) continue;
      try {
        entry.value.add(payload);
      } catch (_) {}
    }
  }

  void _handleClientDisconnect(int playerId) {
    _clients.remove(playerId);
    if (!_inMatch) {
      _lobby = _lobby.copyWith(
        players: _lobby.players.where((p) => p.playerId != playerId).toList(),
      );
      _broadcastLobby();
    } else {
      if (!_statusCtrl.isClosed) {
        _statusCtrl.add('Un jugador se desconectó de la partida');
      }
    }
  }

  void _broadcastJson(Map<String, dynamic> data) {
    final encoded = jsonEncode(data);
    for (final ws in _clients.values) {
      try {
        ws.add(encoded);
      } catch (_) {}
    }
  }

  void _broadcastLobby() {
    if (!_lobbyCtrl.isClosed) _lobbyCtrl.add(_lobby);
    _broadcastJson({'type': 'lobby', 'lobby': _lobby.toJson()});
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
  LobbyState get currentLobby => _lobby;
  @override
  List<ChatMessage> get chatHistory => List.unmodifiable(_chatHistory);
  @override
  int get localPlayerId => 1;
  @override
  bool get isHost => true;
  @override
  bool get isMultiplayer => true;

  @override
  Future<void> updateLocalPlayer({
    String? name,
    int? colorIndex,
    int? team,
    bool? isReady,
  }) async {
    _lobby = _lobby.copyWith(
      players: _lobby.players.map((p) {
        if (p.playerId != 1) return p;
        return p.copyWith(
          name: name,
          colorIndex: colorIndex,
          team: team,
          isReady: isReady,
        );
      }).toList(),
    );
    _broadcastLobby();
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
    _broadcastLobby();
  }

  @override
  Future<void> updateMatchSettings({
    MapPreset? mapPreset,
    bool? fastStart,
  }) async {
    _lobby = _lobby.copyWith(mapPreset: mapPreset, fastStart: fastStart);
    _broadcastLobby();
  }

  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {
    if (_lobby.players.length >= 4) return;
    const names = ['Bot Esparta', 'Bot Atenas', 'Bot Troya', 'Bot Olimpo'];
    final used = _lobby.players.map((p) => p.colorIndex).toSet();
    int color = 0;
    for (int i = 0; i < kPlayerColors.length; i++) {
      if (!used.contains(i)) {
        color = i;
        break;
      }
    }
    final id = _nextPlayerId++;
    _lobby = _lobby.copyWith(players: [
      ..._lobby.players,
      PlayerSlotConfig(
        playerId: id,
        name: names[(id - 2) % names.length],
        colorIndex: color,
        team: _lobby.players.length + 1,
        isAi: true,
        aiDifficulty: difficulty,
      ),
    ]);
    _broadcastLobby();
  }

  @override
  Future<void> removeSlot(int playerId) async {
    if (playerId == 1) return;
    final ws = _clients.remove(playerId);
    await ws?.close();
    _lobby = _lobby.copyWith(
      players: _lobby.players.where((p) => p.playerId != playerId).toList(),
    );
    _broadcastLobby();
  }

  @override
  Future<void> startMatch() async {
    if (_inMatch) return;
    _inMatch = true;
    _beaconTimer?.cancel();

    final seed = Random().nextInt(0x7FFFFFFF);
    final config = MatchConfig(
      seed: seed,
      mapPreset: _lobby.mapPreset,
      fastStart: _lobby.fastStart,
      players: _lobby.players,
      localPlayerId: 1,
      isMultiplayer: true,
    );

    _broadcastJson({'type': 'match_start', 'config': config.toJson()});
    if (!_matchCtrl.isClosed) _matchCtrl.add(config);

    // Authoritative 100ms (2 simulation ticks) command turn broadcaster
    _currentScheduledTick = 0;
    _turnTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _currentScheduledTick += 2;
      final batch = List<GameCommand>.from(_pendingTurnCmds);
      _pendingTurnCmds.clear();
      final packet = CommandTurnPacket(
        executeTick: _currentScheduledTick,
        commands: batch,
      );
      _broadcastJson({'type': 'turn', 'packet': packet.toJson()});
      if (!_turnCtrl.isClosed) _turnCtrl.add(packet);
    });
  }

  @override
  void sendCommand(GameCommand cmd) {
    _pendingTurnCmds.add(cmd);
  }

  @override
  void sendChat(String text, {bool teamOnly = false}) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    _dispatchChat(localPlayerId, cleaned, teamOnly: teamOnly);
  }

  @override
  Future<void> dispose() async {
    _beaconTimer?.cancel();
    _turnTimer?.cancel();
    _beaconSocket?.close();
    final sockets = _clients.values.toList();
    _clients.clear();
    for (final ws in sockets) {
      await ws.close();
    }
    await _httpServer?.close(force: true);
    await _lobbyCtrl.close();
    await _matchCtrl.close();
    await _turnCtrl.close();
    await _statusCtrl.close();
    await _chatCtrl.close();
  }
}

/// WebSocket client connecting to a LAN Host device over local WiFi.
class LanClientTransport implements GameSessionTransport {
  final _lobbyCtrl = StreamController<LobbyState>.broadcast();
  final _matchCtrl = StreamController<MatchConfig>.broadcast();
  final _turnCtrl = StreamController<CommandTurnPacket>.broadcast();
  final _statusCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<ChatMessage>.broadcast();
  final List<ChatMessage> _chatHistory = [];

  final WebSocket _ws;
  int _localPlayerId = 2;
  LobbyState? _lobby;

  LanClientTransport._(this._ws);

  static Future<LanClientTransport> connect({
    required String hostIp,
    int port = kLanGamePort,
    required String playerName,
    int colorIndex = 1,
  }) async {
    final uri = 'ws://$hostIp:$port/ws';
    final ws = await WebSocket.connect(uri).timeout(const Duration(seconds: 6));
    final client = LanClientTransport._(ws);

    final readyCompleter = Completer<void>();

    ws.listen(
      (raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final type = msg['type'] as String?;
        if (type == 'welcome') {
          client._localPlayerId = msg['playerId'] as int;
          client._lobby =
              LobbyState.fromJson(msg['lobby'] as Map<String, dynamic>);
          if (!client._lobbyCtrl.isClosed) client._lobbyCtrl.add(client._lobby!);
          client.updateLocalPlayer(name: playerName, colorIndex: colorIndex);
          if (!readyCompleter.isCompleted) readyCompleter.complete();
        } else if (type == 'lobby') {
          client._lobby =
              LobbyState.fromJson(msg['lobby'] as Map<String, dynamic>);
          if (!client._lobbyCtrl.isClosed) client._lobbyCtrl.add(client._lobby!);
        } else if (type == 'match_start') {
          final cfg = MatchConfig.fromJson(
            msg['config'] as Map<String, dynamic>,
            localPlayerId: client._localPlayerId,
          );
          if (!client._matchCtrl.isClosed) client._matchCtrl.add(cfg);
        } else if (type == 'turn') {
          final pkt = CommandTurnPacket.fromJson(
            msg['packet'] as Map<String, dynamic>,
          );
          if (!client._turnCtrl.isClosed) client._turnCtrl.add(pkt);
        } else if (type == 'chat') {
          final chat =
              ChatMessage.fromJson(msg['msg'] as Map<String, dynamic>);
          client._chatHistory.add(chat);
          if (client._chatHistory.length > 50) client._chatHistory.removeAt(0);
          if (!client._chatCtrl.isClosed) client._chatCtrl.add(chat);
        } else if (type == 'error') {
          final err = (msg['message'] as String?) ?? 'Error de conexión';
          if (!readyCompleter.isCompleted) {
            readyCompleter.completeError(Exception(err));
          }
          if (!client._statusCtrl.isClosed) client._statusCtrl.add(err);
        }
      },
      onDone: () {
        if (!client._statusCtrl.isClosed) {
          client._statusCtrl.add('Desconectado de la sala WiFi');
        }
      },
      onError: (_) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(Exception('No se pudo conectar al host'));
        }
      },
    );

    await readyCompleter.future.timeout(const Duration(seconds: 5));
    return client;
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
  bool get isHost => false;
  @override
  bool get isMultiplayer => true;

  @override
  Future<void> updateLocalPlayer({
    String? name,
    int? colorIndex,
    int? team,
    bool? isReady,
  }) async {
    _ws.add(jsonEncode({
      'type': 'update_player',
      'name': ?name,
      'colorIndex': ?colorIndex,
      'team': ?team,
      'isReady': ?isReady,
    }));
  }

  @override
  Future<void> updateSlot({
    required int playerId,
    int? colorIndex,
    int? team,
    AiDifficulty? aiDifficulty,
  }) async {}

  @override
  Future<void> updateMatchSettings({
    MapPreset? mapPreset,
    bool? fastStart,
  }) async {}

  @override
  Future<void> addAiBot({AiDifficulty difficulty = AiDifficulty.normal}) async {}

  @override
  Future<void> removeSlot(int playerId) async {}

  @override
  Future<void> startMatch() async {}

  @override
  void sendCommand(GameCommand cmd) {
    _ws.add(jsonEncode({'type': 'cmd', 'cmd': cmd.toJson()}));
  }

  @override
  void sendChat(String text, {bool teamOnly = false}) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    _ws.add(jsonEncode({
      'type': 'chat',
      'text': cleaned.length > 140 ? cleaned.substring(0, 140) : cleaned,
      'teamOnly': teamOnly,
    }));
  }

  @override
  Future<void> dispose() async {
    await _ws.close();
    await _lobbyCtrl.close();
    await _matchCtrl.close();
    await _turnCtrl.close();
    await _statusCtrl.close();
    await _chatCtrl.close();
  }
}

/// Unified Lobby Screen shared by Solo Skirmish, WiFi LAN, and Online Room Code modes.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../audio/sound_manager.dart';
import '../../engine/entities.dart';
import '../../engine/models.dart';
import '../../network/transport.dart';
import '../widgets/chat_widgets.dart';
import 'game_screen.dart';

class LobbyScreen extends StatefulWidget {
  final GameSessionTransport transport;

  const LobbyScreen({super.key, required this.transport});

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  LobbyState? _lobby;
  final List<ChatMessage> _chatMessages = [];
  StreamSubscription<LobbyState>? _lobbySub;
  StreamSubscription<MatchConfig>? _matchSub;
  StreamSubscription<String>? _statusSub;
  StreamSubscription<ChatMessage>? _chatSub;
  bool _navigatedToGame = false;

  @override
  void initState() {
    super.initState();
    _lobby = widget.transport.currentLobby;
    _chatMessages.addAll(widget.transport.chatHistory);
    _chatSub = widget.transport.chatStream.listen((msg) {
      if (mounted) {
        setState(() => _chatMessages.add(msg));
      }
    });
    _lobbySub = widget.transport.lobbyStream.listen((state) {
      if (mounted) setState(() => _lobby = state);
    });
    _matchSub = widget.transport.matchStartStream.listen((config) {
      if (!mounted || _navigatedToGame) return;
      _navigatedToGame = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => GameScreen(
            matchConfig: config,
            transport: widget.transport,
          ),
        ),
      );
    });
    _statusSub = widget.transport.statusStream.listen((msg) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: const Color(0xFF3E2723),
        ),
      );
    });
  }

  @override
  void dispose() {
    _lobbySub?.cancel();
    _matchSub?.cancel();
    _statusSub?.cancel();
    _chatSub?.cancel();
    if (!_navigatedToGame) {
      widget.transport.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lobby = _lobby;
    if (lobby == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF14100C),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFFFFD54F)),
        ),
      );
    }

    final isHost = widget.transport.isHost;
    final canStart = lobby.players.length >= 2 &&
        lobby.players.map((p) => p.team).toSet().length >= 2;

    return Scaffold(
      backgroundColor: const Color(0xFF14100C),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/images/menu_bg.jpg',
            fit: BoxFit.cover,
            color: const Color(0xAA0E0B08),
            colorBlendMode: BlendMode.darken,
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                children: [
                  // Header bar
                  _buildHeader(lobby),
                  const SizedBox(height: 10),
                  // Body: Left = Players, Right = Match Settings
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(flex: 6, child: _buildPlayersCard(lobby, isHost)),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 4,
                          child: _buildSettingsCard(lobby, isHost, canStart),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(LobbyState lobby) {
    final modeLabel = !widget.transport.isMultiplayer
        ? 'ESCARAMUZA LOCAL'
        : (lobby.isLan ? 'SALA WIFI LOCAL (LAN)' : 'SALA ONLINE PRIVADA');

    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFFE082)),
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xCC241B12),
            side: const BorderSide(color: Color(0xFFC8A054)),
          ),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lobby.roomName,
              style: const TextStyle(
                color: Color(0xFFFFF8E1),
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              modeLabel,
              style: const TextStyle(
                color: Color(0xFFC8A054),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ],
        ),
        const Spacer(),
        if (widget.transport.isMultiplayer)
          InkWell(
            onTap: () {
              Clipboard.setData(ClipboardData(text: lobby.roomCode));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Copiado: ${lobby.roomCode}'),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xDD2C2012),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFD54F), width: 1.6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    lobby.isLan ? Icons.wifi : Icons.vpn_key,
                    color: const Color(0xFFFFD54F),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        lobby.isLan ? 'IP DE SALA WIFI' : 'CÓDIGO DE SALA',
                        style: const TextStyle(
                          color: Color(0xFFD7C299),
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        lobby.roomCode,
                        style: const TextStyle(
                          color: Color(0xFFFFF8E1),
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.3,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.copy, color: Color(0xFFFFD54F), size: 15),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPlayersCard(LobbyState lobby, bool isHost) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xDD1C150E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC8A054), width: 1.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'JUGADORES (${lobby.players.length}/4)',
                style: const TextStyle(
                  color: Color(0xFFFFE082),
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  letterSpacing: 0.8,
                ),
              ),
              const Spacer(),
              if (isHost && lobby.players.length < 4)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3E2D1C),
                    foregroundColor: const Color(0xFFFFE082),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: const BorderSide(color: Color(0xFFC8A054)),
                  ),
                  onPressed: () {
                    SoundManager.instance.play(SoundCue.uiClick);
                    widget.transport.addAiBot();
                  },
                  icon: const Icon(Icons.smart_toy, size: 15),
                  label: const Text(
                    '+ Añadir Bot IA',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              itemCount: lobby.players.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final p = lobby.players[index];
                final isMe = p.playerId == widget.transport.localPlayerId;
                final canEdit = isMe || (isHost && p.isAi);
                final pal = kPlayerColors[p.colorIndex % kPlayerColors.length];

                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: isMe
                        ? const Color(0xFF2D2216)
                        : const Color(0xFF221A12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isMe
                          ? const Color(0xFFFFD54F)
                          : const Color(0x55C8A054),
                    ),
                  ),
                  child: Row(
                    children: [
                      // Color Banner Selector
                      InkWell(
                        onTap: canEdit
                            ? () {
                                final nextColor =
                                    (p.colorIndex + 1) % kPlayerColors.length;
                                if (isMe) {
                                  widget.transport
                                      .updateLocalPlayer(colorIndex: nextColor);
                                } else {
                                  widget.transport.updateSlot(
                                    playerId: p.playerId,
                                    colorIndex: nextColor,
                                  );
                                }
                              }
                            : null,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(pal.primaryArgb),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Color(pal.accentArgb),
                              width: 2,
                            ),
                          ),
                          child: Icon(
                            p.isAi
                                ? Icons.smart_toy
                                : (p.isHost ? Icons.star : Icons.person),
                            color: Colors.white,
                            size: 15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name + (isMe ? ' (Tú)' : ''),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFFFF8E1),
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              p.isAi
                                  ? 'IA • ${_diffName(p.aiDifficulty)}'
                                  : (p.isHost ? 'Anfitrión' : 'Jugador'),
                              style: const TextStyle(
                                color: Color(0xFFBFA882),
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // AI difficulty cycle button
                      if (isHost && p.isAi)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () {
                              final next = AiDifficulty.values[
                                  (p.aiDifficulty.index + 1) %
                                      AiDifficulty.values.length];
                              widget.transport.updateSlot(
                                playerId: p.playerId,
                                aiDifficulty: next,
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3A2C1D),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: const Color(0x88C8A054),
                                ),
                              ),
                              child: Text(
                                _diffName(p.aiDifficulty),
                                style: const TextStyle(
                                  color: Color(0xFFFFE082),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Team Selector
                      InkWell(
                        onTap: canEdit
                            ? () {
                                final nextTeam = (p.team % 4) + 1;
                                if (isMe) {
                                  widget.transport
                                      .updateLocalPlayer(team: nextTeam);
                                } else {
                                  widget.transport.updateSlot(
                                    playerId: p.playerId,
                                    team: nextTeam,
                                  );
                                }
                              }
                            : null,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2D3B2E),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF81C784)),
                          ),
                          child: Text(
                            'Eq. ${p.team}',
                            style: const TextStyle(
                              color: Color(0xFFC8E6C9),
                              fontWeight: FontWeight.w800,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ),
                      // Remove slot (host only, non-self)
                      if (isHost && !isMe) ...[
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => widget.transport.removeSlot(p.playerId),
                          child: const Icon(
                            Icons.close,
                            color: Color(0xFFE57373),
                            size: 19,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsCard(LobbyState lobby, bool isHost, bool canStart) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xDD1C150E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC8A054), width: 1.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'MAPA Y REGLAS',
            style: TextStyle(
              color: Color(0xFFFFE082),
              fontWeight: FontWeight.w800,
              fontSize: 13,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: MapPreset.values.map((preset) {
              final active = lobby.mapPreset == preset;
              return InkWell(
                onTap: isHost
                    ? () => widget.transport
                        .updateMatchSettings(mapPreset: preset)
                    : null,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? const Color(0xFF5D431E)
                        : const Color(0xFF261D14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: active
                          ? const Color(0xFFFFD54F)
                          : const Color(0x55C8A054),
                    ),
                  ),
                  child: Text(
                    mapPresetNameEs(preset),
                    style: TextStyle(
                      color: active
                          ? const Color(0xFFFFF8E1)
                          : const Color(0xFFBFA882),
                      fontWeight: FontWeight.w700,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Inicio Rápido (+recursos)',
                  style: TextStyle(
                    color: Color(0xFFE0D2B4),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Switch(
                value: lobby.fastStart,
                activeThumbColor: const Color(0xFFFFD54F),
                onChanged: isHost
                    ? (val) =>
                        widget.transport.updateMatchSettings(fastStart: val)
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: LobbyChatBox(
              messages: _chatMessages,
              onSend: (text) {
                SoundManager.instance.play(SoundCue.uiClick);
                widget.transport.sendChat(text);
              },
            ),
          ),
          const SizedBox(height: 8),
          if (!canStart)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'Se necesitan al menos 2 equipos distintos para empezar.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFFFAB91), fontSize: 11),
              ),
            ),
          if (isHost)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    canStart ? const Color(0xFFD4A037) : const Color(0xFF4A4238),
                foregroundColor: const Color(0xFF1A120B),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              onPressed: canStart
                  ? () {
                      SoundManager.instance.play(SoundCue.horn);
                      widget.transport.startMatch();
                    }
                  : null,
              icon: const Icon(Icons.play_arrow_rounded, size: 22),
              label: const Text(
                'INICIAR PARTIDA',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  letterSpacing: 1.0,
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFF282018),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x88C8A054)),
              ),
              child: const Text(
                'Esperando a que el anfitrión inicie...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFFFE082),
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _diffName(AiDifficulty d) => switch (d) {
        AiDifficulty.easy => 'Fácil',
        AiDifficulty.normal => 'Normal',
        AiDifficulty.hard => 'Difícil',
      };
}

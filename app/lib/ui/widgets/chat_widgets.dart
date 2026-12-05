/// Tactile Age of Empires-style chat UI components for Lobby and In-Game HUD.
library;

import 'package:flutter/material.dart';

import '../../engine/models.dart';
import '../../network/transport.dart';

const List<String> kQuickChatPhrases = [
  '¡Ataca!',
  '¡Necesito ayuda!',
  '¡Defiende!',
  '¡11 jaja!',
  '¡Voy por ti!',
  '¡GG!',
];

/// Click-through floating live chat messages shown briefly in the top-left of GameScreen.
class FloatingChatFeed extends StatelessWidget {
  final List<ChatMessage> messages;
  final int nowMs;

  const FloatingChatFeed({
    super.key,
    required this.messages,
    required this.nowMs,
  });

  @override
  Widget build(BuildContext context) {
    final recent = messages
        .where((m) => nowMs - m.timestampMs < 9500)
        .toList();
    final visible =
        recent.length > 4 ? recent.sublist(recent.length - 4) : recent;
    if (visible.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: visible.map((m) {
            final ageSec = (nowMs - m.timestampMs) / 1000.0;
            final opacity = ageSec > 7.5
                ? ((9.5 - ageSec) / 2.0).clamp(0.0, 1.0)
                : 1.0;
            final pal = kPlayerColors[m.colorIndex % kPlayerColors.length];
            return Opacity(
              opacity: opacity,
              child: Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xBB16110C),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: m.teamOnly
                        ? const Color(0x9981C784)
                        : const Color(0x55C8A054),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: Color(pal.primaryArgb),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: RichText(
                        text: TextSpan(
                          style: const TextStyle(fontSize: 12, height: 1.2),
                          children: [
                            if (m.teamOnly)
                              const TextSpan(
                                text: '[Equipo] ',
                                style: TextStyle(
                                  color: Color(0xFF81C784),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            TextSpan(
                              text: '${m.senderName}: ',
                              style: TextStyle(
                                color: Color(pal.accentArgb),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            TextSpan(
                              text: m.text,
                              style: const TextStyle(color: Color(0xFFFFF8E1)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

/// Interactive collapsible Chat Drawer for In-Game (with quick taunts + All/Team toggle).
class ChatDrawerOverlay extends StatefulWidget {
  final List<ChatMessage> messages;
  final void Function(String text, bool teamOnly) onSend;
  final VoidCallback onClose;

  const ChatDrawerOverlay({
    super.key,
    required this.messages,
    required this.onSend,
    required this.onClose,
  });

  @override
  State<ChatDrawerOverlay> createState() => _ChatDrawerOverlayState();
}

class _ChatDrawerOverlayState extends State<ChatDrawerOverlay> {
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  bool _teamOnly = false;

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ChatDrawerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.messages.length != oldWidget.messages.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients) {
          _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
        }
      });
    }
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text, _teamOnly);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 350,
      constraints: const BoxConstraints(maxHeight: 270),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xF0281E14), Color(0xF215100A)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC8A054), width: 1.8),
        boxShadow: const [
          BoxShadow(color: Color(0xCC000000), blurRadius: 14),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header with All/Team toggle and close button
          Row(
            children: [
              const Icon(Icons.chat_bubble_outline,
                  color: Color(0xFFFFD54F), size: 16),
              const SizedBox(width: 6),
              const Text(
                'CHAT DE PARTIDA',
                style: TextStyle(
                  color: Color(0xFFFFE082),
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                  letterSpacing: 0.7,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: () => setState(() => _teamOnly = !_teamOnly),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _teamOnly
                        ? const Color(0xFF234D2A)
                        : const Color(0xFF3E2D1C),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _teamOnly
                          ? const Color(0xFF81C784)
                          : const Color(0xFFC8A054),
                    ),
                  ),
                  child: Text(
                    _teamOnly ? 'Solo Equipo' : 'Todos',
                    style: TextStyle(
                      color: _teamOnly
                          ? const Color(0xFFC8E6C9)
                          : const Color(0xFFFFE082),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: widget.onClose,
                child: const Icon(Icons.close,
                    color: Color(0xFFD7C299), size: 19),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Message history list
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xAA0F0B07),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0x33C8A054)),
              ),
              child: widget.messages.isEmpty
                  ? const Center(
                      child: Text(
                        'Sin mensajes aún. ¡Saluda o manda una orden rápida!',
                        style: TextStyle(
                          color: Color(0xFF9E8D72),
                          fontSize: 11.5,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      itemCount: widget.messages.length,
                      itemBuilder: (_, idx) =>
                          _ChatLine(msg: widget.messages[idx]),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          // 1-tap quick AoE callouts
          SizedBox(
            height: 26,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kQuickChatPhrases.length,
              separatorBuilder: (_, _) => const SizedBox(width: 5),
              itemBuilder: (_, idx) {
                final phrase = kQuickChatPhrases[idx];
                return InkWell(
                  onTap: () => widget.onSend(phrase, _teamOnly),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3A2B1B),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0x88C8A054)),
                    ),
                    child: Text(
                      phrase,
                      style: const TextStyle(
                        color: Color(0xFFFFECB3),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          // Input row
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  maxLength: 140,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    counterText: '',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    hintText: _teamOnly
                        ? 'Mensaje al equipo...'
                        : 'Escribir a todos...',
                    hintStyle:
                        const TextStyle(color: Colors.white38, fontSize: 12),
                    filled: true,
                    fillColor: const Color(0xFF1A130D),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0x66C8A054)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFFFD54F)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: _submit,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4A037),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.send_rounded,
                    color: Color(0xFF1A120B),
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact embedded chat panel for the Unified Lobby.
class LobbyChatBox extends StatefulWidget {
  final List<ChatMessage> messages;
  final void Function(String text) onSend;

  const LobbyChatBox({
    super.key,
    required this.messages,
    required this.onSend,
  });

  @override
  State<LobbyChatBox> createState() => _LobbyChatBoxState();
}

class _LobbyChatBoxState extends State<LobbyChatBox> {
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LobbyChatBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.messages.length != oldWidget.messages.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients) {
          _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
        }
      });
    }
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'CHAT DE SALA',
          style: TextStyle(
            color: Color(0xFFFFE082),
            fontWeight: FontWeight.w800,
            fontSize: 11.5,
            letterSpacing: 0.7,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xAA120D08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0x44C8A054)),
            ),
            child: widget.messages.isEmpty
                ? const Center(
                    child: Text(
                      'Coordina equipos o mapa aquí...',
                      style: TextStyle(color: Color(0xFF9E8D72), fontSize: 11),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    itemCount: widget.messages.length,
                    itemBuilder: (_, idx) =>
                        _ChatLine(msg: widget.messages[idx]),
                  ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                maxLength: 140,
                style: const TextStyle(color: Colors.white, fontSize: 12),
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 7,
                  ),
                  hintText: 'Escribe en la sala...',
                  hintStyle:
                      const TextStyle(color: Colors.white38, fontSize: 11.5),
                  filled: true,
                  fillColor: const Color(0xFF1A130D),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0x66C8A054)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFFFFD54F)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            InkWell(
              onTap: _submit,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xFFD4A037),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.send_rounded,
                  color: Color(0xFF1A120B),
                  size: 16,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChatLine extends StatelessWidget {
  final ChatMessage msg;
  const _ChatLine({required this.msg});

  @override
  Widget build(BuildContext context) {
    final pal = kPlayerColors[msg.colorIndex % kPlayerColors.length];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 4),
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: Color(pal.primaryArgb),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(fontSize: 11.5, height: 1.25),
                children: [
                  if (msg.teamOnly)
                    const TextSpan(
                      text: '[Equipo] ',
                      style: TextStyle(
                        color: Color(0xFF81C784),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  TextSpan(
                    text: '${msg.senderName}: ',
                    style: TextStyle(
                      color: Color(pal.accentArgb),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  TextSpan(
                    text: msg.text,
                    style: const TextStyle(color: Color(0xFFFFF8E1)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

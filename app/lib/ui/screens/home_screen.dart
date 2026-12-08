/// Main Menu Screen for Age of Realms: Mythic Wars
/// Features Solo Skirmish, WiFi Local (LAN) with UDP Auto-Discovery + Direct IP,
/// and Online Private Room with shareable Room Code.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../audio/sound_manager.dart';
import '../../engine/entities.dart';
import '../../engine/models.dart';
import '../../network/lan_transport.dart';
import '../../network/offline_transport.dart';
import '../../network/online_transport.dart';
import '../../network/transport.dart';
import 'lobby_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _playerName = 'Comandante';
  String _serverUrl = OnlineSessionTransport.compileTimeDefaultUrl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    SoundManager.instance.init();
    SoundManager.instance.playMusic(MusicTrack.menu);
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _playerName = prefs.getString('player_name') ?? 'Comandante';
        _serverUrl = prefs.getString('online_server_url') ??
            OnlineSessionTransport.compileTimeDefaultUrl;
      });
    } catch (_) {}
  }

  Future<void> _savePrefs({String? name, String? serverUrl}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (name != null) await prefs.setString('player_name', name);
      if (serverUrl != null) {
        await prefs.setString('online_server_url', serverUrl);
      }
    } catch (_) {}
  }

  void _openLobby(GameSessionTransport transport) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LobbyScreen(transport: transport),
      ),
    );
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFFB71C1C),
      ),
    );
  }

  void _startSoloSkirmish() {
    SoundManager.instance.play(SoundCue.uiClick);
    final transport = OfflineSessionTransport(playerName: _playerName);
    _openLobby(transport);
  }

  Future<void> _createLanRoom() async {
    setState(() => _busy = true);
    try {
      final host = await LanHostTransport.start(hostName: _playerName);
      if (!mounted) return;
      _openLobby(host);
    } catch (e) {
      _showError('Error al crear sala WiFi: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openLanDialog() {
    SoundManager.instance.play(SoundCue.uiClick);
    showDialog<void>(
      context: context,
      builder: (_) => _LanBrowserDialog(
        playerName: _playerName,
        onCreateRoom: () {
          Navigator.of(context).pop();
          _createLanRoom();
        },
        onJoinIp: (ip, port) async {
          Navigator.of(context).pop();
          setState(() => _busy = true);
          try {
            final client = await LanClientTransport.connect(
              hostIp: ip,
              port: port,
              playerName: _playerName,
            );
            if (!mounted) return;
            _openLobby(client);
          } catch (e) {
            _showError('No se pudo unir a $ip:$port ($e)');
          } finally {
            if (mounted) setState(() => _busy = false);
          }
        },
      ),
    );
  }

  void _openOnlineDialog() {
    SoundManager.instance.play(SoundCue.uiClick);
    final codeCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: _serverUrl);

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF211810),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFC8A054), width: 1.8),
        ),
        title: const Row(
          children: [
            Icon(Icons.public, color: Color(0xFFFFD54F)),
            SizedBox(width: 8),
            Text(
              'Multijugador Online (Código)',
              style: TextStyle(
                color: Color(0xFFFFE082),
                fontWeight: FontWeight.w800,
                fontSize: 17,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: urlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Servidor Relay (wss://...)',
                    labelStyle: TextStyle(color: Color(0xFFC8A054)),
                    hintText: 'wss://tu-servidor.onrender.com',
                    hintStyle: TextStyle(color: Colors.white38),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Color(0x66C8A054)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: Color(0xFFFFD54F)),
                    ),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4A037),
                    foregroundColor: const Color(0xFF1A120B),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  onPressed: () async {
                    final url = urlCtrl.text.trim();
                    setState(() => _serverUrl = url);
                    await _savePrefs(serverUrl: url);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    await _createOnlineRoom(url);
                  },
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text(
                    'Crear Sala Online (Generar Código)',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Código de Sala (ej. AOE-742)',
                          labelStyle: TextStyle(color: Color(0xFFC8A054)),
                          enabledBorder: OutlineInputBorder(
                            borderSide: BorderSide(color: Color(0x66C8A054)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFFFD54F)),
                          ),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2E7D32),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                      ),
                      onPressed: () async {
                        final code = codeCtrl.text.trim();
                        final url = urlCtrl.text.trim();
                        if (code.isEmpty) return;
                        setState(() => _serverUrl = url);
                        await _savePrefs(serverUrl: url);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        await _joinOnlineRoom(url, code);
                      },
                      child: const Text(
                        'UNIRSE',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar',
                style: TextStyle(color: Color(0xFFD7C299))),
          ),
        ],
      ),
    );
  }

  Future<void> _createOnlineRoom(String url) async {
    setState(() => _busy = true);
    try {
      final online = await OnlineSessionTransport.createRoom(
        serverUrl: url,
        playerName: _playerName,
      );
      if (!mounted) return;
      _openLobby(online);
    } catch (e) {
      _showError('No se pudo conectar al servidor Online ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinOnlineRoom(String url, String code) async {
    setState(() => _busy = true);
    try {
      final online = await OnlineSessionTransport.joinRoom(
        serverUrl: url,
        roomCode: code,
        playerName: _playerName,
      );
      if (!mounted) return;
      _openLobby(online);
    } catch (e) {
      _showError('No se pudo unir a la sala $code ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _editProfileDialog() {
    final nameCtrl = TextEditingController(text: _playerName);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF211810),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFC8A054)),
        ),
        title: const Text(
          'Nombre de Comandante',
          style: TextStyle(color: Color(0xFFFFE082)),
        ),
        content: TextField(
          controller: nameCtrl,
          maxLength: 18,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Tu nombre en partida',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD4A037),
              foregroundColor: const Color(0xFF1A120B),
            ),
            onPressed: () {
              final cleaned = nameCtrl.text.trim();
              if (cleaned.isNotEmpty) {
                setState(() => _playerName = cleaned);
                _savePrefs(name: cleaned);
              }
              Navigator.pop(ctx);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14100C),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Painterly Mediterranean Golden-Hour Key Art
          Image.asset(
            'assets/images/menu_bg.jpg',
            fit: BoxFit.cover,
          ),
          // Warm cinematic gradient vignette for high-contrast legible buttons
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x99120D08),
                  Color(0x55120D08),
                  Color(0xE0140E08),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              child: Column(
                children: [
                  // Top Profile & Audio Row
                  Row(
                    children: [
                      InkWell(
                        onTap: _editProfileDialog,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCC211810),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFC8A054)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.person,
                                  color: Color(0xFFFFD54F), size: 16),
                              const SizedBox(width: 6),
                              Text(
                                _playerName,
                                style: const TextStyle(
                                  color: Color(0xFFFFF8E1),
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.edit,
                                  color: Color(0xFFD7C299), size: 13),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () async {
                          await SoundManager.instance.toggleMusic();
                          if (mounted) setState(() {});
                        },
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xCC211810),
                          side: const BorderSide(color: Color(0x99C8A054)),
                        ),
                        icon: Icon(
                          SoundManager.instance.musicEnabled
                              ? Icons.music_note
                              : Icons.music_off,
                          color: const Color(0xFFFFE082),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: () async {
                          await SoundManager.instance.toggleAllAudio();
                          if (mounted) setState(() {});
                        },
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xCC211810),
                          side: const BorderSide(color: Color(0x99C8A054)),
                        ),
                        icon: Icon(
                          SoundManager.instance.enabled
                              ? Icons.volume_up
                              : Icons.volume_off,
                          color: const Color(0xFFFFE082),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  // Epic Emblem & Game Title
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset(
                          'assets/images/app_icon.jpg',
                          width: 58,
                          height: 58,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'AGE OF REALMS',
                            style: TextStyle(
                              color: Color(0xFFFFE082),
                              fontSize: 32,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3.0,
                              shadows: [
                                Shadow(
                                  color: Colors.black,
                                  blurRadius: 12,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            'GUERRAS MÍTICAS  •  RTS MULTIJUGADOR MÓVIL',
                            style: TextStyle(
                              color: Color(0xFFF5EFE0),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2.0,
                              shadows: [
                                Shadow(color: Colors.black, blurRadius: 8),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Spacer(),
                  // 3 Main Mode Cards (Landscape row!)
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(18),
                      child: CircularProgressIndicator(color: Color(0xFFFFD54F)),
                    )
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(
                          child: _MenuModeCard(
                            icon: Icons.military_tech,
                            title: 'ESCARAMUZA SOLO',
                            subtitle: 'Juega al instante contra Bots IA',
                            accent: const Color(0xFFFFD54F),
                            onTap: _startSoloSkirmish,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MenuModeCard(
                            icon: Icons.wifi,
                            title: 'WIFI LOCAL (LAN)',
                            subtitle: 'Auto-detección UDP sin Internet',
                            accent: const Color(0xFF69F0AE),
                            onTap: _openLanDialog,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _MenuModeCard(
                            icon: Icons.public,
                            title: 'ONLINE (CÓDIGO)',
                            subtitle: 'Sala privada AOE-123 por 4G/WiFi',
                            accent: const Color(0xFF64B5F6),
                            onTap: _openOnlineDialog,
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuModeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  const _MenuModeCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xE62E2215), Color(0xF017110B)],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent.withValues(alpha: 0.85), width: 1.8),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                shape: BoxShape.circle,
                border: Border.all(color: accent.withValues(alpha: 0.7)),
              ),
              child: Icon(icon, color: accent, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Color(0xFFFFF8E1),
                      fontWeight: FontWeight.w900,
                      fontSize: 13.5,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFFD7C8AA),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanBrowserDialog extends StatefulWidget {
  final String playerName;
  final VoidCallback onCreateRoom;
  final void Function(String ip, int port) onJoinIp;

  const _LanBrowserDialog({
    required this.playerName,
    required this.onCreateRoom,
    required this.onJoinIp,
  });

  @override
  State<_LanBrowserDialog> createState() => _LanBrowserDialogState();
}

class _LanBrowserDialogState extends State<_LanBrowserDialog> {
  final LanDiscoveryService _discovery = LanDiscoveryService();
  final TextEditingController _ipCtrl = TextEditingController();
  List<DiscoveredLanRoom> _rooms = [];
  StreamSubscription<List<DiscoveredLanRoom>>? _sub;

  @override
  void initState() {
    super.initState();
    _discovery.start();
    _sub = _discovery.roomsStream.listen((rooms) {
      if (mounted) setState(() => _rooms = rooms);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _discovery.dispose();
    _ipCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF211810),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFF69F0AE), width: 1.8),
      ),
      title: const Row(
        children: [
          Icon(Icons.wifi, color: Color(0xFF69F0AE)),
          SizedBox(width: 8),
          Text(
            'WiFi Local (LAN)',
            style: TextStyle(
              color: Color(0xFFFFE082),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFD4A037),
                  foregroundColor: const Color(0xFF1A120B),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
                onPressed: widget.onCreateRoom,
                icon: const Icon(Icons.wifi_tethering),
                label: const Text(
                  'Crear Sala WiFi (Anfitrión)',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(height: 12),
              const Row(
                children: [
                  Text(
                    'SALAS DETECTADAS EN TU WIFI:',
                    style: TextStyle(
                      color: Color(0xFFC8A054),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(width: 8),
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF69F0AE),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_rooms.isEmpty)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18110B),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Buscando partidas en la red WiFi local (UDP)...\nAsegúrate de estar en el mismo WiFi o Hotspot.',
                    style: TextStyle(color: Color(0xFFBFA882), fontSize: 12),
                  ),
                )
              else
                ..._rooms.map((r) => Card(
                      color: const Color(0xFF2B2014),
                      child: ListTile(
                        dense: true,
                        leading: const Icon(Icons.castle,
                            color: Color(0xFFFFD54F)),
                        title: Text(
                          r.roomName,
                          style: const TextStyle(
                            color: Color(0xFFFFF8E1),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Text(
                          '${r.hostIp} • ${mapPresetNameEs(r.mapPreset)} • ${r.playerCount}/${r.maxPlayers}',
                          style: const TextStyle(
                            color: Color(0xFFD7C8AA),
                            fontSize: 11,
                          ),
                        ),
                        trailing: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2E7D32),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => widget.onJoinIp(r.hostIp, r.port),
                          child: const Text('UNIRSE'),
                        ),
                      ),
                    )),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ipCtrl,
                      keyboardType: TextInputType.url,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Respaldo: IP directa (ej. 192.168.1.25)',
                        labelStyle: TextStyle(color: Color(0xFFC8A054)),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0x66C8A054)),
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF3E2D1C),
                      foregroundColor: const Color(0xFFFFE082),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 14,
                      ),
                    ),
                    onPressed: () {
                      final raw = _ipCtrl.text.trim();
                      if (raw.isEmpty) return;
                      final parts = raw.split(':');
                      final ip = parts.first;
                      final port = parts.length > 1
                          ? (int.tryParse(parts[1]) ?? kLanGamePort)
                          : kLanGamePort;
                      widget.onJoinIp(ip, port);
                    },
                    child: const Text('Conectar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar', style: TextStyle(color: Color(0xFFD7C299))),
        ),
      ],
    );
  }
}

/// Full-screen landscape mobile RTS gameplay screen with 2.5D renderer,
/// fluid touch controls (pinch-zoom, 2-finger pan, long-press marquee box, smart tap orders),
/// and thumb-friendly Age of Empires / Age of Mythology HUD.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../audio/sound_manager.dart';
import '../../engine/commands.dart';
import '../../engine/entities.dart';
import '../../engine/models.dart';
import '../../engine/simulation.dart';
import '../../network/offline_transport.dart';
import '../../network/transport.dart';
import '../../renderer/game_textures.dart';
import '../../renderer/iso_camera.dart';
import '../../renderer/iso_world_painter.dart';
import '../widgets/chat_widgets.dart';
import '../widgets/minimap_widget.dart';

class GameScreen extends StatefulWidget {
  final MatchConfig matchConfig;
  final GameSessionTransport transport;

  const GameScreen({
    super.key,
    required this.matchConfig,
    required this.transport,
  });

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen>
    with SingleTickerProviderStateMixin {
  late final RtsSimulation _sim;
  final IsoCamera _camera = IsoCamera();
  late final Ticker _ticker;

  // Selection & command mode
  final Set<int> _selectedUnitIds = {};
  int? _selectedBuildingId;
  bool _attackMoveArmed = false;
  BuildingType? _placementMode;
  (int, int)? _placementTile;

  // Gesture state
  Size _viewportSize = const Size(800, 400);
  Offset? _lastHoverPos;
  final FocusNode _keyboardFocus = FocusNode();
  double _animClock = 0.0;
  Duration _lastFrameTime = Duration.zero;
  double _simAccumulator = 0.0;
  double _hudAccumulator = 0.0;
  final ValueNotifier<int> _repaintTick = ValueNotifier<int>(0);
  late final IsoWorldPainter _worldPainter;

  // Multi-touch pan / zoom / smooth 360° orbit + marquee box
  int _activePointers = 0;
  double _scaleStartZoom = 1.0;
  double _scaleStartYaw = 0.0;
  int _orbitSpinDir = 0; // -1 left, +1 right while holding button or Q/E
  Offset? _lastFocalPoint;
  double? _lastRightDragX;
  bool _isBoxSelecting = false;
  Offset? _boxStart;
  Rect? _selectionBox;
  int _lastTapUnitId = -1;
  int _lastTapMs = 0;
  int _idleVillCycleIndex = 0;

  // Multiplayer lockstep turn queue
  final SplayTreeMap<int, List<GameCommand>> _turnBuffer = SplayTreeMap();
  int _highestAuthorizedTick = 0;
  StreamSubscription<CommandTurnPacket>? _turnSub;
  StreamSubscription<String>? _statusSub;
  StreamSubscription<ChatMessage>? _chatSub;
  final List<ChatMessage> _chatMessages = [];
  bool _chatOpen = false;
  int _unreadChatCount = 0;
  String? _toastMessage;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    SoundManager.instance.init();
    GameTextures.instance.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
    _sim = RtsSimulation.create(widget.matchConfig);
    _worldPainter = IsoWorldPainter(
      sim: _sim,
      camera: _camera,
      selectedUnitIds: _selectedUnitIds,
      getSelectedBuildingId: () => _selectedBuildingId,
      getSelectionBox: () => _selectionBox,
      getPlacementMode: () => _placementMode,
      getPlacementTile: () => _placementTile,
      getAnimClock: () => _animClock,
      repaint: _repaintTick,
    );

    // Center camera on local player's Town Center
    final myTc = _sim.buildings
        .where((b) =>
            b.playerId == widget.matchConfig.localPlayerId &&
            b.type == BuildingType.townCenter)
        .firstOrNull;
    if (myTc != null) {
      _camera.centerOnWorld(myTc.centerX, myTc.centerY);
    }

    SoundManager.instance.play(SoundCue.horn);
    SoundManager.instance.playMusic(MusicTrack.battle);

    _chatMessages.addAll(widget.transport.chatHistory);
    _chatSub = widget.transport.chatStream.listen((msg) {
      if (!mounted) return;
      setState(() {
        _chatMessages.add(msg);
        if (_chatMessages.length > 50) _chatMessages.removeAt(0);
        if (!_chatOpen && msg.senderId != widget.matchConfig.localPlayerId) {
          _unreadChatCount++;
        }
      });
      SoundManager.instance.play(SoundCue.uiClick);
    });

    if (widget.transport.isMultiplayer) {
      _turnSub = widget.transport.turnStream.listen((packet) {
        _turnBuffer[packet.executeTick] = packet.commands;
        if (packet.executeTick > _highestAuthorizedTick) {
          _highestAuthorizedTick = packet.executeTick;
        }
      });
      _statusSub = widget.transport.statusStream.listen((msg) {
        if (mounted) _showToast(msg);
      });
    }

    _ticker = createTicker(_onFrame)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaintTick.dispose();
    _keyboardFocus.dispose();
    _turnSub?.cancel();
    _statusSub?.cancel();
    _chatSub?.cancel();
    _toastTimer?.cancel();
    SoundManager.instance.playMusic(MusicTrack.menu);
    super.dispose();
  }

  void _onFrame(Duration elapsed) {
    final dt = _lastFrameTime == Duration.zero
        ? 0.016
        : ((elapsed - _lastFrameTime).inMicroseconds / 1000000.0)
            .clamp(0.0, 0.1);
    _lastFrameTime = elapsed;
    _animClock += dt;
    _simAccumulator += dt;

    // Smooth continuous 360° camera orbit (hold button / Q / E / smooth ease)
    if (_orbitSpinDir != 0) {
      _camera.setYawImmediate(_camera.yaw + _orbitSpinDir * 1.65 * dt, _viewportSize);
    } else {
      _camera.tickSmoothOrbit(dt, _viewportSize);
    }

    if (!widget.transport.isMultiplayer) {
      final offline = widget.transport as OfflineSessionTransport;
      while (_simAccumulator >= RtsSimulation.tickDuration) {
        _simAccumulator -= RtsSimulation.tickDuration;
        _sim.stepTick(offline.drainOfflineCommands());
      }
    } else {
      // Lockstep execution: advance deterministically up to authorized network tick
      int steps = 0;
      while (_simAccumulator >= RtsSimulation.tickDuration &&
          _sim.tick < _highestAuthorizedTick &&
          steps < 6) {
        _simAccumulator -= RtsSimulation.tickDuration;
        final nextTick = _sim.tick + 1;
        final cmds = _turnBuffer.remove(nextTick) ?? const <GameCommand>[];
        _sim.stepTick(cmds);
        steps++;
      }
      // Catch up if far behind authorized tick
      if (_highestAuthorizedTick - _sim.tick > 6) {
        final nextTick = _sim.tick + 1;
        final cmds = _turnBuffer.remove(nextTick) ?? const <GameCommand>[];
        _sim.stepTick(cmds);
      }
    }

    // Prune dead selections
    _selectedUnitIds.removeWhere((id) {
      final u = _sim.findUnitById(id);
      return u == null || !u.isAlive;
    });
    if (_selectedBuildingId != null) {
      final b = _sim.findBuildingById(_selectedBuildingId!);
      if (b == null || !b.isAlive) _selectedBuildingId = null;
    }

    SoundManager.instance.drainAndPlay(_sim.pendingSounds);

    // Repaint ONLY the 2.5D world canvas at full 60 FPS (zero full-Scaffold rebuilds!)
    _repaintTick.value++;

    // Sync Flutter HUD overlays cleanly at ~6 Hz (or immediately on match over)
    _hudAccumulator += dt;
    if (mounted && (_hudAccumulator >= 0.16 || _sim.isMatchOver)) {
      _hudAccumulator = 0.0;
      setState(() {});
    }
  }

  void _issueCommand(GameCommand cmd) {
    widget.transport.sendCommand(cmd);
  }

  void _showToast(String msg) {
    setState(() => _toastMessage = msg);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _toastMessage = null);
    });
  }

  (int, int) _tileForScreenPos(Offset screenPos, BuildingType type) {
    final world = _camera.screenToWorld(screenPos, _viewportSize);
    final spec = kBuildingSpecs[type]!;
    return (
      (world.dx - spec.tileSize * 0.5).round(),
      (world.dy - spec.tileSize * 0.5).round(),
    );
  }

  void _enterPlacementMode(BuildingType bt) {
    final anchor = _lastHoverPos ??
        Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    setState(() {
      _placementMode = bt;
      _placementTile = _tileForScreenPos(anchor, bt);
    });
  }

  void _tryPlaceBuildingAt((int, int) tile) {
    final mode = _placementMode;
    if (mode == null) return;
    final spec = kBuildingSpecs[mode]!;
    final localId = widget.matchConfig.localPlayerId;
    if (!_sim.map.canPlaceBuilding(tile.$1, tile.$2, spec.tileSize)) {
      _showToast('Terreno bloqueado para ${spec.nameEs}');
      return;
    }

    var builders = _selectedUnitIds
        .where((id) => _sim.findUnitById(id)?.type == UnitType.villager)
        .toList();
    if (builders.isEmpty) {
      final nearest = _findNearestOwnedVillager(tile.$1 + 0.5, tile.$2 + 0.5);
      if (nearest != null) builders = [nearest.id];
    }
    if (builders.isEmpty) {
      _showToast('Necesitas un Aldeano para construir');
      return;
    }

    final canAfford = _sim.localPlayer.resources.canAfford(spec.cost);
    _issueCommand(GameCommand(
      type: CommandType.build,
      playerId: localId,
      entityIds: builders,
      buildingType: mode,
      targetX: tile.$1.toDouble(),
      targetY: tile.$2.toDouble(),
    ));
    if (!canAfford) {
      _showToast(
        '${spec.nameEs} planeado: los aldeanos construirán al juntar ${spec.cost.shortLabel()}',
      );
    }

    if (mode != BuildingType.wall) {
      setState(() {
        _placementMode = null;
        _placementTile = null;
      });
    }
  }

  void _nudgeOrbitCamera(int dir) {
    SoundManager.instance.play(SoundCue.uiClick);
    setState(() {
      _camera.nudgeOrbit(dir * math.pi / 6); // smooth 30° animated 360° orbit
    });
  }

  void _resetCameraNorth() {
    SoundManager.instance.play(SoundCue.uiClick);
    setState(() => _camera.resetNorth());
  }

  // ==================== TOUCH INPUT HANDLING ====================

  void _handleTapUp(TapUpDetails details) {
    SoundManager.instance.ensureMusicPlaying();
    final pos = details.localPosition;
    final world = _camera.screenToWorld(pos, _viewportSize);
    final localId = widget.matchConfig.localPlayerId;

    // 1. Building placement mode
    if (_placementMode != null) {
      final tile = _tileForScreenPos(pos, _placementMode!);
      setState(() => _placementTile = tile);
      _tryPlaceBuildingAt(tile);
      return;
    }

    // 2. Hit-test units, buildings, and resources at tap location
    final tappedUnit = _hitTestUnit(pos);
    final tappedBuilding = tappedUnit == null ? _hitTestBuilding(pos) : null;
    final tappedResource =
        (tappedUnit == null && tappedBuilding == null) ? _hitTestResource(pos) : null;

    // If attack-move is armed and we have units selected
    if (_attackMoveArmed && _selectedUnitIds.isNotEmpty) {
      _issueCommand(GameCommand(
        type: CommandType.attackMove,
        playerId: localId,
        entityIds: _selectedUnitIds.toList(),
        targetX: world.dx,
        targetY: world.dy,
      ));
      setState(() => _attackMoveArmed = false);
      return;
    }

    // Context actions when allied units are selected
    if (_selectedUnitIds.isNotEmpty) {
      final hasVillager = _selectedUnitIds
          .any((id) => _sim.findUnitById(id)?.type == UnitType.villager);

      if (tappedUnit != null && _sim.areEnemies(localId, tappedUnit.playerId)) {
        _issueCommand(GameCommand(
          type: CommandType.attackUnit,
          playerId: localId,
          entityIds: _selectedUnitIds.toList(),
          targetId: tappedUnit.id,
        ));
        return;
      }

      if (tappedBuilding != null &&
          _sim.areEnemies(localId, tappedBuilding.playerId)) {
        _issueCommand(GameCommand(
          type: CommandType.attackBuilding,
          playerId: localId,
          entityIds: _selectedUnitIds.toList(),
          targetId: tappedBuilding.id,
        ));
        return;
      }

      if (hasVillager && tappedResource != null) {
        final vIds = _selectedUnitIds
            .where((id) => _sim.findUnitById(id)?.type == UnitType.villager)
            .toList();
        _issueCommand(GameCommand(
          type: CommandType.gather,
          playerId: localId,
          entityIds: vIds,
          targetId: tappedResource.id,
        ));
        return;
      }

      if (hasVillager &&
          tappedBuilding != null &&
          tappedBuilding.playerId == localId &&
          (!tappedBuilding.isComplete || tappedBuilding.hp < tappedBuilding.maxHp)) {
        final vIds = _selectedUnitIds
            .where((id) => _sim.findUnitById(id)?.type == UnitType.villager)
            .toList();
        _issueCommand(GameCommand(
          type: CommandType.repair,
          playerId: localId,
          entityIds: vIds,
          targetId: tappedBuilding.id,
        ));
        return;
      }
    }

    // Select own unit (double-tap selects all units of same type on screen!)
    if (tappedUnit != null && tappedUnit.playerId == localId) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final isDoubleTap =
          tappedUnit.id == _lastTapUnitId && (now - _lastTapMs) < 380;
      _lastTapUnitId = tappedUnit.id;
      _lastTapMs = now;

      setState(() {
        _selectedBuildingId = null;
        _selectedUnitIds.clear();
        if (isDoubleTap) {
          for (final u in _sim.units) {
            if (u.playerId == localId && u.isAlive && u.type == tappedUnit.type) {
              final sp = _camera.worldToScreen(u.x, u.y, _viewportSize);
              if (sp.dx >= 0 &&
                  sp.dx <= _viewportSize.width &&
                  sp.dy >= 0 &&
                  sp.dy <= _viewportSize.height) {
                _selectedUnitIds.add(u.id);
              }
            }
          }
        } else {
          _selectedUnitIds.add(tappedUnit.id);
        }
      });
      SoundManager.instance.play(SoundCue.uiClick);
      return;
    }

    // Select own building
    if (tappedBuilding != null && tappedBuilding.playerId == localId) {
      setState(() {
        _selectedUnitIds.clear();
        _selectedBuildingId = tappedBuilding.id;
      });
      SoundManager.instance.play(SoundCue.uiClick);
      return;
    }

    // Move selected units to ground
    if (_selectedUnitIds.isNotEmpty) {
      _issueCommand(GameCommand(
        type: CommandType.move,
        playerId: localId,
        entityIds: _selectedUnitIds.toList(),
        targetX: world.dx,
        targetY: world.dy,
      ));
      return;
    }

    // Set rally point if production building selected
    if (_selectedBuildingId != null) {
      final b = _sim.findBuildingById(_selectedBuildingId!);
      if (b != null && b.spec.trainableUnits.isNotEmpty) {
        _issueCommand(GameCommand(
          type: CommandType.setRally,
          playerId: localId,
          targetId: b.id,
          targetX: world.dx,
          targetY: world.dy,
        ));
        _showToast('Punto de reunión actualizado');
      }
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_placementMode != null) return;
    setState(() {
      _isBoxSelecting = true;
      _boxStart = details.localPosition;
      _selectionBox = Rect.fromLTWH(
        details.localPosition.dx,
        details.localPosition.dy,
        2,
        2,
      );
    });
  }

  void _handleLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isBoxSelecting || _boxStart == null) return;
    setState(() {
      _selectionBox = Rect.fromPoints(_boxStart!, details.localPosition);
    });
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (!_isBoxSelecting || _selectionBox == null) return;
    final box = _selectionBox!;
    final localId = widget.matchConfig.localPlayerId;
    final matchedAll = <UnitEntity>[];

    for (final u in _sim.units) {
      if (u.playerId != localId || !u.isAlive) continue;
      final sp = _camera.worldToScreen(u.x, u.y, _viewportSize);
      if (box.contains(sp)) matchedAll.add(u);
    }

    // Prioritize military if both military and villagers are inside box
    final military =
        matchedAll.where((u) => u.type != UnitType.villager).toList();
    final chosen = military.isNotEmpty ? military : matchedAll;

    setState(() {
      _isBoxSelecting = false;
      _boxStart = null;
      _selectionBox = null;
      if (chosen.isNotEmpty) {
        _selectedBuildingId = null;
        _selectedUnitIds
          ..clear()
          ..addAll(chosen.map((u) => u.id));
        SoundManager.instance.play(SoundCue.uiClick);
      }
    });
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _scaleStartZoom = _camera.zoom;
    _scaleStartYaw = _camera.yaw;
    _lastFocalPoint = details.localFocalPoint;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (_isBoxSelecting) return;

    // Placement ghost tracks drag smoothly
    if (_placementMode != null && _activePointers == 1) {
      final world = _camera.screenToWorld(details.localFocalPoint, _viewportSize);
      final spec = kBuildingSpecs[_placementMode!]!;
      setState(() {
        _placementTile = (
          (world.dx - spec.tileSize * 0.5).round(),
          (world.dy - spec.tileSize * 0.5).round(),
        );
      });
      return;
    }

    if (details.pointerCount >= 2) {
      // Pinch-to-zoom + 2-finger smooth continuous 360° twist orbit + 2-finger pan!
      if (details.rotation.abs() > 0.06) {
        _camera.setYawImmediate(_scaleStartYaw + details.rotation, _viewportSize);
      }
      final targetZoom = _scaleStartZoom * details.scale;
      _camera.zoomAround(targetZoom, details.localFocalPoint, _viewportSize);
      if (_lastFocalPoint != null) {
        _camera.panByScreenDelta(details.localFocalPoint - _lastFocalPoint!);
      }
      _lastFocalPoint = details.localFocalPoint;
      setState(() {});
    } else if (_lastFocalPoint != null) {
      // Smooth single-finger camera pan when not box selecting
      _camera.panByScreenDelta(details.localFocalPoint - _lastFocalPoint!);
      _lastFocalPoint = details.localFocalPoint;
      setState(() {});
    }
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    _lastFocalPoint = null;
  }

  UnitEntity? _hitTestUnit(Offset screenPos) {
    UnitEntity? best;
    double bestDist = 28.0 * _camera.zoom.clamp(0.8, 1.4);
    for (final u in _sim.units) {
      if (!u.isAlive) continue;
      final isAlly = !_sim.areEnemies(widget.matchConfig.localPlayerId, u.playerId);
      if (!isAlly && !_sim.isVisibleToTeam(_sim.localTeam, u.x, u.y)) continue;
      final sp = _camera.worldToScreen(u.x, u.y, _viewportSize);
      final d = (Offset(sp.dx, sp.dy - 12 * _camera.zoom) - screenPos).distance;
      if (d < bestDist) {
        bestDist = d;
        best = u;
      }
    }
    return best;
  }

  BuildingEntity? _hitTestBuilding(Offset screenPos) {
    final w = _camera.screenToWorld(screenPos, _viewportSize);
    for (final b in _sim.buildings) {
      if (!b.isAlive) continue;
      final isAlly = !_sim.areEnemies(widget.matchConfig.localPlayerId, b.playerId);
      if (!isAlly && _sim.fogStateAt(_sim.localTeam, b.tileX, b.tileY) == 0) {
        continue;
      }
      if (w.dx >= b.tileX - 0.3 &&
          w.dx <= b.tileX + b.tileSize + 0.3 &&
          w.dy >= b.tileY - 0.3 &&
          w.dy <= b.tileY + b.tileSize + 0.3) {
        return b;
      }
    }
    return null;
  }

  ResourceNode? _hitTestResource(Offset screenPos) {
    ResourceNode? best;
    double bestDist = 30.0 * _camera.zoom.clamp(0.8, 1.4);
    for (final r in _sim.resources) {
      if (r.isDepleted) continue;
      if (_sim.fogStateAt(_sim.localTeam, r.tileX, r.tileY) == 0) continue;
      final sp = _camera.worldToScreen(r.x, r.y, _viewportSize);
      final d = (Offset(sp.dx, sp.dy - 10 * _camera.zoom) - screenPos).distance;
      if (d < bestDist) {
        bestDist = d;
        best = r;
      }
    }
    return best;
  }

  UnitEntity? _findNearestOwnedVillager(double wx, double wy) {
    UnitEntity? best;
    double bestD = double.infinity;
    for (final u in _sim.units) {
      if (u.playerId != widget.matchConfig.localPlayerId ||
          !u.isAlive ||
          u.type != UnitType.villager) {
        continue;
      }
      final d = (u.x - wx) * (u.x - wx) + (u.y - wy) * (u.y - wy);
      if (d < bestD) {
        bestD = d;
        best = u;
      }
    }
    return best;
  }

  // ==================== QUICK HUD ACTIONS ====================

  void _selectMilitaryOnScreen() {
    final localId = widget.matchConfig.localPlayerId;
    final onScreen = <int>[];
    final allMil = <int>[];
    for (final u in _sim.units) {
      if (u.playerId != localId || !u.isAlive || u.type == UnitType.villager) {
        continue;
      }
      allMil.add(u.id);
      final sp = _camera.worldToScreen(u.x, u.y, _viewportSize);
      if (sp.dx >= 0 &&
          sp.dx <= _viewportSize.width &&
          sp.dy >= 0 &&
          sp.dy <= _viewportSize.height) {
        onScreen.add(u.id);
      }
    }
    final chosen = onScreen.isNotEmpty ? onScreen : allMil;
    if (chosen.isEmpty) {
      _showToast('No tienes unidades militares aún');
      return;
    }
    setState(() {
      _placementMode = null;
      _selectedBuildingId = null;
      _selectedUnitIds
        ..clear()
        ..addAll(chosen);
    });
    SoundManager.instance.play(SoundCue.uiClick);
  }

  void _selectIdleVillager() {
    final localId = widget.matchConfig.localPlayerId;
    final idle = _sim.units
        .where((u) =>
            u.playerId == localId &&
            u.isAlive &&
            u.type == UnitType.villager &&
            u.targetResourceId < 0 &&
            u.buildTargetId < 0 &&
            !u.hasMoveOrder &&
            !u.returningToDropOff)
        .toList();
    final UnitEntity? v;
    if (idle.isNotEmpty) {
      v = idle[_idleVillCycleIndex % idle.length];
      _idleVillCycleIndex = (_idleVillCycleIndex + 1) % idle.length;
    } else {
      v = _sim.units
          .where((u) =>
              u.playerId == localId &&
              u.isAlive &&
              u.type == UnitType.villager)
          .firstOrNull;
    }
    if (v == null) {
      _showToast('No quedan aldeanos');
      return;
    }
    setState(() {
      _placementMode = null;
      _selectedBuildingId = null;
      _selectedUnitIds
        ..clear()
        ..add(v!.id);
      _camera.centerOnWorld(v.x, v.y);
    });
    SoundManager.instance.play(SoundCue.uiClick);
  }

  void _focusTownCenter() {
    final tc = _sim.buildings
        .where((b) =>
            b.playerId == widget.matchConfig.localPlayerId &&
            b.isAlive &&
            b.type == BuildingType.townCenter)
        .firstOrNull;
    if (tc == null) return;
    setState(() {
      _placementMode = null;
      _selectedUnitIds.clear();
      _selectedBuildingId = tc.id;
      _camera.centerOnWorld(tc.centerX, tc.centerY);
    });
    SoundManager.instance.play(SoundCue.uiClick);
  }

  // ==================== BUILD UI ====================

  @override
  Widget build(BuildContext context) {
    final local = _sim.localPlayer;
    final popUsed = _sim.populationUsed(local.config.playerId);
    final popCap = _sim.populationCap(local.config.playerId);
    final idleVillCount = _sim.units
        .where((u) =>
            u.playerId == local.config.playerId &&
            u.isAlive &&
            u.type == UnitType.villager &&
            u.targetResourceId < 0 &&
            u.buildTargetId < 0 &&
            !u.hasMoveOrder &&
            !u.returningToDropOff)
        .length;
    final militaryCount = _sim.units
        .where((u) =>
            u.playerId == local.config.playerId &&
            u.isAlive &&
            u.type != UnitType.villager)
        .length;

    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (!_chatOpen) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.keyQ) {
              _orbitSpinDir = -1;
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.keyE) {
              _orbitSpinDir = 1;
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.keyR) {
              _resetCameraNorth();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.escape &&
                _placementMode != null) {
              setState(() {
                _placementMode = null;
                _placementTile = null;
              });
              return KeyEventResult.handled;
            }
          } else if (event is KeyUpEvent) {
            if (event.logicalKey == LogicalKeyboardKey.keyQ ||
                event.logicalKey == LogicalKeyboardKey.keyE) {
              _orbitSpinDir = 0;
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
      backgroundColor: const Color(0xFF141820),
      body: LayoutBuilder(
        builder: (context, constraints) {
          _viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Stack(
            children: [
              // 1. Fullscreen Interactive 2.5D Isometric Battlefield
              Positioned.fill(
                child: MouseRegion(
                  onHover: (event) {
                    _lastHoverPos = event.localPosition;
                    if (_placementMode != null) {
                      final nextTile =
                          _tileForScreenPos(event.localPosition, _placementMode!);
                      if (nextTile != _placementTile) {
                        setState(() => _placementTile = nextTile);
                      }
                    }
                  },
                  child: Listener(
                  onPointerDown: (e) {
                    _activePointers++;
                    if (e.buttons == kSecondaryMouseButton) {
                      _lastRightDragX = e.localPosition.dx;
                    }
                  },
                  onPointerMove: (e) {
                    if (e.buttons == kSecondaryMouseButton &&
                        _lastRightDragX != null) {
                      final dx = e.localPosition.dx - _lastRightDragX!;
                      _lastRightDragX = e.localPosition.dx;
                      setState(() {
                        _camera.setYawImmediate(
                          _camera.yaw + dx * 0.0085,
                          _viewportSize,
                        );
                      });
                    }
                  },
                  onPointerUp: (_) {
                    _activePointers = math.max(0, _activePointers - 1);
                    _lastRightDragX = null;
                  },
                  onPointerCancel: (_) {
                    _activePointers = math.max(0, _activePointers - 1);
                    _lastRightDragX = null;
                  },
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      final factor = event.scrollDelta.dy < 0 ? 1.12 : 0.89;
                      setState(() {
                        _camera.zoomAround(
                          _camera.zoom * factor,
                          event.localPosition,
                          _viewportSize,
                        );
                      });
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: _handleTapUp,
                    onLongPressStart: _handleLongPressStart,
                    onLongPressMoveUpdate: _handleLongPressMoveUpdate,
                    onLongPressEnd: _handleLongPressEnd,
                    onScaleStart: _handleScaleStart,
                    onScaleUpdate: _handleScaleUpdate,
                    onScaleEnd: _handleScaleEnd,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: _viewportSize,
                        painter: _worldPainter,
                      ),
                    ),
                  ),
                ),
                ),
              ),

              // 2. Top Resource & Status Bar
              Positioned(
                top: 6,
                left: 10,
                right: 10,
                child: _buildTopBar(local, popUsed, popCap),
              ),

              // 2a. Age-of-Mythology style Glowing Idle Villager Portrait Alert (Top-Left!)
              if (idleVillCount > 0)
                Positioned(
                  top: 48,
                  left: 12,
                  child: _IdleVillagerAlertWidget(
                    count: idleVillCount,
                    pulse: 0.5 + 0.5 * math.sin(_animClock * 4.5),
                    onTap: _selectIdleVillager,
                  ),
                ),

              // 2b. Floating live chat feed (shifts below idle alert when visible)
              if (!_chatOpen)
                Positioned(
                  top: idleVillCount > 0 ? 116 : 48,
                  left: 12,
                  child: FloatingChatFeed(
                    messages: _chatMessages,
                    nowMs: DateTime.now().millisecondsSinceEpoch,
                  ),
                ),

              // 2c. Collapsible Interactive Chat Drawer
              if (_chatOpen)
                Positioned(
                  top: 48,
                  right: 12,
                  child: ChatDrawerOverlay(
                    messages: _chatMessages,
                    onSend: (text, teamOnly) {
                      widget.transport.sendChat(text, teamOnly: teamOnly);
                    },
                    onClose: () => setState(() => _chatOpen = false),
                  ),
                ),

              // 3. Building Placement Mode Banner (with confirm button for drag-positioning)
              if (_placementMode != null)
                Positioned(
                  top: 52,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Builder(builder: (_) {
                      final spec = kBuildingSpecs[_placementMode!]!;
                      final tile = _placementTile;
                      final terrainValid = tile != null &&
                          _sim.map.canPlaceBuilding(
                            tile.$1,
                            tile.$2,
                            spec.tileSize,
                          );
                      final canAfford =
                          _sim.localPlayer.resources.canAfford(spec.cost);
                      final bannerColor = !terrainValid
                          ? const Color(0xFFFF5252)
                          : (canAfford
                              ? const Color(0xFF69F0AE)
                              : const Color(0xFFFFD54F));
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xDD1E1810),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: bannerColor,
                            width: 1.6,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.construction,
                              color: bannerColor,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              canAfford
                                  ? '${spec.nameEs}: mueve el fantasma y toca para construir'
                                  : '${spec.nameEs}: toca para planear (espera recursos)',
                              style: const TextStyle(
                                color: Color(0xFFFFF8E1),
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                            if (terrainValid) ...[
                              const SizedBox(width: 10),
                              InkWell(
                                onTap: () => _tryPlaceBuildingAt(tile),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: canAfford
                                        ? const Color(0xFF2E7D32)
                                        : const Color(0xFFD69E2E),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    canAfford ? 'Colocar' : 'Planear',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () => setState(() {
                                _placementMode = null;
                                _placementTile = null;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFC62828),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Text(
                                  'Cancelar',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                ),

              // 4. Toast notification
              if (_toastMessage != null)
                Positioned(
                  top: _placementMode != null ? 92 : 54,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xCC121212),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0x88C8A054)),
                        ),
                        child: Text(
                          _toastMessage!,
                          style: const TextStyle(
                            color: Color(0xFFFFECB3),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // 5. Left Quick-Thumb Shortcuts + Minimap
              Positioned(
                left: 10,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _QuickThumbBtn(
                          icon: Icons.shield,
                          label: 'Militares',
                          badge: militaryCount,
                          accent: const Color(0xFFE57373),
                          onTap: _selectMilitaryOnScreen,
                        ),
                        const SizedBox(width: 6),
                        _QuickThumbBtn(
                          icon: Icons.person_search,
                          label: 'Aldeano',
                          badge: idleVillCount,
                          accent: const Color(0xFFFFD54F),
                          onTap: _selectIdleVillager,
                        ),
                        const SizedBox(width: 6),
                        _QuickThumbBtn(
                          icon: Icons.account_balance,
                          label: 'Base',
                          accent: const Color(0xFF81C784),
                          onTap: _focusTownCenter,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    MinimapWidget(
                      sim: _sim,
                      camera: _camera,
                      viewportSize: _viewportSize,
                      size: 122,
                      onNavigate: (wx, wy) {
                        setState(() => _camera.centerOnWorld(wx, wy));
                      },
                    ),
                  ],
                ),
              ),

              // 6. Bottom-Right Contextual Command Panel
              Positioned(
                right: 10,
                bottom: 8,
                child: _buildContextualPanel(local, popUsed, popCap),
              ),

              // 7. Victory / Defeat Overlay
              if (_sim.isMatchOver) _buildMatchOverOverlay(),
            ],
          );
        },
      ),
    ),
    );
  }

  Widget _buildTopBar(PlayerRuntimeState local, int popUsed, int popCap) {
    final mins = (_sim.matchTimeSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_sim.matchTimeSeconds.floor() % 60).toString().padLeft(2, '0');
    final popNearCap = popUsed >= popCap;

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xEE2B2117), Color(0xEE1A140E)],
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFC8A054), width: 1.6),
            boxShadow: const [
              BoxShadow(color: Color(0x88000000), blurRadius: 6),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ResChip(
                icon: Icons.forest,
                color: const Color(0xFF81C784),
                value: local.resources.wood,
              ),
              const SizedBox(width: 12),
              _ResChip(
                icon: Icons.bakery_dining,
                color: const Color(0xFFFF8A65),
                value: local.resources.food,
              ),
              const SizedBox(width: 12),
              _ResChip(
                icon: Icons.monetization_on,
                color: const Color(0xFFFFD54F),
                value: local.resources.gold,
              ),
              const SizedBox(width: 12),
              Container(width: 1, height: 18, color: const Color(0x55C8A054)),
              const SizedBox(width: 10),
              Icon(
                Icons.groups,
                size: 16,
                color: popNearCap
                    ? const Color(0xFFFF5252)
                    : const Color(0xFF90CAF9),
              ),
              const SizedBox(width: 4),
              Text(
                '$popUsed/$popCap',
                style: TextStyle(
                  color: popNearCap
                      ? const Color(0xFFFF8A80)
                      : const Color(0xFFF5EFE0),
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
              const SizedBox(width: 10),
              Container(width: 1, height: 18, color: const Color(0x55C8A054)),
              const SizedBox(width: 8),
              // Clickable Age Emblem Pill (jumps to Town Center to advance Age!)
              InkWell(
                onTap: _focusTownCenter,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: local.age == AgeLevel.mythic
                        ? const Color(0xFF5D4010)
                        : const Color(0xFF332618),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: local.age == AgeLevel.mythic
                          ? const Color(0xFFFFD54F)
                          : const Color(0x99C8A054),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        local.age == AgeLevel.mythic
                            ? Icons.auto_awesome
                            : Icons.account_balance,
                        color: const Color(0xFFFFD54F),
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        ageNameEs(local.age),
                        style: const TextStyle(
                          color: Color(0xFFFFE082),
                          fontWeight: FontWeight.w900,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xDD1E1811),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0x99C8A054)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.transport.isMultiplayer) ...[
                const Icon(Icons.wifi, color: Color(0xFF69F0AE), size: 15),
                const SizedBox(width: 5),
              ],
              Text(
                '$mins:$secs',
                style: const TextStyle(
                  color: Color(0xFFFFECB3),
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(width: 10),
              // Smooth Continuous 360° Orbit Controls (tap = smooth 30°, hold = free spin, tap compass = North!)
              GestureDetector(
                onTap: () => _nudgeOrbitCamera(-1),
                onLongPressStart: (_) => _orbitSpinDir = -1,
                onLongPressEnd: (_) => _orbitSpinDir = 0,
                child: const Tooltip(
                  message: 'Toca o mantén para girar suave izquierda (Q)',
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(
                      Icons.rotate_left,
                      color: Color(0xFFFFE082),
                      size: 20,
                    ),
                  ),
                ),
              ),
              InkWell(
                onTap: _resetCameraNorth,
                borderRadius: BorderRadius.circular(6),
                child: Tooltip(
                  message: 'Restablecer vista al Norte (R)',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    child: Text(
                      _camera.compassLabel,
                      style: const TextStyle(
                        color: Color(0xFFFFD54F),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => _nudgeOrbitCamera(1),
                onLongPressStart: (_) => _orbitSpinDir = 1,
                onLongPressEnd: (_) => _orbitSpinDir = 0,
                child: const Tooltip(
                  message: 'Toca o mantén para girar suave derecha (E)',
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(
                      Icons.rotate_right,
                      color: Color(0xFFFFE082),
                      size: 20,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: () {
                  SoundManager.instance.play(SoundCue.uiClick);
                  setState(() {
                    _chatOpen = !_chatOpen;
                    if (_chatOpen) _unreadChatCount = 0;
                  });
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      _chatOpen ? Icons.chat_bubble : Icons.chat_bubble_outline,
                      color: _chatOpen
                          ? const Color(0xFFFFD54F)
                          : const Color(0xFFD7C299),
                      size: 19,
                    ),
                    if (_unreadChatCount > 0)
                      Positioned(
                        top: -5,
                        right: -6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE53935),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '$_unreadChatCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: () async {
                  await SoundManager.instance.toggleMusic();
                  if (mounted) setState(() {});
                },
                child: Tooltip(
                  message: 'Música de fondo',
                  child: Icon(
                    SoundManager.instance.musicEnabled
                        ? Icons.music_note
                        : Icons.music_off,
                    color: SoundManager.instance.musicEnabled
                        ? const Color(0xFFFFE082)
                        : const Color(0xFF7D705C),
                    size: 19,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: () async {
                  await SoundManager.instance.toggleAllAudio();
                  if (mounted) setState(() {});
                },
                child: Icon(
                  SoundManager.instance.enabled
                      ? Icons.volume_up
                      : Icons.volume_off,
                  color: const Color(0xFFD7C299),
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: _showPauseDialog,
                child: const Icon(
                  Icons.menu,
                  color: Color(0xFFFFD54F),
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildContextualPanel(
    PlayerRuntimeState local,
    int popUsed,
    int popCap,
  ) {
    final localId = local.config.playerId;

    // Case A: Building selected
    if (_selectedBuildingId != null) {
      final b = _sim.findBuildingById(_selectedBuildingId!);
      if (b != null && b.playerId == localId) {
        return _buildBuildingPanel(b, local, popUsed, popCap);
      }
    }

    // Case B: Units selected
    if (_selectedUnitIds.isNotEmpty) {
      final selectedUnits = _selectedUnitIds
          .map(_sim.findUnitById)
          .whereType<UnitEntity>()
          .toList();
      final hasVillager = selectedUnits.any((u) => u.type == UnitType.villager);
      if (hasVillager) {
        return _buildVillagerPanel(selectedUnits.length, local);
      }
      return _buildMilitaryPanel(selectedUnits);
    }

    // Case C: Nothing selected — compact helpful hint pill
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xCC1E1811),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x88C8A054)),
      ),
      child: const Text(
        'Toca un Aldeano para construir • Mantén y arrastra para seleccionar grupo',
        style: TextStyle(
          color: Color(0xFFE0D2B4),
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildVillagerPanel(int count, PlayerRuntimeState local) {
    const buildOrder = [
      BuildingType.house,
      BuildingType.barracks,
      BuildingType.archeryRange,
      BuildingType.blacksmith,
      BuildingType.tower,
      BuildingType.wall,
      BuildingType.townCenter,
    ];

    return _HudFrame(
      title: 'Aldeano${count > 1 ? 's ($count)' : ''} — Construir',
      trailing: _SmallActionChip(
        icon: Icons.stop_circle_outlined,
        label: 'Parar',
        onTap: () => _issueCommand(GameCommand(
          type: CommandType.stop,
          playerId: local.config.playerId,
          entityIds: _selectedUnitIds.toList(),
        )),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: buildOrder.map((bt) {
          final spec = kBuildingSpecs[bt]!;
          final canAfford = local.resources.canAfford(spec.cost);
          final isActive = _placementMode == bt;
          return _CommandButton(
            icon: _buildingIcon(bt),
            title: spec.nameEs.replaceAll('Centro Urbano', 'Centro'),
            subtitle:
                canAfford ? spec.cost.shortLabel() : '⏳ ${spec.cost.shortLabel()}',
            enabled: true,
            highlighted: isActive,
            onTap: () {
              SoundManager.instance.play(SoundCue.uiClick);
              if (isActive) {
                setState(() {
                  _placementMode = null;
                  _placementTile = null;
                });
              } else {
                _enterPlacementMode(bt);
              }
            },
          );
        }).toList(),
      ),
    );
  }

  Widget _buildMilitaryPanel(List<UnitEntity> selected) {
    final counts = <UnitType, int>{};
    for (final u in selected) {
      counts[u.type] = (counts[u.type] ?? 0) + 1;
    }
    final summary = counts.entries
        .map((e) => '${e.value} ${kUnitSpecs[e.key]!.nameEs}')
        .join(' • ');

    return _HudFrame(
      title: 'Ejército (${selected.length})',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            summary,
            style: const TextStyle(color: Color(0xFFEBD9B4), fontSize: 11),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CommandButton(
                icon: Icons.gps_fixed,
                title: 'Atacar-Mover',
                subtitle: _attackMoveArmed ? 'Toca mapa' : 'Ofensiva',
                enabled: true,
                highlighted: _attackMoveArmed,
                onTap: () {
                  setState(() => _attackMoveArmed = !_attackMoveArmed);
                },
              ),
              const SizedBox(width: 6),
              _CommandButton(
                icon: Icons.pan_tool,
                title: 'Detener',
                subtitle: 'Posición',
                enabled: true,
                onTap: () {
                  _issueCommand(GameCommand(
                    type: CommandType.stop,
                    playerId: widget.matchConfig.localPlayerId,
                    entityIds: _selectedUnitIds.toList(),
                  ));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBuildingPanel(
    BuildingEntity b,
    PlayerRuntimeState local,
    int popUsed,
    int popCap,
  ) {
    final statusStr = b.isComplete
        ? 'HP ${b.hp.round()}/${b.maxHp.round()}'
        : 'Construyendo ${(b.buildProgress * 100).round()}%';

    final displayName = b.type == BuildingType.tower
        ? (local.towerLevel == 2
            ? 'Fortaleza Mítica'
            : (local.towerLevel == 1 ? 'Torre Guardia' : 'Torre'))
        : b.spec.nameEs;

    return _HudFrame(
      title: '$displayName  •  $statusStr',
      trailing: b.trainQueue.isNotEmpty
          ? Text(
              'Cola: ${b.trainQueue.length}/5',
              style: const TextStyle(
                color: Color(0xFFFFD54F),
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            )
          : null,
      child: !b.isComplete
          ? const Text(
              'Asigna más aldeanos tocando esta obra para acelerar.',
              style: TextStyle(color: Color(0xFFD7C8AA), fontSize: 11.5),
            )
          : Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                // Trainable units (showing Age requirement if locked!)
                for (final ut in b.spec.trainableUnits) ...[
                  Builder(builder: (_) {
                    final spec = kUnitSpecs[ut]!;
                    final hasAge = local.hasAge(spec.requiredAge);
                    final hasPop = popUsed + spec.popCost <= popCap;
                    final canAfford = local.resources.canAfford(spec.cost);
                    final subtitle = !hasAge
                        ? 'Req. ${ageNameEs(spec.requiredAge).split(' ').first}'
                        : (hasPop ? spec.cost.shortLabel() : 'Falta Casa');
                    return _CommandButton(
                      icon: hasAge ? _unitIcon(ut) : Icons.lock_outline,
                      title: spec.nameEs,
                      subtitle: subtitle,
                      enabled: hasAge && hasPop && canAfford,
                      mythicGlow: ut == UnitType.mythic && hasAge,
                      onTap: () {
                        _issueCommand(GameCommand(
                          type: CommandType.train,
                          playerId: local.config.playerId,
                          targetId: b.id,
                          unitType: ut,
                        ));
                      },
                    );
                  }),
                ],
                // Upgrades (Age Advance in Town Center, Tower upgrades in Tower, Gear in Blacksmith)
                for (final upg in b.spec.upgrades) ...[
                  Builder(builder: (_) {
                    final spec = kUpgradeSpecs[upg]!;
                    final done = local.completedUpgrades.contains(upg);
                    // In Town Center, hide Classical once done and hide Mythic until Classical is done
                    if (upg == UpgradeType.ageClassical && done) {
                      return const SizedBox.shrink();
                    }
                    if (upg == UpgradeType.ageMythic &&
                        !local.completedUpgrades
                            .contains(UpgradeType.ageClassical)) {
                      return const SizedBox.shrink();
                    }
                    final prereqOk = spec.prerequisite == null ||
                        local.completedUpgrades.contains(spec.prerequisite);
                    final hasAge = local.hasAge(spec.requiredAge);
                    final researching = b.activeResearch?.upgradeType == upg;
                    final canAfford = local.resources.canAfford(spec.cost);
                    final isAgeBtn = upg == UpgradeType.ageClassical ||
                        upg == UpgradeType.ageMythic;

                    String sub;
                    if (done) {
                      sub = 'Mejorado';
                    } else if (researching) {
                      sub = '${(b.activeResearch!.progress * 100).round()}%';
                    } else if (!hasAge) {
                      sub = 'Req. ${ageNameEs(spec.requiredAge).split(' ').first}';
                    } else if (!prereqOk) {
                      sub = 'Req. Nivel 1';
                    } else {
                      sub = spec.cost.shortLabel();
                    }

                    return _CommandButton(
                      icon: done
                          ? Icons.check_circle
                          : (isAgeBtn
                              ? Icons.upgrade
                              : (hasAge && prereqOk
                                  ? Icons.auto_awesome
                                  : Icons.lock_outline)),
                      title: spec.nameEs,
                      subtitle: sub,
                      enabled: !done &&
                          prereqOk &&
                          hasAge &&
                          b.activeResearch == null &&
                          canAfford,
                      highlighted: researching || done,
                      mythicGlow: isAgeBtn || upg == UpgradeType.mythicKeep,
                      onTap: () {
                        _issueCommand(GameCommand(
                          type: CommandType.upgrade,
                          playerId: local.config.playerId,
                          targetId: b.id,
                          upgradeType: upg,
                        ));
                      },
                    );
                  }),
                ],
                if (b.spec.trainableUnits.isEmpty && b.spec.upgrades.isEmpty)
                  Text(
                    b.spec.shortDescEs,
                    style: const TextStyle(color: Color(0xFFD7C8AA), fontSize: 12),
                  ),
              ],
            ),
    );
  }

  Widget _buildMatchOverOverlay() {
    final won = _sim.winningTeam == _sim.localTeam;
    return Positioned.fill(
      child: Container(
        color: const Color(0xBB0D0A07),
        child: Center(
          child: Container(
            width: 380,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF332517), Color(0xFF1A120B)],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: won ? const Color(0xFFFFD54F) : const Color(0xFFE57373),
                width: 2.4,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  won ? Icons.emoji_events : Icons.shield_outlined,
                  color: won ? const Color(0xFFFFD54F) : const Color(0xFFE57373),
                  size: 52,
                ),
                const SizedBox(height: 8),
                Text(
                  won ? '¡VICTORIA GLORIOSA!' : 'DERROTA',
                  style: TextStyle(
                    color:
                        won ? const Color(0xFFFFE082) : const Color(0xFFFFAB91),
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                ..._sim.players.values.map((p) {
                  final pal =
                      kPlayerColors[p.config.colorIndex % kPlayerColors.length];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Color(pal.primaryArgb),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${p.config.name} (Eq. ${p.config.team})',
                            style: const TextStyle(
                              color: Color(0xFFF5EFE0),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${p.score} pts',
                          style: const TextStyle(
                            color: Color(0xFFFFD54F),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFC8A054),
                    foregroundColor: const Color(0xFF1A120B),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 11,
                    ),
                  ),
                  onPressed: () {
                    widget.transport.dispose();
                    Navigator.of(context).popUntil((r) => r.isFirst);
                  },
                  icon: const Icon(Icons.home),
                  label: const Text(
                    'Volver al Menú Principal',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showPauseDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF231A12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFC8A054), width: 1.5),
        ),
        title: const Text(
          'Menú de Partida',
          style: TextStyle(color: Color(0xFFFFE082), fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Controles táctiles:\n• Arrastrar / 2 dedos: mover cámara y pellizcar para zoom\n• Mantener y arrastrar: cuadro de selección múltiple\n• Doble toque en unidad: selecciona iguales en pantalla',
          style: TextStyle(color: Color(0xFFE0D2B4), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Continuar',
                style: TextStyle(color: Color(0xFF81C784))),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.transport.dispose();
              Navigator.of(context).popUntil((r) => r.isFirst);
            },
            child: const Text('Salir al Menú',
                style: TextStyle(color: Color(0xFFFF8A80))),
          ),
        ],
      ),
    );
  }

  static IconData _buildingIcon(BuildingType bt) => switch (bt) {
        BuildingType.townCenter => Icons.account_balance,
        BuildingType.house => Icons.home,
        BuildingType.barracks => Icons.security,
        BuildingType.archeryRange => Icons.architecture,
        BuildingType.blacksmith => Icons.local_fire_department,
        BuildingType.tower => Icons.fort,
        BuildingType.wall => Icons.grid_view,
      };

  static IconData _unitIcon(UnitType ut) => switch (ut) {
        UnitType.villager => Icons.engineering,
        UnitType.infantry => Icons.shield,
        UnitType.archer => Icons.gps_fixed,
        UnitType.cavalry => Icons.flash_on,
        UnitType.mythic => Icons.whatshot,
      };
}

class _ResChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final int value;

  const _ResChip({
    required this.icon,
    required this.color,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 4),
        Text(
          '$value',
          style: const TextStyle(
            color: Color(0xFFF5EFE0),
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}

class _QuickThumbBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final int? badge;
  final Color accent;
  final VoidCallback onTap;

  const _QuickThumbBtn({
    required this.icon,
    required this.label,
    this.badge,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xDD221911),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.75), width: 1.4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: accent, size: 16),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFF5EFE0),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (badge != null && badge! > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$badge',
                  style: const TextStyle(
                    color: Color(0xFF14100C),
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HudFrame extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final Widget child;

  const _HudFrame({
    required this.title,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 440),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 9),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xEE2B2015), Color(0xF017110B)],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC8A054), width: 1.8),
        boxShadow: const [
          BoxShadow(color: Color(0xAA000000), blurRadius: 10),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Color(0xFFFFE082),
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 12),
                trailing!,
              ],
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}

class _SmallActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SmallActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF423120),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0x99C8A054)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: const Color(0xFFFFCC80), size: 13),
            const SizedBox(width: 3),
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFF5EFE0),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommandButton extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final bool highlighted;
  final bool mythicGlow;
  final VoidCallback onTap;

  const _CommandButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    this.highlighted = false,
    this.mythicGlow = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = highlighted
        ? const Color(0xFF69F0AE)
        : (mythicGlow
            ? const Color(0xFFFFD54F)
            : (enabled ? const Color(0xFFC8A054) : const Color(0x44888888)));

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(9),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Container(
          width: 78,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: mythicGlow
                  ? const [Color(0xFF5D3A1A), Color(0xFF2D1B0B)]
                  : const [Color(0xFF3C2D1E), Color(0xFF21180F)],
            ),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: borderColor, width: highlighted ? 2.0 : 1.3),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: mythicGlow
                    ? const Color(0xFFFFD54F)
                    : const Color(0xFFF5EFE0),
                size: 20,
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFFFFF8E1),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFFFFD54F),
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Age-of-Mythology style glowing circular Idle Villager Portrait Alert Banner.
class _IdleVillagerAlertWidget extends StatelessWidget {
  final int count;
  final double pulse;
  final VoidCallback onTap;

  const _IdleVillagerAlertWidget({
    required this.count,
    required this.pulse,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final glowAlpha = (0.45 + 0.45 * pulse).clamp(0.0, 1.0);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(32),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Color.lerp(
                      const Color(0xFFFF8F00),
                      const Color(0xFFFFEB3B),
                      pulse,
                    )!,
                    width: 2.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF6D00).withValues(alpha: glowAlpha),
                      blurRadius: 12 + pulse * 6,
                      spreadRadius: 1.5,
                    ),
                  ],
                ),
                child: ClipOval(
                  child: Image.asset(
                    'assets/images/idle_villager.jpg',
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: const Color(0xFF3E2723),
                      child: const Icon(
                        Icons.person_search,
                        color: Color(0xFFFFD54F),
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -3,
                bottom: -2,
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFC62828),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFFFE082),
                      width: 1.6,
                    ),
                  ),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xDD1A130C),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xAAC8A054)),
              boxShadow: const [
                BoxShadow(color: Color(0x88000000), blurRadius: 6),
              ],
            ),
            child: Text(
              'ALDEANOS INACTIVOS: $count',
              style: const TextStyle(
                color: Color(0xFFFFF8E1),
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

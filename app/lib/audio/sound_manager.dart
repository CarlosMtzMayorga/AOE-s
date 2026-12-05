/// Lightweight audio SFX manager for Age of Realms with throttling and mute control.
library;

import 'package:audioplayers/audioplayers.dart';

import '../engine/entities.dart';

class SoundManager {
  static final SoundManager instance = SoundManager._();
  SoundManager._();

  bool enabled = true;
  final Map<SoundCue, int> _lastPlayedMs = {};
  final List<AudioPlayer> _pool = [];
  int _poolIndex = 0;
  bool _initialized = false;

  static const Map<SoundCue, String> _assetMap = {
    SoundCue.uiClick: 'audio/ui_click.wav',
    SoundCue.cmdOrder: 'audio/cmd_order.wav',
    SoundCue.chop: 'audio/chop.wav',
    SoundCue.mine: 'audio/mine.wav',
    SoundCue.sword: 'audio/sword.wav',
    SoundCue.arrow: 'audio/arrow.wav',
    SoundCue.buildDone: 'audio/build_done.wav',
    SoundCue.horn: 'audio/horn.wav',
    SoundCue.trainDone: 'audio/train_done.wav',
    SoundCue.victory: 'audio/victory.wav',
  };

  void init() {
    if (_initialized) return;
    _initialized = true;
    try {
      for (int i = 0; i < 6; i++) {
        final p = AudioPlayer();
        p.setReleaseMode(ReleaseMode.stop);
        _pool.add(p);
      }
    } catch (_) {
      // Safe fallback in headless tests
    }
  }

  Future<void> play(SoundCue cue) async {
    if (!enabled) return;
    if (!_initialized) init();
    if (_pool.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final minGap = switch (cue) {
      SoundCue.chop || SoundCue.mine => 280,
      SoundCue.sword || SoundCue.arrow => 130,
      _ => 80,
    };
    final prev = _lastPlayedMs[cue] ?? 0;
    if (now - prev < minGap) return;
    _lastPlayedMs[cue] = now;

    final asset = _assetMap[cue];
    if (asset == null) return;

    try {
      final player = _pool[_poolIndex % _pool.length];
      _poolIndex++;
      await player.play(AssetSource(asset), volume: 0.65);
    } catch (_) {
      // Ignore audio errors on unsupported platforms/tests
    }
  }

  void drainAndPlay(List<SoundCue> cues) {
    if (cues.isEmpty) return;
    final unique = cues.toSet();
    cues.clear();
    for (final c in unique) {
      play(c);
    }
  }
}

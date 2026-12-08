/// Audio SFX and looping Soundtrack Manager for Age of Realms.
library;

import 'package:audioplayers/audioplayers.dart';

import '../engine/entities.dart';

enum MusicTrack { none, menu, battle }

class SoundManager {
  static final SoundManager instance = SoundManager._();
  SoundManager._();

  bool enabled = true;
  bool musicEnabled = true;
  MusicTrack _currentTrack = MusicTrack.none;
  MusicTrack _desiredTrack = MusicTrack.none;

  final Map<SoundCue, int> _lastPlayedMs = {};
  final List<AudioPlayer> _pool = [];
  AudioPlayer? _musicPlayer;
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

  static const Map<MusicTrack, String> _musicMap = {
    MusicTrack.menu: 'audio/music_menu.mp3',
    MusicTrack.battle: 'audio/music_battle.mp3',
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
      _musicPlayer = AudioPlayer();
      _musicPlayer!.setReleaseMode(ReleaseMode.loop);
    } catch (_) {
      // Safe fallback in headless tests
    }
  }

  Future<void> playMusic(MusicTrack track) async {
    _desiredTrack = track;
    if (!_initialized) init();
    if (!musicEnabled || !enabled || track == MusicTrack.none) {
      await stopMusic();
      return;
    }
    if (_currentTrack == track) return;
    final asset = _musicMap[track];
    if (asset == null || _musicPlayer == null) return;

    try {
      await _musicPlayer!.stop();
      await _musicPlayer!.setReleaseMode(ReleaseMode.loop);
      await _musicPlayer!.setVolume(0.54);
      await _musicPlayer!.play(AssetSource(asset));
      _currentTrack = track;
    } catch (_) {
      // Browsers may block audio until first user click; ensureMusicPlaying() retries on gesture
      _currentTrack = MusicTrack.none;
    }
  }

  /// Retries starting desired music after first user interaction (browser autoplay policy).
  void ensureMusicPlaying() {
    if (!musicEnabled || !enabled) return;
    if (_desiredTrack != MusicTrack.none && _currentTrack != _desiredTrack) {
      playMusic(_desiredTrack);
    }
  }

  Future<void> stopMusic() async {
    _currentTrack = MusicTrack.none;
    try {
      await _musicPlayer?.stop();
    } catch (_) {}
  }

  Future<void> toggleMusic() async {
    musicEnabled = !musicEnabled;
    if (!musicEnabled) {
      await stopMusic();
    } else if (_desiredTrack != MusicTrack.none) {
      await playMusic(_desiredTrack);
    }
  }

  Future<void> toggleAllAudio() async {
    enabled = !enabled;
    if (!enabled) {
      await stopMusic();
    } else if (musicEnabled && _desiredTrack != MusicTrack.none) {
      await playMusic(_desiredTrack);
    }
  }

  Future<void> play(SoundCue cue) async {
    ensureMusicPlaying();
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
    } catch (_) {}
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

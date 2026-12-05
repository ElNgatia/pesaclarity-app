import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/app_settings_repository.dart';

/// The story's sounds, in assets/sounds (made by tool/make_sounds.py).
enum WrapSound {
  reveal('sounds/reveal.wav'),
  tick('sounds/tick.wav'),
  pop('sounds/pop.wav');

  const WrapSound(this.asset);

  final String asset;
}

/// Plays a [WrapSound]. Tests swap in one that only counts.
abstract interface class WrapSoundPlayer {
  Future<void> play(WrapSound sound);
}

/// The platforms' own players, set up as a system sound: on Android the
/// sonification stream, quiet when the phone is on silent or vibrate; on an
/// iPhone the ambient category, quiet with the silent switch, and mixed in
/// over whatever else plays rather than stopping it.
class SystemWrapSoundPlayer implements WrapSoundPlayer {
  SystemWrapSoundPlayer();

  static final _context = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceSonification,
      audioFocus: AndroidAudioFocus.none,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.ambient,
      options: const {AVAudioSessionOptions.mixWithOthers},
    ),
  );

  final _players = <WrapSound, AudioPlayer>{};

  @override
  Future<void> play(WrapSound sound) async {
    try {
      var player = _players[sound];
      if (player == null) {
        player = _players[sound] = AudioPlayer();
        await player.setAudioContext(_context);
        await player.setReleaseMode(ReleaseMode.stop);
      } else {
        await player.stop();
      }
      await player.play(AssetSource(sound.asset), volume: 0.6);
    } on Object {
      // A sound is a nicety: a phone that cannot play it stays quiet.
    }
  }

  Future<void> dispose() async {
    for (final p in _players.values) {
      await p.dispose();
    }
  }
}

final wrapSoundPlayerProvider = Provider<WrapSoundPlayer>((ref) {
  final player = SystemWrapSoundPlayer();
  ref.onDispose(player.dispose);
  return player;
});

/// Whether the story plays its sounds: off until the person turns them on
/// with the speaker, then remembered with the app's settings.
class WrapSoundOnController extends AsyncNotifier<bool> {
  static const settingsKey = 'wrapped.sound';

  @override
  Future<bool> build() async {
    final json = await ref
        .watch(mainSettingsRepositoryProvider)
        .readJson(settingsKey);
    return json?['on'] == true;
  }

  Future<void> set(bool on) async {
    state = AsyncData(on);
    await ref.read(mainSettingsRepositoryProvider).writeJson(settingsKey, {
      'on': on,
    });
  }
}

final wrapSoundOnProvider = AsyncNotifierProvider<WrapSoundOnController, bool>(
  WrapSoundOnController.new,
);

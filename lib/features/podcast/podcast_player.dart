// The podcast player: one just_audio player (just_audio_background allows one) playing an episode's chapters as a
// playlist, so the notification and lock screen show previous/next = previous/next topic (podcast.md §5c).
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'podcast_builder.dart';

class PodcastPlayer {
  PodcastPlayer() {
    // The end of the last chapter: stop there and show "Finished" (podcast-p0.md: the playlist otherwise wrapped).
    player.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) player.pause();
    });
  }

  final player = AudioPlayer();

  /// The episode loaded into the player; screens rebuild from it (the provider itself never changes).
  final current = ValueNotifier<Episode?>(null);
  Episode? get episode => current.value;

  bool isOpen(Episode e) => episode?.id == e.id && episode?.dir == e.dir;

  Future<void> open(Episode e, {int chapter = 0, bool play = true}) async {
    if (!isOpen(e)) {
      current.value = e;
      await player.setAudioSources([
        for (final (i, c) in e.chapters.indexed)
          AudioSource.file(
            c.file,
            tag: MediaItem(id: '${e.id}/$i', title: c.title, album: e.title, artist: 'Outstagram'),
          ),
      ], initialIndex: chapter);
    } else {
      await player.seek(Duration.zero, index: chapter);
    }
    if (play) await player.play();
  }

  Future<void> close() async {
    await player.stop();
    current.value = null;
  }
}

final podcastPlayerProvider = Provider<PodcastPlayer>((ref) {
  final p = PodcastPlayer();
  ref.onDispose(() {
    p.player.dispose();
    p.current.dispose();
  });
  return p;
});

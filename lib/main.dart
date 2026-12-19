import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'app/app.dart';
import 'core/config/device_tz.dart';
import 'core/l10n/tr.dart';
import 'core/platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Future.wait([DeviceTimezone.init(), loadAndroidSdkInt(), initUiLang()]);
  // Mistake Podcast player: media session, notification and lock-screen controls (docs/podcast.md 5c).
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.cyto.outstagram.podcast',
      androidNotificationChannelName: 'Podcast playback',
      androidNotificationOngoing: true,
    );
  } catch (_) {}
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const ProviderScope(child: OutstagramApp()));
}

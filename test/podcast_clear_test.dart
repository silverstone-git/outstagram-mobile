import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/podcast/podcast_builder.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  test('an account change removes every saved episode', () async {
    final docs = Directory.systemTemp.createTempSync('episodes');
    addTearDown(() => docs.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => docs.path);
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final ep = Directory('${docs.path}/podcasts/pod_1')..createSync(recursive: true);
    File('${ep.path}/ch_00.wav').writeAsBytesSync([1]);
    File('${ep.path}/manifest.json').writeAsStringSync(
      '{"id":"pod_1","title":"T","created_at":"2026-12-22T00:00:00","chapters":[{"title":"a","file":"ch_00.wav","seconds":1}]}',
    );
    expect(await EpisodeStore.list(), hasLength(1));
    await EpisodeStore.clear();
    expect(await EpisodeStore.list(), isEmpty);
  });

  test('clearing never throws when the folder is unavailable', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: 'x'));
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await EpisodeStore.clear();
  });
}

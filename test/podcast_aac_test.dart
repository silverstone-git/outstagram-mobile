import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/podcast/podcast_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('outstagram/audio');
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('aac'));
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    dir.deleteSync(recursive: true);
  });

  String wav() => (File('${dir.path}/ch_00.wav')..writeAsBytesSync(List.filled(4096, 1))).path;

  test('encoded chapter replaces the WAV', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      expect(c.method, 'toAac');
      expect((c.arguments as Map)['bitrate'], aacBitrate);
      File('${(c.arguments as Map)['out']}').writeAsBytesSync(List.filled(2048, 2));
      return (c.arguments as Map)['out'];
    });
    final w = wav();
    final kept = await compressChapter(w, channel: ch);
    expect(kept.endsWith('ch_00.m4a'), isTrue);
    expect(File(w).existsSync(), isFalse);
  });

  test('a failed encode keeps the WAV and removes any partial file', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      File('${(c.arguments as Map)['out']}').writeAsBytesSync([1, 2, 3]);
      throw PlatformException(code: 'failed');
    });
    final w = wav();
    expect(await compressChapter(w, channel: ch), w);
    expect(File(w).existsSync(), isTrue);
    expect(File('${dir.path}/ch_00.m4a').existsSync(), isFalse);
  });

  test('a tiny output counts as a failure', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      File('${(c.arguments as Map)['out']}').writeAsBytesSync([1]);
      return (c.arguments as Map)['out'];
    });
    final w = wav();
    expect(await compressChapter(w, channel: ch), w);
  });
}

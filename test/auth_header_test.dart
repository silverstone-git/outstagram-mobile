import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 2026-12-22: the l10n codemod had wrapped the Authorization header in tr('Bearer {p0}'), so Hindi, Bengali,
/// Malayalam, Tamil, Telugu and Chinese users sent a translated, non-ASCII "Bearer" and every signed-in call failed.
/// Machine strings (headers, URLs, keys) must never go through tr().
void main() {
  test('the Authorization header is never translated', () {
    final src = File('lib/core/net/api_client.dart').readAsStringSync();
    expect(src.contains("tr('Bearer"), isFalse);
    expect(src.contains(r"'Bearer ${s.accessToken}'"), isTrue);
  });

  test('no UI catalog carries a "Bearer" key', () {
    for (final f in Directory('assets/i18n').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      expect(f.readAsStringSync().contains('"Bearer {p0}"'), isFalse, reason: f.path);
    }
  });
}

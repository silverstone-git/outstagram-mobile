import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Tutor chats and saved equations kept on the phone, so the Tutor library and each chat open offline
/// (read-only: asking needs the server). Files under `<app documents>/tutor/`: `threads.json` (GET /ai/chats),
/// `favorites.json` (GET /favorites/equations) and `c_<attempt>_<question>.json` (one chat's messages).
/// The newest [keep] chats stay. Cleared on account change.
class TutorStore {
  TutorStore._();
  static final instance = TutorStore._();
  static const keep = 60;

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/tutor');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static String _safe(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<File> _file(String name) async => File('${(await _dir()).path}/$name');
  Future<File> _chat(String attemptId, String questionId) => _file('c_${_safe(attemptId)}_${_safe(questionId)}.json');

  Future<void> _put(File f, Object? v) async {
    try {
      await f.writeAsString(jsonEncode(v));
    } catch (e) {
      debugPrint('tutor store write ${f.path}: $e');
    }
  }

  Future<Object?> _get(File f) async {
    try {
      return f.existsSync() ? jsonDecode(await f.readAsString()) : null;
    } catch (e) {
      debugPrint('tutor store read ${f.path}: $e');
      return null;
    }
  }

  Future<void> putThreads(Map<String, dynamic> raw) async => _put(await _file('threads.json'), raw);
  Future<Map<String, dynamic>?> threads() async {
    final v = await _get(await _file('threads.json'));
    return v is Map ? Map<String, dynamic>.from(v) : null;
  }

  Future<void> putFavorites(List<dynamic> raw) async => _put(await _file('favorites.json'), raw);
  Future<List<dynamic>?> favorites() async {
    final v = await _get(await _file('favorites.json'));
    return v is List ? v : null;
  }

  Future<bool> hasChat(String attemptId, String questionId) async => (await _chat(attemptId, questionId)).existsSync();

  Future<void> putChat(String attemptId, String questionId, List<dynamic> raw) async {
    await _put(await _chat(attemptId, questionId), raw);
    await _trim();
  }

  Future<List<dynamic>?> chat(String attemptId, String questionId) async {
    final v = await _get(await _chat(attemptId, questionId));
    return v is List ? v : null;
  }

  Future<void> removeChat(String attemptId, String questionId) async {
    final f = await _chat(attemptId, questionId);
    if (f.existsSync()) f.deleteSync();
  }

  Future<void> _trim() async {
    final files = (await _dir()).listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('c_')).toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final f in files.skip(keep)) {
      f.deleteSync();
    }
  }

  Future<void> clear() async {
    try {
      final d = await _dir();
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (e) {
      debugPrint('tutor store clear: $e');
    }
  }
}

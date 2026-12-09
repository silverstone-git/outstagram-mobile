import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Past attempts kept on the phone, so "Your attempts" and each result (with its explanations) open offline.
///
/// Files under `<app documents>/attempts/`: `list.json` = the first page of `GET /exam-attempts` as the server sent
/// it, and `<attempt id>.json` = `GET /exam-attempts/{id}` (summary fields + `result`). The newest [keep] details stay.
class AttemptStore {
  AttemptStore._();
  static final instance = AttemptStore._();
  static const keep = 40;

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/attempts');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static String _safe(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<File> _detail(String id) async => File('${(await _dir()).path}/a_${_safe(id)}.json');

  Future<void> putList(List<dynamic> raw) async {
    try {
      await File('${(await _dir()).path}/list.json').writeAsString(jsonEncode(raw));
    } catch (e) {
      debugPrint('attempt list save: $e');
    }
  }

  Future<List<dynamic>?> list() async {
    try {
      final f = File('${(await _dir()).path}/list.json');
      return f.existsSync() ? jsonDecode(await f.readAsString()) as List : null;
    } catch (e) {
      debugPrint('attempt list read: $e');
      return null;
    }
  }

  Future<bool> has(String id) async => (await _detail(id)).existsSync();

  Future<void> putDetail(String id, Map<String, dynamic> raw) async {
    try {
      await (await _detail(id)).writeAsString(jsonEncode(raw));
      await _trim();
    } catch (e) {
      debugPrint('attempt save $id: $e');
    }
  }

  Future<Map<String, dynamic>?> detail(String id) async {
    try {
      final f = await _detail(id);
      return f.existsSync() ? Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map) : null;
    } catch (e) {
      debugPrint('attempt read $id: $e');
      return null;
    }
  }

  /// Every saved attempt detail, newest first (flashcards read their questions from these).
  Future<List<Map<String, dynamic>>> allDetails() async {
    final out = <Map<String, dynamic>>[];
    try {
      final files = (await _dir()).listSync().whereType<File>().where((f) => f.path.contains('${Platform.pathSeparator}a_')).toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      for (final f in files) {
        try {
          out.add(Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map));
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('attempt details: $e');
    }
    return out;
  }

  Future<void> remove(String id) async {
    final f = await _detail(id);
    if (f.existsSync()) f.deleteSync();
    final l = await list();
    if (l != null) await putList([for (final a in l) if ('${(a as Map)['attempt_id']}' != id) a]);
  }

  Future<void> _trim() async {
    final files = (await _dir()).listSync().whereType<File>().where((f) => f.path.contains('${Platform.pathSeparator}a_')).toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final f in files.skip(keep)) {
      f.deleteSync();
    }
  }

  /// Signed out / another account: the saved attempts belong to the previous one.
  Future<void> clear() async {
    try {
      final d = await _dir();
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (e) {
      debugPrint('attempt store clear: $e');
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/bouncer.dart';
import '../../core/ui/feedback.dart';
import '../exams/offline_library.dart' show onlineOr;
import '../i18n/languages.dart';
import '../tutor/tutor_markdown.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// NCERT chapter revision notes (server: GET /notes?group=, GET /notes/{topic_id}; written by
/// outstagram-server scripts/chapter_notes.py). Opened notes are kept on the phone; "Save all" keeps a whole subject,
/// so they read offline. Files: `<app documents>/notes/<lang>/list_<group>.json` and `n_<topic id>.json`.
class ChapterNoteInfo {
  const ChapterNoteInfo(this.topicId, this.title, this.book);
  factory ChapterNoteInfo.fromJson(Map<String, dynamic> j) =>
      ChapterNoteInfo((j['topic_id'] as num).toInt(), '${j['title'] ?? ''}', '${j['book'] ?? ''}');
  final int topicId;
  final String title, book;
}

class ChapterNote {
  const ChapterNote(this.info, this.markdown);
  factory ChapterNote.fromJson(Map<String, dynamic> j) =>
      ChapterNote(ChapterNoteInfo.fromJson(j), '${j['markdown'] ?? ''}');
  final ChapterNoteInfo info;
  final String markdown;
}

class NoteStore {
  NoteStore._();
  static final instance = NoteStore._();

  Future<Directory> _dir(String lang) async {
    final d = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/notes/${lang.replaceAll(RegExp(r'[^A-Za-z-]'), '')}',
    );
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<File> _list(String lang, String group) async => File('${(await _dir(lang)).path}/list_${_safe(group)}.json');
  Future<File> _note(String lang, int id) async => File('${(await _dir(lang)).path}/n_$id.json');

  Future<void> _put(File f, Object? v) async {
    try {
      await f.writeAsString(jsonEncode(v));
    } catch (e) {
      debugPrint('note store ${f.path}: $e');
    }
  }

  Future<Object?> _get(File f) async {
    try {
      return f.existsSync() ? jsonDecode(await f.readAsString()) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> putList(String lang, String group, List<dynamic> raw) async => _put(await _list(lang, group), raw);
  Future<List<dynamic>?> list(String lang, String group) async {
    final v = await _get(await _list(lang, group));
    return v is List ? v : null;
  }

  Future<void> putNote(String lang, int id, Map<String, dynamic> raw) async => _put(await _note(lang, id), raw);
  Future<Map<String, dynamic>?> note(String lang, int id) async {
    final v = await _get(await _note(lang, id));
    return v is Map ? Map<String, dynamic>.from(v) : null;
  }

  Future<bool> has(String lang, int id) async => (await _note(lang, id)).existsSync();
}

class NotesApi {
  NotesApi(this._api);
  final Api _api;

  Future<List<ChapterNoteInfo>> list(String group, String lang) async => [
    for (final j in await onlineOr(() async {
      final l = await _api.get<List<dynamic>>('/notes', query: {'group': group, 'lang': lang});
      await NoteStore.instance.putList(lang, group, l);
      return l;
    }, () => NoteStore.instance.list(lang, group)))
      ChapterNoteInfo.fromJson(Map<String, dynamic>.from(j as Map)),
  ];

  Future<Map<String, dynamic>> _fetch(int id, String lang) async {
    final d = await _api.get<Map<String, dynamic>>('/notes/$id', query: {'lang': lang});
    await NoteStore.instance.putNote(lang, id, d);
    return d;
  }

  Future<ChapterNote> note(int id, String lang) async =>
      ChapterNote.fromJson(await onlineOr(() => _fetch(id, lang), () => NoteStore.instance.note(lang, id)));

  /// Saves every note of a subject; [onProgress] gets (done, total). Already saved notes are skipped.
  Future<int> saveAll(String group, String lang, void Function(int done, int total) onProgress) async {
    final items = await list(group, lang);
    var done = 0;
    for (final n in items) {
      if (!await NoteStore.instance.has(lang, n.topicId)) await _fetch(n.topicId, lang);
      onProgress(++done, items.length);
    }
    return items.length;
  }
}

final notesApiProvider = Provider<NotesApi>((ref) => NotesApi(ref.watch(apiProvider)));

String _notesLang(WidgetRef ref) => ref.read(prefsProvider.notifier).langFor(LangSurface.explain);

/// `/notes/:group`: the chapters of one subject, with "Save all for offline".
class NotesListScreen extends ConsumerStatefulWidget {
  const NotesListScreen({super.key, required this.group, required this.title});
  final String group, title;

  @override
  ConsumerState<NotesListScreen> createState() => _NotesListScreenState();
}

class _NotesListScreenState extends ConsumerState<NotesListScreen> {
  late final String _lang = _notesLang(ref);
  List<ChapterNoteInfo>? _items;
  Set<int> _saved = {};
  String? _error;
  (int, int)? _progress;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await ref.read(notesApiProvider).list(widget.group, _lang);
      final saved = <int>{
        for (final n in items)
          if (await NoteStore.instance.has(_lang, n.topicId)) n.topicId,
      };
      if (mounted) {
        setState(() {
          _items = items;
          _saved = saved;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _saveAll() async {
    setState(() => _progress = (0, _items?.length ?? 0));
    try {
      await ref.read(notesApiProvider).saveAll(widget.group, _lang, (d, t) {
        if (mounted) setState(() => _progress = (d, t));
      });
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('All notes saved. They open without internet now.'))));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _progress = null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    final allSaved = items != null && items.isNotEmpty && items.every((n) => _saved.contains(n.topicId));
    final p = _progress;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('{subject} notes', {'subject': widget.title})),
        actions: [
          if (items != null && items.isNotEmpty)
            p != null
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: Text('${p.$1}/${p.$2}', style: TextStyle(color: cs.onSurfaceVariant)),
                    ),
                  )
                : IconButton(
                    key: const Key('notes-save-all'),
                    tooltip: allSaved ? tr('All notes saved for offline') : tr('Save all for offline'),
                    icon: Icon(allSaved ? Icons.download_done_rounded : Icons.download_for_offline_outlined),
                    onPressed: allSaved ? null : _saveAll,
                  ),
        ],
      ),
      body: _error != null && items == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : items == null
          ? const Bouncer()
          : items.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(tr('Notes for this subject are on their way.'), textAlign: TextAlign.center),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: items.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (_, i) {
                  final n = items[i];
                  final saved = _saved.contains(n.topicId);
                  return ListTile(
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: cs.primaryContainer,
                      child: Text('${i + 1}', style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer)),
                    ),
                    title: Text(n.title),
                    subtitle: Text(n.book, style: const TextStyle(fontSize: 12)),
                    trailing: saved
                        ? Tooltip(
                            message: tr('Saved for offline'),
                            child: Icon(Icons.download_done_rounded, size: 20, color: cs.primary),
                          )
                        : const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      await context.push('/notes/${widget.group}/${n.topicId}');
                      _load(); // opening a note saves it
                    },
                  );
                },
              ),
            ),
    );
  }
}

/// `/notes/:group/:topicId`: one chapter's notes.
class NoteScreen extends ConsumerStatefulWidget {
  const NoteScreen({super.key, required this.topicId});
  final int topicId;

  @override
  ConsumerState<NoteScreen> createState() => _NoteScreenState();
}

class _NoteScreenState extends ConsumerState<NoteScreen> {
  ChapterNote? _note;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (_error != null) setState(() => _error = null);
    ref
        .read(notesApiProvider)
        .note(widget.topicId, _notesLang(ref))
        .then(
          (n) => mounted ? setState(() => _note = n) : null,
          onError: (Object e) => mounted ? setState(() => _error = ApiException.from(e).message) : null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = _note;
    return Scaffold(
      appBar: AppBar(title: Text(n?.info.title ?? tr('Chapter notes'))),
      body: n == null
          ? Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            key: const Key('note-retry'),
                            onPressed: _load,
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(tr('Try again')),
                          ),
                        ],
                      ),
                    )
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                Text(n.info.book, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                const SizedBox(height: 8),
                TutorMarkdown(n.markdown),
              ],
            ),
    );
  }
}

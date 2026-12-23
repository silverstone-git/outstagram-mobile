import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/study_only.dart';
import '../../core/ui/feedback.dart';
import '../billing/billing_api.dart' show fmtBytes;
import 'engine/engine.dart';
import 'exam_api.dart';
import 'exam_launcher.dart';
import 'exams_home_screen.dart' show examTrackProvider, serverPresetsProvider, pyqPapersProvider, communityExamsProvider;
import 'offline_library.dart';
import 'offline_packs.dart';
import 'tracks.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// `/exams/offline`: save subjects for offline practice. Quick practice, pop quizzes and mocks fall back
/// to saved packs when there's no connection; attempts upload later.
class OfflinePacksScreen extends ConsumerStatefulWidget {
  const OfflinePacksScreen({super.key});

  @override
  ConsumerState<OfflinePacksScreen> createState() => _OfflinePacksScreenState();
}

class _OfflinePacksScreenState extends ConsumerState<OfflinePacksScreen> {
  final _progress = <String, double>{}; // subject / library key -> 0..1 while downloading

  /// Saves a school subject or a whole paper into [OfflineLibrary] (key = `kind__ref`).
  Future<void> _save(String key, Future<void> Function(void Function(double) progress) save) async {
    setState(() => _progress[key] = 0);
    try {
      await save((p) => mounted ? setState(() => _progress[key] = p) : null);
      HapticFeedback.mediumImpact();
      ref.invalidate(offlineLibraryProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _progress.remove(key));
    }
  }

  Future<void> _saveGroup(ExamTrack track, String group) => _save('group__$group', (progress) {
        final api = ref.read(examApiProvider);
        return OfflineLibrary.instance.saveGroup(group, track.subjectName(group), (n) => api.groupSample(group, n),
            onProgress: progress);
      });

  Future<void> _savePaper(String ref_, String title, Future<ExamConfig> Function() load) =>
      _save('paper__$ref_', (progress) async {
        final config = await load();
        progress(0.9);
        await OfflineLibrary.instance.savePaper(ref_, title, config);
      });

  Future<void> _removeItem(String kind, String ref_) async {
    await OfflineLibrary.instance.remove(kind, ref_);
    ref.invalidate(offlineLibraryProvider);
  }

  Future<void> _take(SavedItem item) => launchExam(context, ref, () async {
        if (item.kind == 'group') {
          final track = trackOfGroup(item.ref) ?? pgTrack;
          return ref.read(examApiProvider).groupPractice(item.ref, track.subjectName(item.ref), count: 25, minutes: 30);
        }
        final c = await OfflineLibrary.instance.paper(item.ref);
        if (c == null) throw StateError(tr('This saved exam could not be read. Save it again.'));
        return c;
      });

  Future<void> _download(String subject) async {
    setState(() => _progress[subject] = 0);
    try {
      await OfflinePacks.instance.download(
        ref.read(examApiProvider),
        subject,
        onProgress: (p) => mounted ? setState(() => _progress[subject] = p) : null,
      );
      HapticFeedback.mediumImpact();
      ref.invalidate(offlinePacksProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _progress.remove(subject));
    }
  }

  Future<void> _remove(String subject) async {
    await OfflinePacks.instance.remove(subject);
    ref.invalidate(offlinePacksProvider);
  }

  Future<void> _downloadAll(Set<String> have) async {
    for (final s in subjectGroups.keys.where((s) => !have.contains(s))) {
      if (!mounted) return;
      await _download(s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final packs = ref.watch(offlinePacksProvider);
    final saved = {for (final p in packs.value ?? const <PackInfo>[]) p.subject: p};
    final guest = ref.watch(studyOnlyProvider); // no account: nothing uploads, no exams made by other people
    final pending = guest ? 0 : ref.watch(_pendingCountProvider).value ?? 0;
    final track = ref.watch(examTrackProvider);
    final lib = {for (final i in ref.watch(offlineLibraryProvider).value ?? const <SavedItem>[]) i.key: i};
    final presets = (ref.watch(serverPresetsProvider).value ?? const <ServerPreset>[])
        .where((p) => trackOfGroup(p.group)?.id == track.id)
        .toList();
    final papers = ref.watch(pyqPapersProvider).value ?? const <PyqPaper>[];
    final community = guest
        ? const <CommunityExam>[]
        : ref.watch(communityExamsProvider).value ?? const <CommunityExam>[];
    final api = ref.read(examApiProvider);
    Widget item(String kind, String ref_, String title, String hint, Future<void> Function() save) {
      final key = '${kind}__$ref_';
      return _LibraryTile(
        title: title,
        hint: hint,
        saved: lib[key],
        progress: _progress[key],
        onSave: _progress.isNotEmpty ? null : save,
        onRemove: () => _removeItem(kind, ref_),
        onTake: lib[key] == null ? null : () => _take(lib[key]!),
      );
    }
    final listed = {
      for (final p in presets) 'paper__preset:${p.id}',
      for (final p in papers) 'paper__pyq:${p.id}',
      for (final c in community) 'paper__community:${c.id}',
      for (final g in track.subjects) 'group__$g',
    };
    final others = lib.values.where((i) => !listed.contains(i.key)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Offline packs')),
        actions: [
          if (!ref.watch(examTrackProvider).school && saved.length < subjectGroups.length)
            TextButton(
              onPressed: _progress.isNotEmpty ? null : () => _downloadAll(saved.keys.toSet()),
              child: Text(tr('Save all')),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            tr('Save subjects and whole papers to practise without a connection. Saved questions are used automatically when you\'re offline, and scheduled exams work offline too. Attempts made offline upload when you\'re back and still count for that day\'s streaks. Question images need a connection.'),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
          if (pending > 0) ...[
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_upload_outlined),
                title: Text(pending == 1 ? tr('1 attempt waiting to upload') : tr('{pending} attempts waiting to upload', {'pending': pending})),
                trailing: TextButton(
                  onPressed: () async {
                    final n = await PendingAttempts.instance.flush(ref.read(examApiProvider));
                    ref.invalidate(_pendingCountProvider);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(n > 0 ? tr('Uploaded {n}', {'n': n}) : tr('Still offline. They\'ll go up later.'))),
                      );
                    }
                  },
                  child: Text(tr('Upload')),
                ),
              ),
            ),
          ],
          if (track.school) ...[
            _Header(tr('{exam} subjects', {'exam': track.title}),
                tr('Up to {n} questions each, for subject practice and scheduled exams', {'n': groupPoolTarget})),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final g in track.subjects)
                  item('group', g, track.subjectName(g), '', () => _saveGroup(track, g)),
              ]),
            ),
          ],
          if (presets.isNotEmpty) ...[
            _Header(tr('Mock tests'), tr('The whole paper, saved as it is')),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final p in presets)
                  item('paper', 'preset:${p.id}', p.name, tr('{n} min', {'n': p.durationMinutes}),
                      () => _savePaper('preset:${p.id}', p.name, () => api.buildPreset(p))),
              ]),
            ),
          ],
          if (papers.isNotEmpty)
            _Expandable(
              title: tr('Past papers'),
              hint: tr('{n} papers', {'n': papers.length}),
              children: [
                for (final p in papers)
                  item('paper', 'pyq:${p.id}', p.title, tr('{n} questions · {m} min', {'n': p.nQuestions, 'm': p.durationMinutes}),
                      () => _savePaper('pyq:${p.id}', p.title, () => api.pyqPaper(p.id))),
              ],
            ),
          if (community.isNotEmpty)
            _Expandable(
              title: tr('Community exams'),
              hint: tr('{n} exams', {'n': community.length}),
              children: [
                for (final c in community)
                  item('paper', 'community:${c.id}', c.title, '',
                      () => _savePaper('community:${c.id}', c.title, () => api.communityExam(c.id))),
              ],
            ),
          if (others.isNotEmpty) ...[
            _Header(tr('Other saved exams'), ''),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final i in others)
                  _LibraryTile(title: i.title, hint: '', saved: i, progress: null, onSave: null,
                      onRemove: () => _removeItem(i.kind, i.ref), onTake: () => _take(i)),
              ]),
            ),
          ],
          if (!track.school) _Header(tr('PG Physics subjects'), tr('{n} questions per topic', {'n': packQuestionsPerTopic})),
          if (!track.school) Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final subject in subjectGroups.keys) ...[
                  if (subject != subjectGroups.keys.first) const Divider(height: 1),
                  _PackTile(
                    subject: subject,
                    topics: subjectGroups[subject]!.length,
                    pack: saved[subject],
                    progress: _progress[subject],
                    onDownload: () => _download(subject),
                    onRemove: () => _remove(subject),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, this.hint);
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        if (hint.isNotEmpty) Text(hint, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
      ]),
    );
  }
}

class _Expandable extends StatelessWidget {
  const _Expandable({required this.title, required this.hint, required this.children});
  final String title;
  final String hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(hint),
            shape: const Border(),
            children: children,
          ),
        ),
      );
}

/// A school subject or a whole paper: save / take / refresh / remove.
class _LibraryTile extends StatelessWidget {
  const _LibraryTile({required this.title, required this.hint, required this.saved, required this.progress,
      required this.onSave, required this.onRemove, required this.onTake});

  final String title;
  final String hint;
  final SavedItem? saved;
  final double? progress;
  final Future<void> Function()? onSave;
  final VoidCallback onRemove;
  final VoidCallback? onTake;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = saved;
    return ListTile(
      leading: Icon(s == null ? Icons.cloud_download_outlined : Icons.download_done_rounded,
          color: s == null ? cs.onSurfaceVariant : cs.primary),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: progress != null
          ? Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: progress == 0 ? null : progress))
          : s != null
              ? Text(tr('{p0} questions · {p1} · saved {p2}', {'p0': s.questions, 'p1': fmtBytes(s.bytes), 'p2': _PackTile._ago(s.savedAt)}))
              : hint.isEmpty
                  ? null
                  : Text(hint),
      onTap: s != null ? onTake : null,
      trailing: progress != null
          ? null
          : s == null
              ? IconButton(tooltip: tr('Save for offline'), icon: const Icon(Icons.download_rounded),
                  onPressed: onSave == null ? null : () => onSave!())
              : PopupMenuButton<String>(
                  onSelected: (v) => switch (v) {
                    'take' => onTake?.call(),
                    'update' => onSave?.call(),
                    _ => onRemove(),
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'take', child: Text(tr('Start'))),
                    if (onSave != null) PopupMenuItem(value: 'update', child: Text(tr('Save again'))),
                    PopupMenuItem(value: 'remove', child: Text(tr('Remove'))),
                  ],
                ),
    );
  }
}

final _pendingCountProvider = FutureProvider.autoDispose<int>((ref) => PendingAttempts.instance.count);

class _PackTile extends StatelessWidget {
  const _PackTile({
    required this.subject,
    required this.topics,
    required this.pack,
    required this.progress,
    required this.onDownload,
    required this.onRemove,
  });

  final String subject;
  final int topics;
  final PackInfo? pack;
  final double? progress;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = pack;
    return ListTile(
      leading: Icon(p == null ? Icons.cloud_download_outlined : Icons.download_done_rounded,
          color: p == null ? cs.onSurfaceVariant : cs.primary),
      title: Text(subject, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: progress != null
          ? Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: progress))
          : Text(p == null
              ? '$topics topic${topics == 1 ? '' : 's'}'
              : tr('{p0} questions · {p1} · saved {p2}', {'p0': p.questions, 'p1': fmtBytes(p.bytes), 'p2': _ago(p.savedAt)})),
      trailing: progress != null
          ? null
          : p == null
          ? IconButton(tooltip: tr('Save for offline'), icon: const Icon(Icons.download_rounded), onPressed: onDownload)
          : PopupMenuButton<String>(
              onSelected: (v) => v == 'update' ? onDownload() : onRemove(),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'update', child: Text(tr('Refresh questions'))),
                PopupMenuItem(value: 'remove', child: Text(tr('Remove'))),
              ],
            ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inDays >= 1) return '${d.inDays}d ago';
    if (d.inHours >= 1) return '${d.inHours}h ago';
    return tr('just now');
  }
}

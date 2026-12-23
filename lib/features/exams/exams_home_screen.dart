import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/offline/offline_extras.dart';
import '../../core/ui/feedback.dart';
import 'attempt_menu.dart';
import 'engine/engine.dart';
import 'equation_cards.dart';
import 'exam_api.dart';
import 'flashcards.dart';
import 'offline_packs.dart' show PendingAttempts;
import 'exam_launcher.dart';
import '../streak/streak_api.dart';
import '../streak/streak_screen.dart';
import '../streak/streak_visuals.dart';

export 'exam_launcher.dart' show compactButton;
import 'exam_session.dart';
import 'learning_path.dart';
import 'tracks.dart';
import '../account/birth_date.dart' show NoAccountCard;
import '../i18n/language_widgets.dart' show LanguageButton;
import '../i18n/languages.dart';
import '../i18n/question_texts.dart' show QuestionTextStore;
import '../account/account_api.dart' show meProvider, socialProvider;
import '../../app/theme.dart';
import '../schedule/schedule_api.dart';
import '../schedule/schedule_screen.dart' show PurpleStreakCard;
import 'package:outstagram/core/l10n/tr.dart';
import '../focus/focus_timer.dart' show focusTimerProvider, focusTitle;

/// Attempts finished offline (waiting to upload) first, then the server's first page (the saved copy offline).
/// The newest reviews are saved on the phone in the background.
final attemptsProvider = FutureProvider.autoDispose<List<AttemptSummary>>((ref) async {
  if (ref.watch(studyOnlyProvider)) return PendingAttempts.instance.summaries(); // no account: only on this phone
  final api = ref.watch(examApiProvider);
  final server = await api.attempts();
  unawaited(api.keepRecentOffline(server));
  return [...await PendingAttempts.instance.summaries(), ...server];
});
final communityExamsProvider = FutureProvider.autoDispose<List<CommunityExam>>(
  (ref) => ref.watch(examApiProvider).communityExams(),
);
final reviewStatusProvider = FutureProvider.autoDispose<ReviewStatus>(
  (ref) => ref.watch(examApiProvider).reviewStatus(),
);
final misconceptionsProvider = FutureProvider.autoDispose<MisconceptionReport>(
  (ref) => ref.watch(examApiProvider).myMisconceptions(),
);
final pyqPapersProvider = FutureProvider.autoDispose<List<PyqPaper>>((ref) => ref.watch(examApiProvider).pyqPapers());
final serverPresetsProvider = FutureProvider.autoDispose<List<ServerPreset>>(
  (ref) => ref.watch(examApiProvider).serverPresets(),
);

/// The exam the student prepares for (synced preference `exam_track`; PG physics until they pick one).
final examTrackProvider = Provider<ExamTrack>((ref) => trackById(ref.watch(prefsProvider)['exam_track'] as String?));

/// Where the Exams tab draws questions from: AI-generated practice (default) or real past papers.
enum ExamsMode { ai, pyq }

const _modeKey = 'exams_mode_v1';
const _tabKey = 'learn_tab_v1';

/// The Exams tab's three sections (user 2026-12-21: the old single list was cluttered).
enum LearnTab { path, practice, review }

String fmtScore(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : double.parse(v.toStringAsFixed(2)).toString();

/// Server page sizes (GET /pariksha: 10, GET /exam-attempts: 20): a full page means there may be more.
const communityPageSize = 10;
const attemptsPageSize = 20;

/// Pages after the first one, loaded by "Show more" (the first page stays in its provider).
class _More<T> {
  final List<T> items = [];
  int page = 1;
  bool done = false;
  bool loading = false;

  void reset() {
    items.clear();
    page = 1;
    done = false;
    loading = false;
  }
}

class ExamsHomeScreen extends ConsumerStatefulWidget {
  const ExamsHomeScreen({super.key});

  @override
  ConsumerState<ExamsHomeScreen> createState() => _ExamsHomeScreenState();
}

class _ExamsHomeScreenState extends ConsumerState<ExamsHomeScreen> {
  String? _busy; // key of the item being loaded
  ExamsMode _mode = ExamsMode.ai;
  LearnTab _tab = LearnTab.path;
  String _pyqExam = '';
  bool _pgPapersAnyway = false; // a school student opened the PG papers on purpose
  final _moreAttempts = _More<AttemptSummary>();
  final _moreCommunity = _More<CommunityExam>();
  final _deleted = <String>{}; // hidden right away, before the list reloads

  bool _clearTranslate = false;

  @override
  void dispose() {
    if (_clearTranslate) OfflineExtras.translate = null;
    super.dispose();
  }

  Future<void> _deleteAttempt(ExamApi api, AttemptSummary a) async {
    setState(() => _deleted.add(a.id));
    try {
      await api.deleteAttempt(a.id);
      if (!mounted) return;
      _moreAttempts.items.removeWhere((x) => x.id == a.id);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Attempt deleted')), persist: false));
      ref.invalidate(attemptsProvider);
      ref.invalidate(misconceptionsProvider);
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleted.remove(a.id));
      showError(context, e);
    }
  }

  /// One finished attempt: a plain row in the list, or the same row lifted over the blur menu.
  Widget _attemptTile(AttemptSummary a, {bool lifted = false, VoidCallback? onTap, VoidCallback? onLongPress}) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      key: lifted ? null : ValueKey('attempt-${a.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      selected: lifted,
      title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      leading: a.id.startsWith('pending:')
          ? Tooltip(
              message: tr("Finished offline. Uploads when you're back online."),
              child: Icon(Icons.cloud_upload_outlined, color: cs.onSurfaceVariant),
            )
          : null,
      subtitle: Text(
        tr('{p0} · {p1} Qs · {p2}% accuracy', {
          'p0': DateFormat.yMMMd().format(a.takenAt),
          'p1': a.totalQuestions,
          'p2': a.accuracy.round(),
        }),
        // ListTile tints the whole tile with selectedColor; keep the date line muted in the lifted card.
        style: lifted ? TextStyle(color: cs.onSurfaceVariant) : null,
      ),
      trailing: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: fmtScore(a.score),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            TextSpan(
              text: '/${fmtScore(a.maxScore)}',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }

  Future<void> _openAttemptMenu(AttemptSummary a, Rect rect, Rect within) async {
    final api = ref.read(examApiProvider);
    final deleted = await showAttemptMenu(context, rect: rect, within: within, tile: _attemptTile(a, lifted: true));
    if (deleted && mounted) await _deleteAttempt(api, a);
  }

  Future<void> _loadMore<T>(
    _More<T> m,
    Future<List<T>> Function(int page) fetch,
    int pageSize,
    String Function(T) id,
    List<T> first,
  ) async {
    if (m.loading || m.done) return;
    setState(() => m.loading = true);
    try {
      final next = await fetch(m.page + 1);
      if (!mounted) return;
      final seen = {...first.map(id), ...m.items.map(id)}; // new attempts shift page boundaries
      setState(() {
        m.page++;
        m.items.addAll(next.where((x) => !seen.contains(id(x))));
        m.done = next.length < pageSize;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => m.loading = false);
    }
  }

  /// "Show more" under a list whose last page came back full.
  Widget? _moreTile<T>(_More<T> m, List<T> first, int pageSize, VoidCallback onTap, Key key) {
    final lastFull = m.page == 1 ? first.length >= pageSize : !m.done;
    if (!lastFull || m.done) return null;
    return ListTile(
      key: key,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(
        tr('Show more'),
        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
      ),
      trailing: m.loading ? const _Spinner() : const Icon(Icons.expand_more_rounded),
      onTap: m.loading ? null : onTap,
    );
  }

  @override
  void initState() {
    super.initState();
    if (StudyOnly.active) {
      // The signed-in shell does this otherwise: questions saved for offline use keep their translations too.
      OfflineExtras.translate = (ids) async {
        final prefs = ref.read(prefsProvider.notifier);
        for (final lang in {prefs.langFor(LangSurface.exam), prefs.langFor(LangSurface.explain)}) {
          await QuestionTextStore.instance.prefetch(ref.read(apiProvider), ids, lang);
        }
      };
      _clearTranslate = true;
    }
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        if (p.getString(_modeKey) == 'pyq') _mode = ExamsMode.pyq;
        _tab = LearnTab.values.where((t) => t.name == p.getString(_tabKey)).firstOrNull ?? LearnTab.path;
      });
    });
  }

  void _setTab(LearnTab t) {
    HapticFeedback.selectionClick();
    setState(() => _tab = t);
    SharedPreferences.getInstance().then((p) => p.setString(_tabKey, t.name));
  }

  Widget _dailyReview(ExamApi api) => _DailyReviewCard(
    busy: _busy == 'review',
    onTap: _busy != null ? null : () => _start('review', () => api.reviewSession()),
  );

  void _setMode(ExamsMode m) {
    setState(() => _mode = m);
    SharedPreferences.getInstance().then((p) => p.setString(_modeKey, m.name));
  }

  Future<void> _start(String key, Future<ExamConfig> Function() load, {String? examId}) async {
    if (_busy != null) return;
    await launchExam(
      context,
      ref,
      load,
      examId: examId,
      onLoading: (on) {
        if (mounted) setState(() => _busy = on ? key : null);
      },
    );
    _moreAttempts.reset();
    ref.invalidate(attemptsProvider);
    ref.invalidate(misconceptionsProvider);
    ref.invalidate(reviewStatusProvider);
  }

  Future<void> _refresh() async {
    setState(() {
      _moreAttempts.reset();
      _moreCommunity.reset();
    });
    ref.invalidate(savedSessionProvider);
    ref.invalidate(misconceptionsProvider);
    ref.invalidate(reviewStatusProvider);
    ref.invalidate(serverPresetsProvider);
    if (StudyOnly.active) {
      ref.invalidate(attemptsProvider);
      ref.invalidate(pyqPapersProvider);
      return;
    }
    ref.read(streakProvider.notifier).reload();
    try {
      await Future.wait([ref.refresh(attemptsProvider.future), ref.refresh(communityExamsProvider.future)]);
    } catch (_) {
      // each list shows its own error
    }
  }

  static Map<String, String> get _keyLabel => {
    'official': tr('official key'),
    'unofficial': tr('unofficial key'),
    'mixed': tr('partly official key'),
    'none': tr('no key'),
  };

  List<Widget> _pastPapers(ExamApi api, ColorScheme cs) {
    final track = ref.watch(examTrackProvider);
    final papers = ref.watch(pyqPapersProvider);
    final own = papers.value?.where((p) => paperFitsTrack(track, p.exam)).toList();
    if (track.school && !_pgPapersAnyway && own != null && own.isEmpty) {
      return [
        const SizedBox(height: 16),
        Card(
          key: const Key('school-past-papers'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Past papers for {exam} are coming soon', {'exam': track.title}),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'The past papers here are university-level physics exams (GATE, CSIR NET, TIFR, JEST). Until yours arrive, practise your subjects and read the chapter notes.',
                  ),
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton.icon(
                      style: compactButton,
                      onPressed: () => _setMode(ExamsMode.ai),
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(tr('Practise {exam}', {'exam': track.title})),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _pgPapersAnyway = true),
                      child: Text(tr('Show them anyway')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ];
    }
    // a school student without papers of their own can still open the PG ones
    final pgInstead = track.school && _pgPapersAnyway && (own?.isEmpty ?? false);
    return [
      _Section(icon: Icons.description_outlined, title: tr('Past papers'), hint: tr('full paper · original marking')),
      papers.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: _Spinner()),
        ),
        error: (e, _) => Text(tr('Could not load past papers. Pull to refresh.'), style: TextStyle(color: cs.error)),
        data: (all) {
          final list = pgInstead ? all.where((p) => paperFitsTrack(pgTrack, p.exam)).toList() : own!;
          if (list.isEmpty) {
            return Text(
              tr('Past papers are being added. Check back soon.'),
              style: TextStyle(color: cs.onSurfaceVariant),
            );
          }
          final exams = <String, String>{for (final p in list) p.exam: p.examName};
          final picked = exams.containsKey(_pyqExam) ? _pyqExam : ''; // the choice may be from another track
          final shown = [
            for (final p in list)
              if (picked.isEmpty || p.exam == picked) p,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final e in [MapEntry('', tr('All')), ...exams.entries])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(e.value),
                          selected: picked == e.key,
                          onSelected: (_) => setState(() => _pyqExam = e.key),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (final p in shown)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      tr('{p0} questions · {p1}h · {p2}', {
                        'p0': p.nQuestions,
                        'p1': p.durationMinutes ~/ 60,
                        'p2': _keyLabel[p.keySource] ?? p.keySource,
                      }),
                    ),
                    trailing: _busy == 'pyq:${p.id}' ? const _Spinner() : const Icon(Icons.chevron_right_rounded),
                    enabled: _busy == null,
                    onTap: () => _start('pyq:${p.id}', () => api.pyqPaper(p.id)),
                  ),
                ),
              Text(
                tr(
                  'Questions as set in the exam. Unofficial keys come from coaching compilations and may contain errors; official keys replace them as they are added.',
                ),
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
          );
        },
      ),
    ];
  }

  Future<void> _pickTrack(ExamTrack t) async {
    try {
      await ref.read(prefsProvider.notifier).save({'exam_track': t.id});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// AI practice for the chosen exam: PG physics keeps its subject lists and built-in mocks; school exams
  /// (NEET, JEE, CUET, CBSE) practise whole subjects and take the admin-made full and mini mocks.
  List<Widget> _aiPractice(ExamApi api, ColorScheme cs) {
    final track = ref.watch(examTrackProvider);
    final guest = ref.watch(studyOnlyProvider);
    final signedIn = guest || ref.watch(meProvider).value != null;
    if (signedIn && ref.watch(prefsProvider)['exam_track'] == null) {
      return [const SizedBox(height: 16), _TrackPicker(busy: _busy != null, onPick: _pickTrack)];
    }
    final presets = ref.watch(serverPresetsProvider);
    final mine = (presets.value ?? const <ServerPreset>[]).where((p) => trackOfGroup(p.group)?.id == track.id).toList();
    Widget presetCard(ServerPreset p) => Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(p.description.isNotEmpty ? p.description : tr('{n} min', {'n': p.durationMinutes})),
        trailing: _busy == 'server:${p.id}' ? const _Spinner() : const Icon(Icons.chevron_right_rounded),
        enabled: _busy == null,
        onTap: () => _start('server:${p.id}', () => api.buildPreset(p)),
      ),
    );
    return [
      const SizedBox(height: 16),
      Text(
        tr('Preparing for'),
        style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 40,
        child: ListView(
          key: const Key('exam-tracks'),
          scrollDirection: Axis.horizontal,
          children: [
            for (final t in listedTracks)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(t.soon ? '${t.title} · ${tr('Coming soon')}' : t.title),
                  selected: t.id == track.id,
                  // The chosen chip keeps a no-op handler: without one Flutter draws it as disabled (greyed out).
                  onSelected: t.id == track.id
                      ? (_) {}
                      : _busy != null || t.soon
                      ? null
                      : (_) => _pickTrack(t),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      Text(track.blurb, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
      const SizedBox(height: 16),
      if (!track.school) ...[
        _Section(icon: Icons.bolt_rounded, title: tr('Quick practice'), hint: tr('10 questions · 30 min')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in subjects)
              ActionChip(
                avatar: _busy == 'practice:$s' ? const _Spinner() : null,
                label: Text(s),
                onPressed: _busy != null ? null : () => _start('practice:$s', () => api.practice(s)),
              ),
          ],
        ),
        _Section(icon: Icons.timer_outlined, title: tr('Full mock tests')),
        for (final p in ExamPreset.values)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${p.blurb} · ${p.minutes ~/ 60}h'),
              trailing: _busy == 'preset:${p.id}' ? const _Spinner() : const Icon(Icons.chevron_right_rounded),
              enabled: _busy == null,
              onTap: () => _start('preset:${p.id}', () => api.preset(p)),
            ),
          ),
        ...mine.map(presetCard),
      ] else ...[
        _Section(
          icon: Icons.bolt_rounded,
          title: tr('Practise a subject'),
          hint: tr('10 questions · 15 min · no minus marks'),
        ),
        Text(
          guest
              ? tr('Every question comes with a step-by-step explanation.')
              : tr(
                  'Every question comes with a step-by-step explanation, and the AI tutor can help with any you get wrong.',
                ),
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in track.subjects)
              ActionChip(
                avatar: _busy == 'group:$g' ? const _Spinner() : null,
                label: Text(track.subjectName(g)),
                onPressed: _busy != null
                    ? null
                    : () => _start('group:$g', () => api.groupPractice(g, track.subjectName(g))),
              ),
          ],
        ),
        _Section(icon: Icons.menu_book_rounded, title: tr('Chapter notes'), hint: tr('NCERT revision · works offline')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in track.subjects)
              ActionChip(
                avatar: const Icon(Icons.menu_book_outlined, size: 16),
                label: Text(track.subjectName(g)),
                onPressed: () => context.push('/notes/$g?t=${Uri.encodeQueryComponent(track.subjectName(g))}'),
              ),
          ],
        ),
        _Section(icon: Icons.timer_outlined, title: tr('Mock tests')),
        if (presets.isLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: _Spinner()),
          )
        else if (mine.isEmpty)
          Text(
            tr('Mock tests for {exam} are on their way. Practise subjects meanwhile!', {'exam': track.title}),
            style: TextStyle(color: cs.onSurfaceVariant),
          )
        else
          ...mine.map(presetCard),
      ],
    ];
  }

  List<Widget> _community(ExamApi api) => [
    _Section(icon: Icons.groups_rounded, title: tr('Community exams')),
    _AsyncList(
      value: ref.watch(communityExamsProvider),
      empty: tr('No community exams yet.'),
      builder: (first) => [
        for (final e in [...first, ..._moreCommunity.items])
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: _busy == 'community:${e.id}' ? const _Spinner() : const Icon(Icons.chevron_right_rounded),
            enabled: _busy == null,
            onTap: () => _start('community:${e.id}', () => api.communityExam(e.id), examId: e.id),
          ),
        ?_moreTile(
          _moreCommunity,
          first,
          communityPageSize,
          () => _loadMore(_moreCommunity, (p) => api.communityExams(page: p), communityPageSize, (e) => e.id, first),
          const Key('community-more'),
        ),
      ],
    ),
  ];

  /// `/study`: studying without an account (under 18). Practice, past papers, notes, offline packs and the timer.
  Widget _noAccount(BuildContext context, ExamApi api, ColorScheme cs, ExamSession? saved) {
    final results = (ref.watch(attemptsProvider).value ?? const <AttemptSummary>[])
        .where((a) => !_deleted.contains(a.id))
        .toList();
    final lang = '${ref.watch(prefsProvider)['lang'] ?? currentUiLang}';
    return Scaffold(
      key: const Key('no-account-home'),
      appBar: AppBar(
        title: Text(tr('Study')),
        actions: [
          LanguageButton(
            current: lang,
            tooltip: tr('Language'),
            onSelected: (code) async {
              await ref.read(uiLangProvider.notifier).set(code);
              await ref.read(prefsProvider.notifier).save({
                'lang': code,
                for (final s in LangSurface.values) s.key: null,
              });
            },
          ),
          IconButton(
            tooltip: tr('Theme'),
            icon: Icon(
              Theme.of(context).brightness == Brightness.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
            onPressed: () => ref
                .read(themeModeProvider.notifier)
                .set(Theme.of(context).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark),
          ),
          IconButton(
            key: const Key('no-account-offline'),
            tooltip: tr('Offline packs'),
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: () => context.push('/exams/offline'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            const NoAccountCard(),
            const SizedBox(height: 16),
            if (saved != null) ...[_ResumeCard(session: saved), const SizedBox(height: 16)],
            _ReviseCard(key: ValueKey('${results.length} ${results.firstOrNull?.id}')),
            const SizedBox(height: 16),
            _modePicker(),
            if (_mode == ExamsMode.pyq) ..._pastPapers(api, cs),
            if (_mode == ExamsMode.ai) ..._aiPractice(api, cs),
            const SizedBox(height: 20),
            const _StudyTimerCard(),
            if (results.isNotEmpty) ...[
              _Section(icon: Icons.history_rounded, title: tr('Your results'), hint: tr('only on this phone')),
              for (final a in results)
                ListTile(
                  key: ValueKey('result-${a.id}'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(DateFormat.yMMMd().format(a.takenAt)),
                  trailing: Text('${fmtScore(a.score)}/${fmtScore(a.maxScore)}'),
                  onTap: () => context.push('/exam/attempt/${a.id}'),
                  onLongPress: () => _deleteAttempt(api, a),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _modePicker() => SegmentedButton<ExamsMode>(
    key: const Key('exams-mode'),
    segments: [
      ButtonSegment(
        value: ExamsMode.ai,
        icon: const Icon(Icons.auto_awesome_outlined),
        label: Text(tr('AI practice')),
      ),
      ButtonSegment(
        value: ExamsMode.pyq,
        icon: const Icon(Icons.description_outlined),
        label: Text(tr('Past papers')),
      ),
    ],
    selected: {_mode},
    showSelectedIcon: false,
    onSelectionChanged: (s) => _setMode(s.first),
  );

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(examApiProvider);
    final cs = Theme.of(context).colorScheme;
    final saved = ref.watch(savedSessionProvider).value;
    if (ref.watch(studyOnlyProvider)) return _noAccount(context, api, cs, saved);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Exams')),
        actions: [
          StreakChip(status: ref.watch(streakProvider).value),
          IconButton(
            tooltip: tr('Offline packs'),
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: () => context.push('/exams/offline'),
          ),
          IconButton(
            key: const Key('open-flashcards'),
            tooltip: tr('Mistake flashcards'),
            icon: const Icon(Icons.style_outlined),
            onPressed: () => context.push('/exams/flashcards'),
          ),
          IconButton(
            tooltip: tr('Tutor library'),
            icon: const Icon(Icons.collections_bookmark_outlined), // same as in the tutor chat
            onPressed: () => context.push('/tutor'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            SegmentedButton<LearnTab>(
              key: const Key('learn-tabs'),
              segments: [
                ButtonSegment(value: LearnTab.path, icon: const Icon(Icons.route_rounded), label: Text(tr('Path'))),
                ButtonSegment(
                  value: LearnTab.practice,
                  icon: const Icon(Icons.bolt_rounded),
                  label: Text(tr('Practice')),
                ),
                ButtonSegment(
                  value: LearnTab.review,
                  icon: const Icon(Icons.replay_rounded),
                  label: Text(tr('Review')),
                ),
              ],
              selected: {_tab},
              showSelectedIcon: false,
              onSelectionChanged: (s) => _setTab(s.first),
            ),
            const SizedBox(height: 16),
            if (saved != null) ...[_ResumeCard(session: saved), const SizedBox(height: 16)],
            if (_tab == LearnTab.path) ...[
              const StreakHomeCard(),
              const SizedBox(height: 12),
              const LearningPathSection(),
              _dailyReview(api),
            ],
            if (_tab == LearnTab.practice) ...[
              const _PlanHomeCard(),
              const SizedBox(height: 12),
              if (ref.watch(socialProvider))
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    key: const Key('open-groups'),
                    leading: const Icon(Icons.diversity_3_rounded),
                    title: Text(tr('Study groups'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(tr('Up to 20 friends keeping their purple streak together')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/groups'),
                  ),
                ),

              const SizedBox(height: 16),
              _modePicker(),
              if (_mode == ExamsMode.pyq) ..._pastPapers(api, cs),
              if (_mode == ExamsMode.ai) ..._aiPractice(api, cs),
              ..._community(api),
            ],
            if (_tab == LearnTab.review) ...[
              _dailyReview(api),
              const SizedBox(height: 8),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  key: const Key('review-flashcards'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  leading: Icon(Icons.style_rounded, color: cs.primary),
                  title: Text(tr('Mistake flashcards'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(tr('Flip through what you got wrong. Works offline')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/exams/flashcards'),
                ),
              ),
              const SizedBox(height: 8),
              const _WeeklyRecapCard(),
              const SizedBox(height: 8),
              const _StudyTimerCard(),
              _Section(icon: Icons.history_rounded, title: tr('Your attempts')),
              _AsyncList(
                value: ref.watch(attemptsProvider),
                empty: tr('No attempts yet. Finished exams show up here for review.'),
                builder: (first) => [
                  for (final a in [...first, ..._moreAttempts.items].where((a) => !_deleted.contains(a.id)))
                    Builder(
                      builder: (tileCtx) => _attemptTile(
                        a,
                        onTap: () => context.push('/exam/attempt/${a.id}'),
                        onLongPress: () {
                          final box = tileCtx.findRenderObject() as RenderBox?;
                          if (box == null || !box.hasSize) return;
                          final list = Scrollable.maybeOf(tileCtx)?.context.findRenderObject() as RenderBox?;
                          final area = list == null
                              ? Offset.zero & MediaQuery.sizeOf(context)
                              : list.localToGlobal(Offset.zero) & list.size;
                          _openAttemptMenu(a, box.localToGlobal(Offset.zero) & box.size, area);
                        },
                      ),
                    ),
                  ?_moreTile(
                    _moreAttempts,
                    first,
                    attemptsPageSize,
                    () => _loadMore(_moreAttempts, (p) => api.attempts(page: p), attemptsPageSize, (a) => a.id, first),
                    const Key('attempts-more'),
                  ),
                ],
              ),
              const _MistakePatterns(),
            ],
          ],
        ),
      ),
    );
  }
}

/// The purple streak + today's scheduled exams; opens /exams/schedules.
class _PlanHomeCard extends ConsumerWidget {
  const _PlanHomeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(schedulesProvider).value;
    final today = [
      for (final p in s?.plans ?? const <ExamPlan>[])
        if (p.active && p.todayScheduled) p,
    ];
    if (s == null || s.plans.isEmpty) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.add_alarm_rounded, color: Brand.purple),
          title: Text(tr('Schedule your exams'), style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(tr('Pick days and a time · earn a purple streak')),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/exams/schedules'),
        ),
      );
    }
    return Column(
      children: [
        PurpleStreakCard(status: s.purple, onTap: () => context.push('/exams/schedules')),
        for (final p in today.where((p) => p.todayStatus != 'purple'))
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              leading: const Icon(Icons.event_available_rounded, color: Brand.purple),
              title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                p.examsToday.length > 1
                    ? tr('{n} exams today at {time}', {
                        'n': p.examsToday.length,
                        'time': TimeOfDay(hour: p.hour, minute: p.minute).format(context),
                      })
                    : tr('Scheduled today at {time}', {
                        'time': TimeOfDay(hour: p.hour, minute: p.minute).format(context),
                      }),
              ),
              trailing: const Icon(Icons.play_arrow_rounded),
              onTap: () => context.push('/exams/schedules?run=${p.id}'),
            ),
          ),
      ],
    );
  }
}

class _ResumeCard extends ConsumerWidget {
  const _ResumeCard({required this.session});

  final ExamSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final left = session.remainingSeconds();
    return Card(
      color: cs.primaryContainer.withValues(alpha: 0.25),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.primary.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.play_circle_fill_rounded, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(tr('Exam in progress'), style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(session.config.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(
              tr('{p0}/{p1} answered · {p2}', {
                'p0': session.answeredCount,
                'p1': session.questions.length,
                'p2': left > 0 ? '${formatTime(left)} left' : tr('time is up'),
              }),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text(tr('Discard this exam?')),
                        content: Text(tr('Your answers will be lost.')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                          FilledButton(
                            style: compactButton,
                            onPressed: () => Navigator.pop(c, true),
                            child: Text(tr('Discard')),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      ref.read(examSessionProvider.notifier).discard();
                      ref.invalidate(savedSessionProvider);
                    }
                  },
                  child: Text(tr('Discard')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: compactButton,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(left > 0 ? tr('Resume') : tr('See result')),
                    onPressed: () async {
                      ref.read(examSessionProvider.notifier).resume(session);
                      await context.push('/exam/run');
                      ref.invalidate(savedSessionProvider);
                      ref.invalidate(attemptsProvider);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Phase 5: spaced review. Due concepts come back as fresh variants; with no history it serves new verified questions.
/// First run: "What are you preparing for?" instead of defaulting a school student to PG physics.
class _TrackPicker extends StatelessWidget {
  const _TrackPicker({required this.busy, required this.onPick});

  final bool busy;
  final void Function(ExamTrack) onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('track-picker'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('What are you preparing for?'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 4),
            Text(
              tr('We will pick questions, chapter notes and mock tests for your exam. You can change it any time.'),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            for (final t in [...listedTracks.where((t) => t.school), ...listedTracks.where((t) => !t.school)])
              ListTile(
                key: Key('pick-${t.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(t.blurb),
                trailing: t.soon ? Text(tr('Coming soon')) : const Icon(Icons.chevron_right_rounded),
                enabled: !busy && !t.soon,
                onTap: () => onPick(t),
              ),
          ],
        ),
      ),
    );
  }
}

class _DailyReviewCard extends ConsumerWidget {
  const _DailyReviewCard({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final st = ref.watch(reviewStatusProvider).value;
    final mistakes = st?.mistakesDue ?? 0;
    final due = mistakes > 0 ? mistakes : st?.due ?? 0;
    final sub = st == null || (st.tracked == 0 && mistakes == 0)
        ? tr('Quick MCQs that make what you learn stick')
        : mistakes == 1
        ? tr('1 question to win back today. You can do it!')
        : mistakes > 0
        ? tr('{n} questions to win back today. You can do it!', {'n': mistakes})
        : due > 0
        ? tr('{due} quick recall cards ready · keep it fresh', {'due': due})
        : st.nextDueAt != null
        ? tr('All caught up, nice! Next cards {date}', {
            'date': DateFormat.MMMd(intlLocale).format(st.nextDueAt!.toLocal()),
          })
        : tr('All caught up, nice! Try a few new questions');
    final eq = st?.equationsDue ?? 0;
    return Card(
      key: const Key('daily-review'),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: due > 0 ? cs.primary : cs.outlineVariant),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Icon(Icons.event_available_rounded, color: cs.primary),
        title: Text(tr('Daily review'), style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(sub),
            if (eq > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  key: const Key('daily-review-equations'),
                  eq == 1 ? tr('+ 1 formula card in Flashcards') : tr('+ {n} formula cards in Flashcards', {'n': eq}),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
        trailing: busy
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : due > 0
            ? Badge(label: Text('$due'), backgroundColor: cs.primary, textColor: cs.onPrimary)
            : const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
  }
}

/// Study timer (lib/features/focus): Pomodoro blocks, break alarms, leaderboards. Shows the running block.
class _StudyTimerCard extends ConsumerWidget {
  const _StudyTimerCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final st = ref.watch(focusTimerProvider);
    return Card(
      key: const Key('study-timer'),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: st.idle ? cs.outlineVariant : cs.primary),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Icon(st.idle ? Icons.timer_outlined : Icons.timer_rounded, color: cs.primary),
        title: Text(tr('Study timer'), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          st.idle
              ? (ref.watch(socialProvider)
                    ? tr('Focus blocks with break alarms, and a leaderboard with friends')
                    : tr('Focus blocks with break alarms'))
              : (st.paused
                    ? tr('{what}: paused', {'what': focusTitle(st.kind!, st.label)})
                    : tr('{what}: running', {'what': focusTitle(st.kind!, st.label)})),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push('/focus'),
      ),
    );
  }
}

/// Mistake Podcast (docs/podcast.md): this week's missed questions as an offline audio recap.
class _WeeklyRecapCard extends StatelessWidget {
  const _WeeklyRecapCard();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('weekly-recap'),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Icon(Icons.podcasts_rounded, color: cs.primary),
        title: Text(tr('Weekly recap'), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(tr('Your missed questions in about 10 minutes of audio, offline')),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push('/podcast'),
      ),
    );
  }
}

/// Phase 4: repeated named mistakes (from verified questions' distractors) and weakest topics. Hidden until the
/// server has something to report, or when the call fails.
class _MistakePatterns extends ConsumerWidget {
  const _MistakePatterns();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rep = ref.watch(misconceptionsProvider).value;
    if (rep == null || rep.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(color: cs.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(icon: Icons.track_changes_rounded, title: tr('Your patterns'), hint: '${rep.answered} answered'),
        Card(
          key: const Key('mistake-patterns'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (rep.mistakes.isNotEmpty) ...[
                  Text(tr('Mistakes you repeat'), style: muted),
                  const SizedBox(height: 6),
                  for (final m in rep.mistakes.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: cs.error.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              tr('{p0}×', {'p0': m.count}),
                              style: TextStyle(color: cs.error, fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(capitalize(m.label))),
                        ],
                      ),
                    ),
                ],
                if (rep.mistakes.isNotEmpty && rep.topics.isNotEmpty) const SizedBox(height: 12),
                if (rep.topics.isNotEmpty) ...[
                  Text(tr('Weakest topics'), style: muted),
                  const SizedBox(height: 6),
                  for (final t in rep.topics.take(4))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(t.topic, maxLines: 1, overflow: TextOverflow.ellipsis)),
                              Text(
                                tr('{p0}/{p1} · {p2}%', {'p0': t.correct, 'p1': t.attempted, 'p2': t.accuracy.round()}),
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: (t.accuracy / 100).clamp(0.03, 1.0),
                              minHeight: 6,
                              backgroundColor: cs.surfaceContainerHighest,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title, this.hint});

  final IconData icon;
  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            // wraps instead of running off the screen in longer languages
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  if (hint != null)
                    TextSpan(
                      text: '  ·  $hint',
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AsyncList<T> extends StatelessWidget {
  const _AsyncList({required this.value, required this.empty, required this.builder});

  final AsyncValue<List<T>> value;
  final String empty;
  final List<Widget> Function(List<T>) builder;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return value.when(
      loading: () => Container(
        height: 64,
        decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(16)),
      ),
      error: (e, _) => Text(ApiException.from(e).message, style: TextStyle(color: cs.error)),
      data: (list) => list.isEmpty
          ? Text(empty, style: TextStyle(color: cs.onSurfaceVariant))
          : Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(children: builder(list)),
            ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2));
}

/// Studying without an account: the streak, mistake flashcards and saved equations, all from this phone.
class _ReviseCard extends StatefulWidget {
  const _ReviseCard({super.key});

  @override
  State<_ReviseCard> createState() => _ReviseCardState();
}

class _ReviseCardState extends State<_ReviseCard> {
  late var _data = _load();

  static Future<({int days, bool today, FlashDeck cards, EquationDeck eqs})> _load() async {
    final s = await StudyOnly.streak();
    return (days: s.days, today: s.today, cards: await Flashcards.instance.deck(), eqs: await EquationCards.instance.deck());
  }

  Future<void> _open(int tab) async {
    await context.push('/exams/flashcards${tab == 1 ? '?tab=equations' : ''}');
    if (mounted) setState(() => _data = _load());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder(
      future: _data,
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        String hint(int total, int due, String none) =>
            total == 0 ? none : due > 0 ? tr('{n} to revise now', {'n': due}) : tr('Nothing to revise right now');
        return Card(
          key: const Key('no-account-revise'),
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.local_fire_department_rounded, color: d.days > 0 ? cs.primary : cs.onSurfaceVariant),
                title: Text(tr('Study streak: {n}', {'n': d.days})),
                subtitle: Text(d.today ? tr('Done for today. Well done!') : tr('Finish a test or revise a card today.')),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('no-account-flashcards'),
                leading: Icon(Icons.style_outlined, color: cs.primary),
                title: Text(tr('Mistake flashcards')),
                subtitle: Text(hint(d.cards.total, d.cards.due, tr('Questions you get wrong turn into cards here.'))),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _open(0),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('no-account-equations'),
                leading: Icon(Icons.functions_rounded, color: cs.primary),
                title: Text(tr('Saved equations')),
                subtitle: Text(hint(d.eqs.total, d.eqs.due, tr('Press and hold an equation to save it.'))),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _open(1),
              ),
            ],
          ),
        );
      },
    );
  }
}

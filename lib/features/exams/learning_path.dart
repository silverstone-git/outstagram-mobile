import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/net/api_error.dart';
import '../../core/net/json_cache.dart';
import '../../core/ui/feedback.dart';
import '../i18n/languages.dart' show prefsProvider;
import 'exam_api.dart';
import 'exam_launcher.dart' show compactButton;
import 'lesson_screen.dart';
import 'tracks.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Answers a day for the daily goal ring (two lessons).
const dailyGoal = 10;

/// Duolingo-style learning path (user 2026-12-21; server `src/repository/learning_path.py`, web `LearningPath.tsx`):
/// the track's subjects as units, their chapters as a winding path of nodes with 0-3 stars and a checkpoint every
/// 4 chapters. Every unit is open (exam students jump around); each has its own "current" chapter.
class PathLesson {
  PathLesson.fromJson(Map<String, dynamic> j)
    : topicId = (j['topic_id'] as num).toInt(),
      title = '${j['title'] ?? ''}',
      questions = (j['questions'] as num?)?.toInt() ?? 0,
      hasNotes = j['has_notes'] == true,
      answered = (j['answered'] as num?)?.toInt() ?? 0,
      accuracy = (j['accuracy'] as num?)?.toInt(),
      stars = (j['stars'] as num?)?.toInt() ?? 0,
      state = '${j['state'] ?? 'upcoming'}';

  final int topicId;
  final String title;
  final int questions;
  final bool hasNotes;
  final int answered;
  final int? accuracy;
  final int stars;
  final String state; // done | current | upcoming
}

class PathCheckpoint {
  PathCheckpoint.fromJson(Map<String, dynamic> j)
    : topicIds = [for (final t in (j['topic_ids'] as List? ?? const [])) (t as num).toInt()],
      covers = [for (final c in (j['covers'] as List? ?? const [])) '$c'],
      done = j['state'] == 'done';

  final List<int> topicIds;
  final List<String> covers;
  final bool done;
}

class PathUnit {
  PathUnit.fromJson(Map<String, dynamic> j)
    : group = '${j['group']}',
      title = '${j['title'] ?? j['group']}',
      stars = (j['stars'] as num?)?.toInt() ?? 0,
      maxStars = (j['max_stars'] as num?)?.toInt() ?? 0,
      done = (j['done'] as num?)?.toInt() ?? 0,
      lessons = (j['lessons'] as num?)?.toInt() ?? 0,
      nodes = [
        for (final n in (j['nodes'] as List? ?? const []))
          if ((n as Map)['kind'] == 'checkpoint')
            PathCheckpoint.fromJson(Map<String, dynamic>.from(n))
          else
            PathLesson.fromJson(Map<String, dynamic>.from(n)),
      ];

  final String group;
  final String title;
  final int stars;
  final int maxStars;
  final int done;
  final int lessons;
  final List<Object> nodes; // PathLesson | PathCheckpoint
}

class LearningPathData {
  LearningPathData.fromJson(Map<String, dynamic> j)
    : units = [
        for (final u in (j['units'] as List? ?? const [])) PathUnit.fromJson(Map<String, dynamic>.from(u as Map)),
      ],
      nextTopicId = ((j['next'] as Map?)?['topic_id'] as num?)?.toInt(),
      nextTitle = (j['next'] as Map?)?['title'] as String?,
      nextGroup = (j['next'] as Map?)?['group'] as String?,
      answeredToday = ((j['today'] as Map?)?['answered'] as num?)?.toInt() ?? 0,
      stars = ((j['totals'] as Map?)?['stars'] as num?)?.toInt() ?? 0,
      maxStars = ((j['totals'] as Map?)?['max_stars'] as num?)?.toInt() ?? 0,
      chaptersStarted = ((j['totals'] as Map?)?['done'] as num?)?.toInt() ?? 0,
      chapters = ((j['totals'] as Map?)?['lessons'] as num?)?.toInt() ?? 0;

  final List<PathUnit> units;
  final int? nextTopicId;
  final String? nextTitle;
  final String? nextGroup;
  final int answeredToday;
  final int stars;
  final int maxStars;
  final int chaptersStarted;
  final int chapters;
}

/// The path of the current exam track (re-fetched when the track or the chosen subjects change).
final learningPathProvider = FutureProvider.autoDispose<LearningPathData>((ref) async {
  final prefs = ref.watch(prefsProvider);
  final track = trackById(prefs['exam_track'] as String?);
  ref.watch(prefsProvider.select((p) => '${p['path_subjects']}'));
  final api = ref.watch(examApiProvider);
  // Offline (or a very slow answer): show the last path this phone saw for the track. The long wait keeps a
  // normal ~5 s answer from being replaced by the cached copy.
  final data = await JsonCache.fetchOrCached('path:${track.id}:${prefs['path_subjects']}',
      () => api.learningPath(track.id), wait: const Duration(seconds: 25));
  return LearningPathData.fromJson(Map<String, dynamic>.from(data as Map));
});

/// Opens a lesson (one chapter) or a checkpoint (several) full-screen; refreshes the path afterwards.
Future<void> startPathLesson(
  BuildContext context,
  WidgetRef ref,
  List<int> topicIds,
  String title, {
  void Function(bool)? onLoading,
}) async {
  onLoading?.call(true);
  try {
    final config = await ref.read(examApiProvider).pathLesson(topicIds);
    onLoading?.call(false);
    HapticFeedback.mediumImpact();
    if (context.mounted) await context.push('/exam/lesson', extra: LessonArgs(config, title));
  } catch (e) {
    if (context.mounted) showError(context, e);
  } finally {
    onLoading?.call(false);
    ref.invalidate(learningPathProvider);
  }
}

/// The Path tab of the Exams screen: goal + stars, a Continue card, then each unit's winding path.
class LearningPathSection extends ConsumerStatefulWidget {
  const LearningPathSection({super.key});

  @override
  ConsumerState<LearningPathSection> createState() => _LearningPathSectionState();
}

class _LearningPathSectionState extends ConsumerState<LearningPathSection> {
  String? _busy;
  final _open = <String, bool>{};

  Future<void> _start(List<int> ids, String title, String key) => startPathLesson(
    context,
    ref,
    ids,
    title,
    onLoading: (b) => mounted ? setState(() => _busy = b ? key : null) : null,
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final track = trackById(ref.watch(prefsProvider)['exam_track'] as String?);
    final path = ref.watch(learningPathProvider);
    final d = path.value;
    if (path.hasError && d == null) {
      return Card(
        child: ListTile(
          title: Text(tr('Could not load your path.')),
          subtitle: path.error is ApiException && (path.error as ApiException).isNetwork
              ? Text(tr('You seem to be offline. Connect to the internet and try again.'))
              : null,
          trailing: TextButton(onPressed: () => ref.invalidate(learningPathProvider), child: Text(tr('Try again'))),
        ),
      );
    }
    if (d == null) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final goal = math.min(dailyGoal, d.answeredToday);
    final firstCurrent = d.units.indexWhere((u) => u.group == d.nextGroup);
    return Column(
      key: const Key('learning-path'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _StatCard(
                leading: _GoalRing(value: goal, max: dailyGoal),
                title: goal >= dailyGoal ? tr('Goal done! 🎉') : tr('Daily goal'),
                subtitle: tr('{p0} of {p1} questions today', {'p0': goal, 'p1': dailyGoal}),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatCard(
                leading: CircleAvatar(
                  radius: 20,
                  backgroundColor: Brand.gold.withValues(alpha: .18),
                  child: const Icon(Icons.star_rounded, color: Brand.gold),
                ),
                title: '${d.stars} / ${d.maxStars}',
                subtitle: tr('{p0} of {p1} chapters started', {'p0': d.chaptersStarted, 'p1': d.chapters}),
              ),
            ),
          ],
        ),
        if (d.nextTopicId != null) ...[
          const SizedBox(height: 12),
          _ContinueCard(
            title: d.nextTitle ?? '',
            label: track.kid ? tr("Up next, you've got this!") : tr('Continue where you left off'),
            unit: d.units.where((u) => u.group == d.nextGroup).firstOrNull?.title,
            busy: _busy == 'lesson:${d.nextTopicId}',
            onTap: _busy != null ? null : () => _start([d.nextTopicId!], d.nextTitle ?? '', 'lesson:${d.nextTopicId}'),
          ),
        ],
        const SizedBox(height: 12),
        if (track.subjects.length > 3 || ref.watch(prefsProvider)['path_subjects'] != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('path-subjects'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (_) => _SubjectsSheet(track: track),
              ),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(tr('My subjects')),
            ),
          ),
        if (d.units.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                tr('Your path for {p0} is being built. Practise from the Practice tab meanwhile!', {'p0': track.title}),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          ),
        for (final (i, u) in d.units.indexed) ...[
          _UnitCard(
            index: i,
            unit: u,
            open: _open[u.group] ?? i == math.max(0, firstCurrent),
            onToggle: () => setState(() => _open[u.group] = !(_open[u.group] ?? i == math.max(0, firstCurrent))),
            busy: _busy,
            onPick: (node) => _openNode(node, u, track),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  void _openNode(Object node, PathUnit unit, ExamTrack track) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: node is PathCheckpoint
              ? _CheckpointSheet(
                  cp: node,
                  school: track.kid,
                  onStart: () {
                    Navigator.pop(c);
                    _start(node.topicIds, tr('Checkpoint'), 'checkpoint:${node.topicIds.join(',')}');
                  },
                )
              : _LessonSheet(
                  n: node as PathLesson,
                  unit: unit,
                  onStart: () {
                    Navigator.pop(c);
                    _start([node.topicId], node.title, 'lesson:${node.topicId}');
                  },
                  onNotes: track.school && node.hasNotes
                      ? () {
                          Navigator.pop(c);
                          context.push('/notes/${unit.group}/${node.topicId}');
                        }
                      : null,
                ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.leading, required this.title, required this.subtitle});

  final Widget leading;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), maxLines: 2),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalRing extends StatelessWidget {
  const _GoalRing({required this.value, required this.max});

  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 40,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value / max),
        duration: const Duration(milliseconds: 700),
        builder: (_, v, _) => CircularProgressIndicator(
          value: v,
          strokeWidth: 5,
          strokeCap: StrokeCap.round,
          backgroundColor: cs.surfaceContainerHighest,
        ),
      ),
    );
  }
}

/// No neon fill behind text (UI rule): a tinted card with a solid play button.
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.title, required this.label, required this.unit, required this.busy, this.onTap});

  final String title;
  final String label;
  final String? unit;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('path-continue'),
      margin: EdgeInsets.zero,
      color: cs.primary.withValues(alpha: .10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cs.primary.withValues(alpha: .6), width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                child: busy
                    ? SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 12, color: cs.primary, fontWeight: FontWeight.w600),
                    ),
                    Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800), maxLines: 2),
                    if (unit != null)
                      Text(
                        tr('{p0} · 5 questions', {'p0': unit!}),
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnitCard extends StatelessWidget {
  const _UnitCard({
    required this.index,
    required this.unit,
    required this.open,
    required this.onToggle,
    required this.busy,
    required this.onPick,
  });

  final int index;
  final PathUnit unit;
  final bool open;
  final VoidCallback onToggle;
  final String? busy;
  final void Function(Object node) onPick;

  // The zig-zag: each node's horizontal offset (fraction of the available half-width), repeating.
  static const _wave = [0.0, .45, .7, .45, 0.0, -.45, -.7, -.45];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tints = [cs.primary, Brand.iceDeep, Brand.purple, Brand.gold];
    final tint = tints[index % tints.length];
    return Card(
      key: Key('unit-$index'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            child: Container(
              color: tint.withValues(alpha: .07),
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Unit {p0}', {'p0': index + 1}),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                        ),
                        Text(unit.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  value: unit.maxStars == 0 ? 0 : math.max(.02, unit.stars / unit.maxStars),
                                  minHeight: 7,
                                  backgroundColor: cs.surfaceContainerHighest,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '${unit.done}/${unit.lessons}',
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? .5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.expand_more_rounded, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            alignment: Alignment.topCenter,
            child: !open
                ? const SizedBox(width: double.infinity)
                : LayoutBuilder(
                    builder: (context, box) {
                      final half = box.maxWidth / 2 - 70;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          children: [
                            for (final (i, n) in unit.nodes.indexed)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: n is PathLesson && n.state == 'current' ? 30 : 6,
                                  bottom: 12,
                                ),
                                child: Transform.translate(
                                  offset: Offset(_wave[i % _wave.length] * half, 0),
                                  child: n is PathLesson
                                      ? _LessonNode(
                                          n: n,
                                          loading: busy == 'lesson:${n.topicId}',
                                          onTap: () => onPick(n),
                                        )
                                      : _CheckpointNode(
                                          cp: n as PathCheckpoint,
                                          loading: busy == 'checkpoint:${n.topicIds.join(',')}',
                                          onTap: () => onPick(n),
                                        ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _LessonNode extends StatelessWidget {
  const _LessonNode({required this.n, required this.loading, required this.onTap});

  final PathLesson n;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = n.stars > 0;
    final current = n.state == 'current';
    final face = done
        ? Brand.gold
        : current
        ? cs.primary
        : cs.surfaceContainerHighest;
    final fg = done
        ? Brand.ink
        : current
        ? cs.onPrimary
        : cs.onSurfaceVariant;
    final edge = Color.lerp(face, Colors.black, .28)!;
    final icon = n.stars == 3
        ? Icons.emoji_events_rounded
        : done
        ? Icons.check_rounded
        : current
        ? Icons.play_arrow_rounded
        : Icons.menu_book_rounded;
    return Semantics(
      button: true,
      label: tr('{p0}, {p1} of 3 stars', {'p0': n.title, 'p1': n.stars}),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topCenter,
            children: [
              GestureDetector(
                key: Key('node-${n.topicId}'),
                onTap: onTap,
                child: Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: face,
                    shape: BoxShape.circle,
                    border: Border(bottom: BorderSide(color: edge, width: 5)),
                    boxShadow: current ? [BoxShadow(color: cs.primary.withValues(alpha: .35), blurRadius: 14)] : null,
                  ),
                  alignment: Alignment.center,
                  child: loading
                      ? SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
                      : Icon(icon, color: fg, size: 32),
                ),
              ),
              if (current)
                Positioned(
                  top: -30,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cs.primary.withValues(alpha: .5)),
                    ),
                    child: Text(
                      tr('START'),
                      style: TextStyle(color: cs.primary, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _Stars(n.stars),
          SizedBox(
            width: 140,
            child: Text(
              n.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.2),
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckpointNode extends StatelessWidget {
  const _CheckpointNode({required this.cp, required this.loading, required this.onTap});

  final PathCheckpoint cp;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      key: const Key('checkpoint'),
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: cp.done ? Brand.purpleDeep : null,
        foregroundColor: cp.done ? Colors.white : cs.onSurface,
        side: BorderSide(color: cp.done ? Brand.purpleDeep : cs.outline),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        minimumSize: const Size(0, 44),
      ),
      icon: loading
          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(cp.done ? Icons.emoji_events_rounded : Icons.flag_rounded, color: cp.done ? null : Brand.purple),
      label: Text(tr('Checkpoint'), style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}

class _Stars extends StatelessWidget {
  const _Stars(this.n);

  final int n;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Icon(
            i < n ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 16,
            color: i < n ? Brand.gold : cs.onSurfaceVariant.withValues(alpha: .5),
          ),
      ],
    );
  }
}

class _LessonSheet extends StatelessWidget {
  const _LessonSheet({required this.n, required this.unit, required this.onStart, this.onNotes});

  final PathLesson n;
  final PathUnit unit;
  final VoidCallback onStart;
  final VoidCallback? onNotes;

  static List<String> get _nextStar => [
    tr('First star: answer 5 questions with 60% right.'),
    tr('Second star: 12 answered with 70% right.'),
    tr('Third star: 20 answered with 80% right.'),
    tr('All three stars. Brilliant! Practise any time to keep it fresh.'),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = n.stars == 0
        ? tr('Start lesson')
        : n.stars == 3
        ? tr('Practise again')
        : tr('Level up');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(n.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        Text(
          tr('{p0} · {p1} questions in this chapter', {'p0': unit.title, 'p1': n.questions}),
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              _Stars(n.stars),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  n.answered == 0
                      ? tr('Not started yet')
                      : tr('{p0} answered · {p1}% right', {'p0': n.answered, 'p1': n.accuracy ?? 0}),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(_nextStar[n.stars.clamp(0, 3)], style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('lesson-start'),
          onPressed: onStart,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(tr('{p0} · 5 questions', {'p0': label})),
        ),
        if (onNotes != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onNotes,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.menu_book_rounded),
            label: Text(tr('Read the chapter notes first')),
          ),
        ],
      ],
    );
  }
}

class _CheckpointSheet extends StatelessWidget {
  const _CheckpointSheet({required this.cp, required this.school, required this.onStart});

  final PathCheckpoint cp;
  final bool school;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.flag_rounded, color: Brand.purple),
            const SizedBox(width: 8),
            Text(tr('Checkpoint'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          tr('8 mixed questions from: {p0}', {'p0': cp.covers.join(', ')}),
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Text(
          school
              ? tr('A quick check to see how much has stuck. No pressure!')
              : tr('Mixed recall across these chapters: the best test of what has stuck.'),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onStart,
          icon: const Icon(Icons.flag_rounded),
          label: Text(tr('Start checkpoint')),
        ),
      ],
    );
  }
}

/// Which of the track's subjects the path shows (synced preference `path_subjects`; null = all).
class _SubjectsSheet extends ConsumerStatefulWidget {
  const _SubjectsSheet({required this.track});

  final ExamTrack track;

  @override
  ConsumerState<_SubjectsSheet> createState() => _SubjectsSheetState();
}

class _SubjectsSheetState extends ConsumerState<_SubjectsSheet> {
  late final Set<String> _chosen;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final saved = ref.read(prefsProvider)['path_subjects'] as List?;
    _chosen = {...?saved?.map((e) => '$e')};
    if (_chosen.isEmpty) _chosen.addAll(widget.track.subjects);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final all = _chosen.length == widget.track.subjects.length;
      await ref.read(prefsProvider.notifier).save({'path_subjects': all ? null : _chosen.toList()});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('My subjects'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            Text(tr('Your path shows only the subjects you pick.')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final g in t.subjects)
                  FilterChip(
                    label: Text(t.subjectName(g)),
                    selected: _chosen.contains(g),
                    onSelected: (on) => setState(() => on ? _chosen.add(g) : _chosen.remove(g)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: compactButton,
              onPressed: _saving || _chosen.isEmpty ? null : _save,
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
  }
}

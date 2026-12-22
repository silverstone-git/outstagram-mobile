import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../account/account_api.dart' show socialProvider;
import '../../app/theme.dart';
import '../../core/ui/feedback.dart';
import '../exams/engine/engine.dart';
import '../exams/exam_api.dart';
import '../exams/exam_launcher.dart';
import '../exams/exams_home_screen.dart' show examTrackProvider, serverPresetsProvider, pyqPapersProvider;
import '../exams/offline_library.dart';
import '../exams/offline_packs.dart';
import '../exams/tracks.dart';
import '../streak/streak_api.dart';
import '../streak/streak_reminders.dart';
import 'schedule_api.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// `/exams/schedules[?run=<id>]`: the purple streak and the user's scheduled exams. `run` (from a
/// reminder notification) starts that plan's exam right away.
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key, this.runId});

  final int? runId;

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  String? _busy; // "<plan id>:<kind>:<ref>" of the exam that is loading
  Set<int> _remindersOff = {};

  @override
  void initState() {
    super.initState();
    PlanReminders.off().then((o) => mounted ? setState(() => _remindersOff = o) : null);
    if (widget.runId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final s = await ref.read(schedulesProvider.future);
        final p = s?.plans.where((p) => p.id == widget.runId).firstOrNull;
        if (p != null && mounted) await _run(p);
      });
    }
  }

  /// Starts one exam of the plan. Without [exam] (a reminder opened the plan): today's only exam, or a
  /// sheet to pick one when the plan has several today.
  Future<void> _run(ExamPlan p, [Map<String, dynamic>? exam]) async {
    if (_busy != null) return;
    var e = exam;
    if (e == null) {
      final list = p.examsToday.isNotEmpty ? p.examsToday : p.allExams;
      if (list.isEmpty) return;
      e = list.length == 1 ? list.first : await _pickToday(p, list);
      if (e == null || !mounted) return;
    }
    final chosen = e;
    final key = '${p.id}:${chosen['kind']}:${chosen['ref']}';
    await launchExam(
      context,
      ref,
      () => loadPlanExam(ref.read(examApiProvider), chosen),
      onLoading: (on) => mounted ? setState(() => _busy = on ? key : null) : null,
    );
    ref.read(schedulesProvider.notifier).reload();
  }

  Future<Map<String, dynamic>?> _pickToday(ExamPlan p, List<Map<String, dynamic>> list) =>
      showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('Which one first?'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 8),
              for (final e in list)
                ListTile(
                  leading: const Icon(Icons.play_circle_outline_rounded),
                  title: Text(planExamLabel(e)),
                  onTap: () => Navigator.pop(c, e),
                ),
            ],
          ),
        ),
      );

  Future<void> _edit([ExamPlan? p]) async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => PlanEditor(plan: p)));
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          persist: false,
          content: Text(p == null ? tr('Scheduled! We\'ll remind you on those days.') : tr('Schedule saved')),
        ),
      );
    }
  }

  Future<void> _delete(ExamPlan p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Delete "{plan}"?', {'plan': p.title})),
        content: Text(tr('Its reminders stop. Days already counted stay in your purple streak.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(style: compactButton, onPressed: () => Navigator.pop(c, true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(schedulesProvider.notifier).remove(p.id);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _toggleActive(ExamPlan p, bool on) async {
    try {
      await ref.read(schedulesProvider.notifier).save(p.id, {'active': on});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _toggleReminders(ExamPlan p, List<ExamPlan> all, bool on) async {
    if (on) await StreakReminders.instance.askPermission();
    await PlanReminders.setOn(p.id, on, all);
    final o = await PlanReminders.off();
    if (mounted) setState(() => _remindersOff = o);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final async = ref.watch(schedulesProvider);
    final s = async.value;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Study plan'))),
      floatingActionButton: (s?.plans.isEmpty ?? true)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add_alarm_rounded),
              label: Text(tr('Schedule an exam')),
            ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(schedulesProvider.notifier).reload(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            PurpleStreakCard(status: s?.purple),
            const SizedBox(height: 16),
            if (async.isLoading && s == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (async.hasError && s == null)
              Text(tr('Couldn\'t load your schedules. Pull to retry.'), style: TextStyle(color: cs.error))
            else if (s == null || s.plans.isEmpty)
              _Empty(onCreate: () => _edit())
            else
              for (final p in s.plans)
                _PlanCard(
                  plan: p,
                  busy: _busy,
                  remindersOn: !_remindersOff.contains(p.id),
                  onStart: _busy != null ? null : (e) => _run(p, e),
                  onEdit: () => _edit(p),
                  onDelete: () => _delete(p),
                  onActive: (v) => _toggleActive(p, v),
                  onReminders: (v) => _toggleReminders(p, s.plans, v),
                ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate});
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Icon(Icons.event_available_rounded, size: 40),
            const SizedBox(height: 8),
            Text(
              tr('Pick an exam, the days and a time.'),
              style: const TextStyle(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              tr(
                'We remind you, your friends see your plan on the feed, and a missed day is posted as "Delayed" with a pep talk (you can turn that off). Answer more than 20 questions on a scheduled day to grow your purple streak.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_alarm_rounded),
              label: Text(tr('Schedule an exam')),
            ),
          ],
        ),
      ),
    );
  }
}

/// The purple streak: big number, longest, today's progress to 21 questions.
class PurpleStreakCard extends StatelessWidget {
  const PurpleStreakCard({super.key, required this.status, this.onTap});

  final PurpleStatus? status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = status;
    final n = p?.current ?? 0;
    final today = p?.todayQuestions ?? 0;
    final need = p?.minQuestions ?? 21;
    final sub = p == null || !p.hasSchedules
        ? tr('Schedule exams and answer more than 20 questions on those days')
        : !p.scheduledToday
        ? tr('No exam scheduled today · longest {n}', {'n': p.longest})
        : p.todayPurple
        ? tr('Today is purple 💜 · {q} questions', {'q': today})
        : tr('Today: {q}/{need} questions', {'q': today, 'need': need});
    return Material(
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Brand.purpleDeep, Brand.purple],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(
                n > 0 ? Icons.local_fire_department_rounded : Icons.local_fire_department_outlined,
                color: Colors.white,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n == 1 ? tr('1 purple day') : tr('{n} purple days', {'n': n}),
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 2),
                    Text(sub, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    if (p != null && p.scheduledToday && !p.todayPurple) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (today / need).clamp(0, 1).toDouble(),
                          minHeight: 6,
                          backgroundColor: Colors.white24,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onTap != null) const Icon(Icons.chevron_right_rounded, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.busy,
    required this.remindersOn,
    required this.onStart,
    required this.onEdit,
    required this.onDelete,
    required this.onActive,
    required this.onReminders,
  });

  final ExamPlan plan;
  final String? busy;
  final bool remindersOn;
  final ValueChanged<Map<String, dynamic>>? onStart;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onActive;
  final ValueChanged<bool> onReminders;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = plan;
    final status = !p.todayScheduled
        ? null
        : p.todayStatus == 'purple'
        ? tr('Done today 💜 {q} questions', {'q': p.todayQuestions})
        : p.todayQuestions > 0
        ? tr('Today: {q} questions so far', {'q': p.todayQuestions})
        : tr('Scheduled today at {time}', {'time': _fmtTime(context, p)});
    final today = {for (final e in p.examsToday) '${e['kind']}:${e['ref']}'};
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      p.title,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: p.active ? null : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (p.offline)
                    Tooltip(
                      message: tr('Works offline'),
                      child: Icon(Icons.download_done_rounded, size: 18, color: cs.primary),
                    ),
                  PopupMenuButton<String>(
                    onSelected: (v) => v == 'edit' ? onEdit() : onDelete(),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'edit', child: Text(tr('Edit'))),
                      PopupMenuItem(value: 'delete', child: Text(tr('Delete'))),
                    ],
                  ),
                ],
              ),
              Text(_summary(context, p), style: TextStyle(color: cs.onSurfaceVariant)),
              if (status != null && p.active) ...[
                const SizedBox(height: 4),
                Text(
                  status,
                  style: TextStyle(fontWeight: FontWeight.w600, color: p.todayStatus == 'purple' ? Brand.purple : null),
                ),
              ],
              const SizedBox(height: 10),
              _History(days: p.history, weekdays: p.weekdays),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilterChip(
                    label: Text(tr('Active')),
                    selected: p.active,
                    onSelected: onActive,
                    visualDensity: VisualDensity.compact,
                  ),
                  FilterChip(
                    avatar: Icon(
                      remindersOn && p.active ? Icons.notifications_active_rounded : Icons.notifications_off_outlined,
                      size: 16,
                    ),
                    label: Text(tr('Remind me')),
                    showCheckmark: false,
                    selected: remindersOn && p.active,
                    onSelected: p.active ? onReminders : null,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              for (final e in p.allExams)
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(planExamLabel(e), style: const TextStyle(fontWeight: FontWeight.w600)),
                            if (p.daysOf(e).length < p.weekdays.length)
                              Text(_days(p.daysOf(e)), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                          ],
                        ),
                      ),
                      if (today.contains('${e['kind']}:${e['ref']}') && p.active)
                        FilledButton.icon(
                          style: compactButton,
                          onPressed: onStart == null ? null : () => onStart!(e),
                          icon:
                              _spinner(busy == '${p.id}:${e['kind']}:${e['ref']}') ??
                              const Icon(Icons.play_arrow_rounded),
                          label: Text(tr('Start')),
                        )
                      else
                        TextButton.icon(
                          onPressed: onStart == null ? null : () => onStart!(e),
                          icon:
                              _spinner(busy == '${p.id}:${e['kind']}:${e['ref']}') ??
                              const Icon(Icons.play_arrow_rounded),
                          label: Text(tr('Start')),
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

  static Widget? _spinner(bool on) =>
      on ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : null;

  static String _days(List<int> days) => days.length == 7
      ? tr('Every day')
      : [for (final d in days) DateFormat.E().format(DateTime(2024, 1, 1 + d))].join(', ');

  static String _fmtTime(BuildContext context, ExamPlan p) => TimeOfDay(hour: p.hour, minute: p.minute).format(context);

  /// "Mon, Wed, Fri · 7:00 PM", in the app's language.
  static String _summary(BuildContext context, ExamPlan p) {
    return '${_days(p.weekdays)} · ${_fmtTime(context, p)}';
  }
}

/// The last 14 days of a plan: a dot per scheduled day (purple, done, frozen, delayed, upcoming).
class _History extends StatelessWidget {
  const _History({required this.days, required this.weekdays});
  final List<PlanDay> days;
  final List<int> weekdays;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final by = {for (final d in days) DateUtils.dateOnly(d.day): d};
    final today = DateUtils.dateOnly(DateTime.now());
    return Row(
      children: [
        for (var i = 13; i >= 0; i--)
          Builder(
            builder: (_) {
              final day = today.subtract(Duration(days: i));
              final scheduled = weekdays.contains(day.weekday - 1);
              final d = by[day];
              final color = switch (d?.status) {
                'purple' => Brand.purple,
                'done' => cs.primary,
                'frozen' => Brand.ice,
                'delayed' => cs.error,
                _ => scheduled ? cs.outlineVariant : Colors.transparent,
              };
              return Expanded(
                child: Tooltip(
                  message: '${DateFormat.MMMd().format(day)}${d == null ? '' : ' · ${d.questions}'}',
                  child: Container(
                    height: 10,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                      border: i == 0 ? Border.all(color: cs.onSurface, width: 1) : null,
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// "Biology practice · 25 questions".
String planExamLabel(Map<String, dynamic> e) {
  final title = '${e['title'] ?? e['ref'] ?? e['kind']}';
  final n = (e['count'] as num?)?.toInt();
  return n == null ? title : tr('{exam} · {n} questions', {'exam': title, 'n': n});
}

// --- editor --------------------------------------------------------------------------------------

class _ExamOption {
  const _ExamOption(this.label, this.group, this.exam, {this.sized = false});
  final String label;
  final String group; // section in the picker
  final Map<String, dynamic> exam;
  final bool sized; // question count can be picked

  String get key => '${exam['kind']}:${exam['ref'] ?? ''}';
}

class PlanEditor extends ConsumerStatefulWidget {
  const PlanEditor({super.key, this.plan});
  final ExamPlan? plan;

  @override
  ConsumerState<PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends ConsumerState<PlanEditor> {
  late final _title = TextEditingController(text: widget.plan?.title ?? '');
  late Set<int> _days = {...?widget.plan?.weekdays};
  late TimeOfDay _time = widget.plan == null
      ? const TimeOfDay(hour: 19, minute: 0)
      : TimeOfDay(hour: widget.plan!.hour, minute: widget.plan!.minute);
  // The plan's exams; an item's `days` (subset of _days) is null when it runs on every plan day.
  late final List<Map<String, dynamic>> _items = [
    for (final e in widget.plan?.allExams ?? const <Map<String, dynamic>>[])
      {
        ...e,
        'days': e['days'] is List ? <int>{for (final d in e['days'] as List) (d as num).toInt()} : null,
      },
  ];
  late bool _postMissed = widget.plan?.postMissed ?? true;
  late bool _offline = widget.plan?.offline ?? true;
  bool _announce = true;
  bool _saving = false;
  bool _titleEdited = false;

  @override
  void initState() {
    super.initState();
    _titleEdited = widget.plan != null;
    if (widget.plan == null) _days = {0, 1, 2, 3, 4};
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  List<_ExamOption> _options() {
    final track = ref.watch(examTrackProvider);
    final presets = (ref.watch(serverPresetsProvider).value ?? const <ServerPreset>[]).where(
      (p) => trackOfGroup(p.group)?.id == track.id,
    );
    final papers = ref.watch(pyqPapersProvider).value ?? const <PyqPaper>[];
    final practice = tr('Practice');
    final mocks = tr('Mock tests');
    return [
      if (track.school)
        for (final g in track.subjects)
          _ExamOption(tr('{subject} practice', {'subject': track.subjectName(g)}), practice, {
            'kind': 'group',
            'ref': g,
            'title': track.subjectName(g),
          }, sized: true)
      else
        for (final s in subjectGroups.keys)
          _ExamOption(tr('{subject} practice', {'subject': s}), practice, {
            'kind': 'subject',
            'ref': s,
            'title': s,
          }, sized: true),
      _ExamOption(tr('Daily review (your mistakes first)'), practice, {
        'kind': 'review',
        'ref': '',
        'title': tr('Daily review'),
      }, sized: true),
      for (final p in presets) _ExamOption(p.name, mocks, {'kind': 'server_preset', 'ref': p.id, 'title': p.name}),
      if (!track.school)
        for (final p in ExamPreset.values)
          _ExamOption(p.title, mocks, {'kind': 'preset', 'ref': p.id, 'title': p.title}),
      for (final p in papers) _ExamOption(p.title, tr('Past papers'), {'kind': 'pyq', 'ref': p.id, 'title': p.title}),
    ];
  }

  static String _key(Map<String, dynamic> e) => '${e['kind']}:${e['ref'] ?? ''}';

  String _labelOf(Map<String, dynamic> e, List<_ExamOption> opts) =>
      opts.where((o) => o.key == _key(e)).firstOrNull?.label ?? '${e['title'] ?? e['ref'] ?? e['kind']}';

  void _autoTitle(List<_ExamOption> opts) {
    if (_titleEdited) return;
    _title.text = _items.isEmpty
        ? ''
        : _items.length == 1
        ? _labelOf(_items.first, opts)
        : tr('{first} + {n} more', {'first': _labelOf(_items.first, opts), 'n': _items.length - 1});
  }

  /// Multi-select: tick every exam the plan should hold.
  Future<void> _addExams(List<_ExamOption> opts) async {
    final groups = <String, List<_ExamOption>>{};
    for (final o in opts) {
      groups.putIfAbsent(o.group, () => []).add(o);
    }
    final have = {for (final e in _items) _key(e)};
    final picked = <String>{...have};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          builder: (_, scroll) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('Pick one or more exams'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                    ),
                    FilledButton(
                      style: compactButton,
                      onPressed: picked.isEmpty ? null : () => Navigator.pop(c, true),
                      child: Text(tr('Done ({n})', {'n': picked.length})),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  children: [
                    for (final e in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                        child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      for (final o in e.value)
                        CheckboxListTile(
                          title: Text(o.label),
                          value: picked.contains(o.key),
                          onChanged: (v) => setSheet(() => v == true ? picked.add(o.key) : picked.remove(o.key)),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    setState(() {
      _items.removeWhere((e) => !picked.contains(_key(e)));
      for (final o in opts) {
        if (picked.contains(o.key) && !_items.any((e) => _key(e) == o.key)) {
          _items.add({...o.exam, if (o.sized) 'count': 25, 'days': null});
        }
      }
      _autoTitle(opts);
    });
  }

  Future<void> _save(List<_ExamOption> opts) async {
    if (_items.isEmpty) {
      showError(context, StateError(tr('Pick an exam')));
      return;
    }
    if (_days.isEmpty) {
      showError(context, StateError(tr('Pick at least one day of the week')));
      return;
    }
    final exams = <Map<String, dynamic>>[];
    for (final e in _items) {
      final days = (e['days'] as Set<int>?)?.where(_days.contains).toSet();
      if (days != null && days.isEmpty) {
        showError(
          context,
          StateError(tr('"{exam}" has no days left. Pick a day for it or remove it.', {'exam': _labelOf(e, opts)})),
        );
        return;
      }
      final count = (e['count'] as num?)?.toInt();
      exams.add({
        for (final k in ['kind', 'ref', 'title'])
          if (e[k] != null) k: e[k],
        'count': ?count,
        if (count != null) 'minutes': (count * 1.2).round().clamp(10, 120),
        if (days != null && days.length < _days.length) 'days': (days.toList()..sort()),
      });
    }
    final body = {
      'title': _title.text.trim().isEmpty ? _labelOf(_items.first, opts) : _title.text.trim(),
      'exams': exams,
      'exam': exams.first, // older servers
      'weekdays': (_days.toList()..sort()),
      'time': '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
      'offline': _offline,
      'post_missed': _postMissed && ref.read(socialProvider),
      if (widget.plan == null) 'announce': _announce && ref.read(socialProvider),
    };
    setState(() => _saving = true);
    try {
      final c = ref.read(schedulesProvider.notifier);
      widget.plan == null ? await c.create(body) : await c.save(widget.plan!.id, body);
      await StreakReminders.instance.askPermission();
      HapticFeedback.mediumImpact();
      if (_offline) {
        for (final e in exams) {
          unawaitedSave(e);
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// "Works offline": save what the plan launches, in the background.
  void unawaitedSave(Map<String, dynamic> exam) {
    final api = ref.read(examApiProvider);
    final kind = '${exam['kind']}';
    final r = '${exam['ref'] ?? ''}';
    final title = '${exam['title'] ?? r}';
    Future<void> job() async {
      switch (kind) {
        case 'group':
          if (!await OfflineLibrary.instance.has('group', r)) {
            await OfflineLibrary.instance.saveGroup(r, title, (n) => api.groupSample(r, n));
          }
        case 'subject':
          if (!await OfflinePacks.instance.has(r)) await OfflinePacks.instance.download(api, r);
        case 'server_preset':
          if (!await OfflineLibrary.instance.has('paper', 'preset:$r')) {
            await OfflineLibrary.instance.savePaper('preset:$r', title, await loadPlanExam(api, exam));
          }
        case 'pyq':
          if (!await OfflineLibrary.instance.has('paper', 'pyq:$r')) {
            await OfflineLibrary.instance.savePaper('pyq:$r', title, await api.pyqPaper(r));
          }
      }
    }

    job().catchError((Object e) => debugPrint('offline save for plan failed: $e'));
  }

  Widget _itemCard(Map<String, dynamic> e, List<_ExamOption> opts, ColorScheme cs) {
    final count = (e['count'] as num?)?.toInt();
    final days = e['days'] as Set<int>?;
    final planDays = _days.toList()..sort();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_labelOf(e, opts), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: tr('Remove'),
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() {
                    _items.remove(e);
                    _autoTitle(opts);
                  }),
                ),
              ],
            ),
            if (count != null)
              Row(
                children: [
                  SizedBox(width: 104, child: Text(tr('{n} questions', {'n': count}))),
                  Expanded(
                    child: Slider(
                      value: count.toDouble(),
                      min: 10,
                      max: 60,
                      divisions: 10,
                      label: '$count',
                      activeColor: count > 20 ? Brand.purple : null,
                      onChanged: (v) => setState(() => e['count'] = v.round()),
                    ),
                  ),
                ],
              ),
            if (planDays.length > 1) ...[
              Text(
                days == null ? tr('On every plan day') : tr('On these days'),
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final d in planDays)
                    FilterChip(
                      label: Text(DateFormat.E().format(DateTime(2024, 1, 1 + d))),
                      selected: days == null || days.contains(d),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (on) => setState(() {
                        final s = <int>{...(days ?? _days)};
                        on ? s.add(d) : s.remove(d);
                        e['days'] = s.containsAll(_days) ? null : s;
                      }),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final opts = _options();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.plan == null ? tr('Schedule exams') : tr('Edit schedule')),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => _save(opts),
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr('Save')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(tr('Exams'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final e in _items) _itemCard(e, opts, cs),
          OutlinedButton.icon(
            onPressed: () => _addExams(opts),
            icon: Icon(_items.isEmpty ? Icons.quiz_outlined : Icons.add_rounded),
            label: Text(_items.isEmpty ? tr('Pick exams') : tr('Add or remove exams')),
          ),
          const SizedBox(height: 6),
          Text(
            tr('Answer more than 20 questions on a scheduled day (all its exams count) for a purple day 💜'),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            maxLength: 120,
            decoration: InputDecoration(labelText: tr('Name')),
            onChanged: (_) => _titleEdited = true,
          ),
          const SizedBox(height: 8),
          Text(tr('Days'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var d = 0; d < 7; d++)
                FilterChip(
                  label: Text(DateFormat.E().format(DateTime(2024, 1, 1 + d))),
                  selected: _days.contains(d),
                  showCheckmark: false,
                  onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(onPressed: () => setState(() => _days = {0, 1, 2, 3, 4, 5, 6}), child: Text(tr('Every day'))),
              TextButton(onPressed: () => setState(() => _days = {0, 1, 2, 3, 4}), child: Text(tr('Weekdays'))),
              TextButton(onPressed: () => setState(() => _days = {5, 6}), child: Text(tr('Weekends'))),
            ],
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.schedule_rounded),
              title: Text(_time.format(context), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(tr('Reminder time')),
              onTap: () async {
                final t = await showTimePicker(context: context, initialTime: _time);
                if (t != null) setState(() => _time = t);
              },
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            value: _offline,
            onChanged: (v) => setState(() => _offline = v),
            title: Text(tr('Works offline')),
            subtitle: Text(tr('Saves the questions on this phone')),
          ),
          if (ref.watch(socialProvider))
            SwitchListTile(
              value: _postMissed,
              onChanged: (v) => setState(() => _postMissed = v),
              title: Text(tr('Post "Delayed" when I miss a day')),
              subtitle: Text(tr('A motivating post on your feed, so friends can cheer you on')),
            ),
          if (widget.plan == null && ref.watch(socialProvider))
            SwitchListTile(
              value: _announce,
              onChanged: (v) => setState(() => _announce = v),
              title: Text(tr('Announce on the feed')),
              subtitle: Text(tr('Tell your friends about the plan')),
            ),
        ],
      ),
    );
  }
}

/// After an attempt that made today purple.
Future<void> showPurpleCelebration(BuildContext context, PurpleUpdate u) async {
  HapticFeedback.heavyImpact();
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.local_fire_department_rounded, color: Brand.purple, size: 56),
      title: Text(u.current == 1 ? tr('Purple day! 💜') : tr('{n} purple days in a row! 💜', {'n': u.current})),
      content: Text(
        u.freezeEarned
            ? tr('{q} questions on a scheduled day. You earned a streak freeze too ❄️', {'q': u.todayQuestions})
            : tr('{q} questions on a scheduled day. Keep showing up!', {'q': u.todayQuestions}),
        textAlign: TextAlign.center,
      ),
      actions: [FilledButton(style: compactButton, onPressed: () => Navigator.pop(c), child: Text(tr('Nice!')))],
    ),
  );
}

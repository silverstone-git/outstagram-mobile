import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/study_only.dart';
import '../../core/ui/bouncer.dart';
import '../account/account_api.dart' show socialProvider;
import '../../core/ui/avatar.dart';
import '../../core/ui/feedback.dart';
import '../exams/exams_home_screen.dart' show compactButton;
import '../i18n/languages.dart' show prefsProvider;
import '../streak/streak_reminders.dart';
import 'focus_api.dart';
import 'focus_timer.dart';
import 'package:outstagram/core/l10n/tr.dart';

String mmss(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// "1 h 05 min" / "45 min".
String fmtMinutes(int m) => m < 60
    ? tr('{m} min', {'m': m})
    : m % 60 == 0
    ? tr('{h} h', {'h': m ~/ 60})
    : tr('{h} h {m} min', {'h': m ~/ 60, 'm': (m % 60).toString().padLeft(2, '0')});

/// `/focus`: the study timer (OUTSTAGRAM_TODO S1-S3) with today's stats and the way to the leaderboards.
class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key});

  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen> with WidgetsBindingObserver {
  Timer? _repaint;
  bool _onTime = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repaint = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted && ref.read(focusTimerProvider).running) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final t = ref.read(focusTimerProvider.notifier);
      t.onFinished = _finished;
      t.check();
      unawaited(t.sync());
      unawaited(_checkAlarms());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _repaint?.cancel();
    final t = ref.read(focusTimerProvider.notifier);
    if (t.onFinished == _finished) t.onFinished = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      ref.read(focusTimerProvider.notifier).check();
      unawaited(_checkAlarms());
    }
  }

  Future<void> _checkAlarms() async {
    final ok = await StreakReminders.instance.canAlarmOnTime();
    if (mounted && ok != _onTime) setState(() => _onTime = ok);
  }

  void _finished(FocusKind finished, FocusKind next) {
    if (!mounted) return;
    final settings = ref.read(focusTimerProvider.notifier).settings;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('focus-finished'),
        icon: Icon(finished == FocusKind.focus ? Icons.celebration_rounded : Icons.alarm_rounded),
        title: Text(finished == FocusKind.focus ? tr('Focus block done') : tr('Break is over')),
        content: Text(
          finished == FocusKind.focus
              ? tr('Nice work. Take a {m}-minute break?', {'m': settings.minutesFor(next)})
              : tr('Ready for the next {m}-minute focus block?', {'m': settings.focus}),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Later'))),
          FilledButton(
            style: compactButton,
            onPressed: () {
              Navigator.pop(c);
              ref.read(focusTimerProvider.notifier).start(next);
            },
            child: Text(tr('Start')),
          ),
        ],
      ),
    );
  }

  Future<void> _longerBreak() async {
    final r = await showModalBottomSheet<(int, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _LongerBreakSheet(),
    );
    if (r != null) await ref.read(focusTimerProvider.notifier).start(FocusKind.custom, minutes: r.$1, label: r.$2);
  }

  Future<void> _settings() async {
    final t = ref.read(focusTimerProvider.notifier);
    final s = await showModalBottomSheet<FocusSettings>(
      context: context,
      showDragHandle: true,
      builder: (_) => _SettingsSheet(initial: t.settings),
    );
    if (s != null) {
      await t.saveSettings(s);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = ref.watch(focusTimerProvider);
    final timer = ref.read(focusTimerProvider.notifier);
    final settings = timer.settings;
    final now = DateTime.now();
    final kind = st.kind ?? st.next;
    final total = Duration(minutes: st.idle ? settings.minutesFor(kind) : st.minutes);
    final left = st.idle ? total : st.remaining(now);
    final progress = total.inSeconds == 0 ? 0.0 : 1 - left.inSeconds / total.inSeconds;
    final guest = ref.watch(studyOnlyProvider); // no account: the timer just runs on the phone
    final stats = guest ? null : ref.watch(focusStatsProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Study timer')),
        actions: [
          if (ref.watch(socialProvider))
            IconButton(
              key: const Key('focus-leaderboard'),
              tooltip: tr('Leaderboard'),
              icon: const Icon(Icons.leaderboard_outlined),
              onPressed: () => context.push('/focus/leaderboard'),
            ),
          IconButton(
            key: const Key('focus-settings'),
            tooltip: tr('Timer settings'),
            icon: const Icon(Icons.tune_rounded),
            onPressed: _settings,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await timer.sync();
          if (!guest) ref.invalidate(focusStatsProvider);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (!_onTime)
              Card(
                key: const Key('focus-exact-alarms'),
                child: ListTile(
                  leading: Icon(Icons.alarm_off_rounded, color: cs.error),
                  title: Text(tr('Alarms may ring late')),
                  subtitle: Text(tr('Allow alarms so the timer rings on time with the app closed.')),
                  trailing: TextButton(
                    onPressed: () async {
                      await StreakReminders.instance.askAlarmPermission();
                      await _checkAlarms();
                    },
                    child: Text(tr('Allow')),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Center(
              child: SizedBox.square(
                dimension: 250,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CircularProgressIndicator(
                      value: progress.clamp(0.0, 1.0),
                      strokeWidth: 12,
                      strokeCap: StrokeCap.round,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: kind == FocusKind.focus ? cs.primary : cs.tertiary,
                    ),
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            focusTitle(kind, st.label),
                            style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            child: Text(
                              mmss(left),
                              key: const Key('focus-clock'),
                              style: const TextStyle(
                                fontSize: 56,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            st.paused
                                ? tr('Paused')
                                : tr('Block {n} of {m}', {
                                    'n': (st.done % settings.longEvery) + 1,
                                    'm': settings.longEvery,
                                  }),
                            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (st.idle) ...[
              FilledButton.icon(
                key: const Key('focus-start'),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(
                  tr('Start {what} ({m} min)', {'what': focusTitle(kind, null), 'm': settings.minutesFor(kind)}),
                ),
                onPressed: () => timer.start(kind),
              ),
              if (kind != FocusKind.focus) TextButton(onPressed: timer.skipNext, child: Text(tr('Skip the break'))),
            ] else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('focus-pause'),
                      icon: Icon(st.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                      label: FittedBox(child: Text(st.paused ? tr('Resume') : tr('Pause'), maxLines: 1)),
                      onPressed: st.paused ? timer.resume : timer.pause,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('focus-stop'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                      icon: const Icon(Icons.stop_rounded),
                      label: FittedBox(child: Text(tr('Stop'), maxLines: 1)),
                      onPressed: timer.stop,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('focus-longer-break'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.free_breakfast_outlined),
              label: Text(tr('Take a longer break')),
              onPressed: _longerBreak,
            ),
            const SizedBox(height: 20),
            ?stats?.when(
              data: (s) => _StatsCard(stats: s),
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_rounded),
                  title: Text(tr('Stats need the internet')),
                  subtitle: Text(tr('Your blocks are saved on the phone and upload later.')),
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (!guest) const _PrivacySwitch(),
          ],
        ),
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.stats});
  final FocusStats stats;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final top = stats.days.fold<int>(1, (m, d) => d.focusMinutes > m ? d.focusMinutes : m);
    Widget tile(String v, String l) => Expanded(
      child: Column(
        children: [
          FittedBox(
            child: Text(v, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 2),
          Text(
            l,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ),
    );
    return Card(
      key: const Key('focus-stats'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                tile(fmtMinutes(stats.today.focusMinutes), tr('Focus today')),
                tile('${stats.today.sessions}', tr('Blocks today')),
                tile('${stats.streakDays}', tr('Days in a row')),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              tr('Last 7 days: {t}', {'t': fmtMinutes(stats.weekMinutes)}),
              style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 90,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final d in stats.days.length > 7 ? stats.days.sublist(stats.days.length - 7) : stats.days)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: 4 + 60 * d.focusMinutes / top,
                              decoration: BoxDecoration(
                                color: d.focusMinutes > 0 ? cs.primary : cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              MaterialLocalizations.of(context).narrowWeekdays[d.day.weekday % 7],
                              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `stats_private`: off every leaderboard (the server keeps you on your own view only).
class _PrivacySwitch extends ConsumerWidget {
  const _PrivacySwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(socialProvider)) return const SizedBox.shrink(); // no leaderboards to hide from
    final on = ref.watch(prefsProvider)['stats_private'] == true;
    return SwitchListTile(
      key: const Key('focus-private'),
      secondary: const Icon(Icons.visibility_off_outlined),
      title: Text(tr('Keep my stats private')),
      subtitle: Text(tr('Hide my study time and path progress from leaderboards')),
      value: on,
      onChanged: (v) async {
        try {
          await ref.read(prefsProvider.notifier).save({'stats_private': v ? true : null});
        } catch (e) {
          if (context.mounted) showError(context, e);
        }
      },
    );
  }
}

class _LongerBreakSheet extends StatefulWidget {
  const _LongerBreakSheet();

  @override
  State<_LongerBreakSheet> createState() => _LongerBreakSheetState();
}

class _LongerBreakSheetState extends State<_LongerBreakSheet> {
  static const _choices = [20, 30, 45, 60, 90, 120, 180];
  int _minutes = 30;
  final _label = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Take a longer break'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Lunch, travel, a nap: it is logged as a break, and an alarm rings when it ends.')),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in _choices)
                ChoiceChip(
                  key: Key('break-$m'),
                  label: Text(fmtMinutes(m)),
                  selected: _minutes == m,
                  onSelected: (_) => setState(() => _minutes = m),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('break-label'),
            controller: _label,
            maxLength: 60,
            decoration: InputDecoration(labelText: tr('What for? (optional)'), hintText: tr('Lunch')),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('break-start'),
            onPressed: () => Navigator.pop(context, (_minutes, _label.text)),
            child: Text(tr('Start a {t} break', {'t': fmtMinutes(_minutes)})),
          ),
        ],
      ),
    );
  }
}

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet({required this.initial});
  final FocusSettings initial;

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late FocusSettings _s = widget.initial;

  Widget _row(String label, int value, int min, int max, int step, ValueChanged<int> on, {String unit = 'min'}) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          onPressed: value - step < min ? null : () => on(value - step),
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 64,
          child: Text(unit == 'min' ? tr('{m} min', {'m': value}) : '$value', textAlign: TextAlign.center),
        ),
        IconButton(
          onPressed: value + step > max ? null : () => on(value + step),
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Timer settings'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          _row(tr('Focus block'), _s.focus, 5, 120, 5, (v) => setState(() => _s = _s.copyWith(focus: v))),
          _row(tr('Short break'), _s.short, 1, 30, 1, (v) => setState(() => _s = _s.copyWith(short: v))),
          _row(tr('Long break'), _s.long, 5, 60, 5, (v) => setState(() => _s = _s.copyWith(long: v))),
          _row(
            tr('Long break after every'),
            _s.longEvery,
            2,
            8,
            1,
            (v) => setState(() => _s = _s.copyWith(longEvery: v)),
            unit: 'blocks',
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: () => Navigator.pop(context, _s), child: Text(tr('Save'))),
          ),
        ],
      ),
    );
  }
}

/// `/focus/leaderboard`: focus minutes (last 7 days) and learning-path progress on your exam track (S4, S5).
class FocusLeaderboardScreen extends ConsumerStatefulWidget {
  const FocusLeaderboardScreen({super.key});

  @override
  ConsumerState<FocusLeaderboardScreen> createState() => _FocusLeaderboardScreenState();
}

class _FocusLeaderboardScreenState extends ConsumerState<FocusLeaderboardScreen> {
  String _scope = 'following';

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Leaderboard')),
          bottom: TabBar(
            tabs: [
              Tab(text: tr('Study time')),
              Tab(text: tr('Path progress')),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'following', label: Text(tr('Following'))),
                  ButtonSegment(value: 'everyone', label: Text(tr('Everyone'))),
                ],
                selected: {_scope},
                onSelectionChanged: (s) => setState(() => _scope = s.first),
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _BoardList(
                    key: ValueKey('focus-$_scope'),
                    everyone: _scope == 'everyone',
                    value: ref.watch(focusBoardProvider(_scope)),
                    onRefresh: () async => ref.invalidate(focusBoardProvider(_scope)),
                    header: tr('Focus time in the last 7 days'),
                    valueText: (r) => fmtMinutes(r.value),
                    detailText: (r) => r.detail == 1 ? tr('1 block') : tr('{n} blocks', {'n': r.detail}),
                  ),
                  _BoardList(
                    key: ValueKey('path-$_scope'),
                    everyone: _scope == 'everyone',
                    value: ref.watch(pathBoardProvider(_scope)),
                    onRefresh: () async => ref.invalidate(pathBoardProvider(_scope)),
                    header: tr('Students on your exam track, by stars on the learning path'),
                    valueText: (r) => tr('{n} ★', {'n': r.value}),
                    detailText: (r) => r.detail == 1 ? tr('1 chapter done') : tr('{n} chapters done', {'n': r.detail}),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BoardList extends StatelessWidget {
  const _BoardList({
    super.key,
    required this.value,
    required this.onRefresh,
    required this.header,
    required this.valueText,
    required this.detailText,
    this.everyone = false,
  });

  final AsyncValue<Board> value;
  final Future<void> Function() onRefresh;
  final String header;
  final String Function(BoardRow) valueText;
  final String Function(BoardRow) detailText;
  final bool everyone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return value.when(
      loading: () => const Bouncer(),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(tr('Could not load the leaderboard. Pull to retry.'), textAlign: TextAlign.center),
        ),
      ),
      data: (b) => RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(header, style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            if (b.private)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.visibility_off_outlined),
                  title: Text(tr('Your stats are private')),
                  subtitle: Text(tr('Others don\'t see you here. Change it on the timer screen.')),
                ),
              ),
            if (b.rows.where((r) => !r.isYou).isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  everyone
                      ? tr('Nobody else on this board yet.')
                      : tr('Nobody else here yet. Follow friends to compare.'),
                  textAlign: TextAlign.center,
                ),
              ),
            for (final r in b.rows) _row(context, r),
            if (b.you != null && !b.rows.any((r) => r.isYou)) ...[const Divider(), _row(context, b.you!)],
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, BoardRow r) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: Key('board-${r.username}'),
      color: r.isYou ? cs.primaryContainer.withValues(alpha: 0.35) : null,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              child: Text(
                '${r.rank}',
                style: const TextStyle(fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 8),
            Avatar(name: r.name, url: r.avatarUrl),
          ],
        ),
        title: Text(r.isYou ? tr('{name} (you)', {'name': r.name}) : r.name, overflow: TextOverflow.ellipsis),
        subtitle: Text(detailText(r)),
        trailing: Text(valueText(r), style: const TextStyle(fontWeight: FontWeight.w700)),
        onTap: r.isYou ? null : () => context.push('/u/${Uri.encodeComponent(r.username)}'),
      ),
    );
  }
}

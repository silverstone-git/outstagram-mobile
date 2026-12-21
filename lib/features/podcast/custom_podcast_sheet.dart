// Custom podcast (docs/podcast.md §1, P2; Pro / Contributor): pick the source (all my mistakes or chosen topics),
// the period and the length. The server checks the plan (Free -> 402 upgrade sheet, daily count -> 429) and clamps
// the length to the plan's max (Pro 10 min, Contributor 30 min).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:outstagram/core/l10n/tr.dart';

import '../../core/ui/feedback.dart';
import 'podcast_api.dart';
import 'podcast_models.dart';

const customPodcastDays = [7, 30, 90];
const customPodcastMinutes = [5, 10, 20, 30];

/// Opens the sheet; returns the new podcast (ready to turn into audio) or null.
Future<PodcastInfo?> showCustomPodcastSheet(BuildContext context) => showModalBottomSheet<PodcastInfo>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => const _CustomSheet(),
);

final podcastTopicsProvider = FutureProvider.autoDispose.family<List<MissedTopic>, int>(
  (ref, days) => ref.watch(podcastApiProvider).topics(days: days),
);

class _CustomSheet extends ConsumerStatefulWidget {
  const _CustomSheet();

  @override
  ConsumerState<_CustomSheet> createState() => _CustomSheetState();
}

class _CustomSheetState extends ConsumerState<_CustomSheet> {
  bool _topics = false;
  int _days = 30;
  int _minutes = 10;
  final _chosen = <String>{};
  bool _busy = false;
  String? _message;

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final info = await ref
          .read(podcastApiProvider)
          .custom(source: _topics ? 'topics' : 'mistakes', topics: _chosen.toList(), days: _days, minutes: _minutes);
      if (mounted) Navigator.of(context).pop(info);
    } on RecapNotReady catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final topics = _topics ? ref.watch(podcastTopicsProvider(_days)) : null;
    final ok = !_busy && (!_topics || _chosen.isNotEmpty);
    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(t, style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('New podcast'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 4),
            Text(
              tr('Made from the questions you missed, with their explanations.'),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            label(tr('What should it cover?')),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('custom-source-mistakes'),
                  label: Text(tr('All my mistakes')),
                  selected: !_topics,
                  onSelected: (_) => setState(() => _topics = false),
                ),
                ChoiceChip(
                  key: const Key('custom-source-topics'),
                  label: Text(tr('Topics I choose')),
                  selected: _topics,
                  onSelected: (_) => setState(() => _topics = true),
                ),
              ],
            ),
            if (topics != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: topics.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Text('$e', style: TextStyle(color: cs.error)),
                  data: (list) => list.isEmpty
                      ? Text(tr('No missed questions in this period.'), style: TextStyle(color: cs.onSurfaceVariant))
                      : Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final t in list)
                              FilterChip(
                                key: Key('custom-topic-${t.topic}'),
                                label: Text(tr('{topic} ({n})', {'topic': t.topic, 'n': t.missed})),
                                selected: _chosen.contains(t.topic),
                                onSelected: (v) => setState(() => v ? _chosen.add(t.topic) : _chosen.remove(t.topic)),
                              ),
                          ],
                        ),
                ),
              ),
            label(tr('From the last')),
            Wrap(
              spacing: 8,
              children: [
                for (final d in customPodcastDays)
                  ChoiceChip(
                    key: Key('custom-days-$d'),
                    label: Text(tr('{n} days', {'n': d})),
                    selected: _days == d,
                    onSelected: (_) => setState(() {
                      _days = d;
                      _chosen.clear();
                    }),
                  ),
              ],
            ),
            label(tr('Length')),
            Wrap(
              spacing: 8,
              children: [
                for (final m in customPodcastMinutes)
                  ChoiceChip(
                    key: Key('custom-minutes-$m'),
                    label: Text(tr('{n} min', {'n': m})),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tr('Pro: 3 a day, up to 10 minutes. Contributor: 10 a day, up to 30 minutes.'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!, key: const Key('custom-message'), style: TextStyle(color: cs.error)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('custom-create'),
              onPressed: ok ? _create : null,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(tr('Make my podcast')),
            ),
          ],
        ),
      ),
    );
  }
}

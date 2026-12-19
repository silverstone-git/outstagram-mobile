// /podcast: the Weekly Recap (docs/podcast.md §1). Fetches this week's script, turns it into audio on the phone
// (progress bar), plays it with the screen off (chapters = topics, lock-screen previous/next), keeps a small library
// of saved episodes, and offers the script as text for phones without a voice (§5b).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:outstagram/core/l10n/tr.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/platform.dart';
import '../../core/ui/feedback.dart';
import 'podcast_api.dart';
import 'podcast_builder.dart';
import 'podcast_models.dart';
import 'podcast_player.dart';

class PodcastScreen extends ConsumerStatefulWidget {
  const PodcastScreen({super.key});

  @override
  ConsumerState<PodcastScreen> createState() => _PodcastScreenState();
}

class _PodcastScreenState extends ConsumerState<PodcastScreen> {
  PodcastInfo? _info;
  RecapNotReady? _notReady;
  Object? _error;
  bool _loading = true;
  Episode? _episode;
  double? _progress; // building
  bool _noVoice = false;
  List<Episode> _library = const [];
  PodcastBuilder? _builder;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _builder?.stop();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
      _notReady = null;
    });
    final lib = await EpisodeStore.list();
    try {
      final info = await ref.read(podcastApiProvider).weekly(refresh: refresh);
      final ep = await EpisodeStore.get(info.id);
      // a rebuilt script (refresh) makes the saved audio stale
      final stale = refresh && ep != null;
      if (stale) await EpisodeStore.delete(info.id);
      if (!mounted) return;
      setState(() {
        _info = info;
        _episode = stale ? null : ep;
        _library = lib.where((e) => e.id != info.id).toList();
      });
    } on RecapNotReady catch (e) {
      if (mounted) {
        setState(() {
          _notReady = e;
          _library = lib;
        });
      }
    } catch (e) {
      // offline: the saved episodes still play
      if (mounted) {
        setState(() {
          _error = e;
          _library = lib;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _make() async {
    final info = _info;
    if (info?.script == null) return;
    setState(() {
      _progress = 0;
      _noVoice = false;
    });
    final b = _builder = PodcastBuilder();
    try {
      final ep = await b.build(info!, introTitle: tr('Intro'), outroTitle: tr('Wrap-up'),
          onProgress: (p) => mounted ? setState(() => _progress = p) : null);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _episode = ep);
      await ref.read(podcastPlayerProvider).open(ep);
    } on NoVoiceException {
      if (mounted) setState(() => _noVoice = true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _text() async {
    final info = _info;
    if (info == null) return;
    try {
      final body = await ref.read(podcastApiProvider).text(info.id);
      final name = 'outstagram-recap-${info.weekStart ?? info.id}.txt';
      final saved = await saveToDownloads(name, utf8.encode(body), 'text/plain');
      if (!mounted) return;
      if (saved) {
        HapticFeedback.mediumImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Saved to Downloads/{name}', {'name': name})), persist: false),
        );
      } else {
        final f = File('${(await getTemporaryDirectory()).path}/$name');
        await f.writeAsString(body);
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'text/plain')]));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete(Episode e) async {
    final player = ref.read(podcastPlayerProvider);
    if (player.isOpen(e)) await player.close();
    await EpisodeStore.delete(e.id);
    if (!mounted) return;
    setState(() {
      if (_episode?.id == e.id) _episode = null;
      _library = _library.where((x) => x.id != e.id).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final info = _info;
    final script = info?.script;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Weekly recap')),
        actions: [
          if (script != null)
            PopupMenuButton<String>(
              key: const Key('podcast-menu'),
              onSelected: (v) => v == 'text' ? _text() : _load(refresh: true),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'text', child: Text(tr('Save as text'))),
                PopupMenuItem(value: 'refresh', enabled: _progress == null,
                    child: Text(tr('Rebuild with my latest answers'))),
              ],
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (_loading)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else if (_notReady != null)
              _Message(
                icon: Icons.hourglass_bottom_rounded,
                title: tr('Your recap is not ready yet'),
                body: _notReady!.code == 'cold_start'
                    ? tr('Answer at least {needed} questions this week ({answered} so far) and your recap will be ready.',
                        {'needed': _notReady!.needed, 'answered': _notReady!.answered})
                    : tr('No missed questions with a stored explanation this week. Nice work!'),
              )
            else if (_error != null && _episode == null)
              _Message(icon: Icons.cloud_off_rounded, title: tr("Couldn't load this week's recap"),
                  body: tr('Your saved episodes below still play offline. Pull down to try again.'))
            else if (_episode != null)
              _PlayerCard(episode: _episode!)
            else if (script != null)
              _MakeCard(
                script: script,
                progress: _progress,
                noVoice: _noVoice,
                onMake: _progress == null ? _make : null,
                onText: _text,
              ),
            if (_library.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(tr('Saved episodes'), style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              for (final e in _library)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.podcasts_rounded),
                    title: Text(e.title),
                    subtitle: Text('${e.weekStart ?? ''} · ${_mins(e.seconds)} · ${_mb(e.bytes)}'),
                    onTap: () => setState(() {
                      _episode = e;
                      ref.read(podcastPlayerProvider).open(e);
                    }),
                    trailing: IconButton(
                      tooltip: tr('Delete'),
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => _delete(e),
                    ),
                  ),
                ),
            ],
            if (_episode != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('podcast-delete'),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: Text(tr('Delete this episode ({size})', {'size': _mb(_episode!.bytes)})),
                  onPressed: () => _delete(_episode!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _mins(double s) => tr('{n} min', {'n': (s / 60).round().clamp(1, 999)});
String _mb(int b) => '${(b / 1e6).toStringAsFixed(1)} MB';

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(children: [
          Icon(icon, size: 40, color: cs.primary),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 8),
          Text(body, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

class _MakeCard extends StatelessWidget {
  const _MakeCard({required this.script, required this.progress, required this.noVoice, this.onMake, required this.onText});
  final PodcastScript script;
  final double? progress;
  final bool noVoice;
  final VoidCallback? onMake;
  final VoidCallback onText;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final topics = script.segments.where((s) => s.kind == 'topic').length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.podcasts_rounded, color: cs.primary, size: 32),
            const SizedBox(width: 12),
            Expanded(child: Text(script.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
          ]),
          const SizedBox(height: 12),
          Text(tr('About {min} · {q} questions you missed · {t} topics',
              {'min': _mins(script.estSeconds.toDouble()), 'q': script.questions, 't': topics})),
          const SizedBox(height: 4),
          Text(tr('Made on your phone and saved, so it plays offline with the screen off.'),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 16),
          if (noVoice) ...[
            Text(
              tr("This phone has no offline voice for this language. Install the voice in Settings → Text-to-speech "
                  "(Google), or read the recap as text."),
              style: TextStyle(color: cs.error),
            ),
            const SizedBox(height: 12),
          ],
          if (progress != null) ...[
            LinearProgressIndicator(value: progress, key: const Key('podcast-progress')),
            const SizedBox(height: 8),
            Text(tr('Making the audio… {p}%', {'p': (progress! * 100).round()})),
          ] else
            FilledButton.icon(
              key: const Key('podcast-make'),
              onPressed: onMake,
              icon: const Icon(Icons.graphic_eq_rounded),
              label: Text(tr('Make the audio')),
            ),
          const SizedBox(height: 8),
          TextButton.icon(onPressed: onText, icon: const Icon(Icons.notes_rounded), label: Text(tr('Read as text'))),
        ]),
      ),
    );
  }
}

class _PlayerCard extends ConsumerWidget {
  const _PlayerCard({required this.episode});
  final Episode episode;

  static const _speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final pp = ref.watch(podcastPlayerProvider);
    final player = pp.player;
    final open = pp.isOpen(episode);
    return StreamBuilder<int?>(
      stream: player.currentIndexStream,
      builder: (context, idxSnap) {
        final idx = open ? (idxSnap.data ?? 0) : -1;
        final ch = idx >= 0 && idx < episode.chapters.length ? episode.chapters[idx] : null;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(episode.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                const SizedBox(height: 4),
                Text(ch?.title ?? tr('{n} chapters · {min}', {'n': episode.chapters.length, 'min': _mins(episode.seconds)}),
                    style: TextStyle(color: cs.primary)),
                const SizedBox(height: 8),
                StreamBuilder<Duration>(
                  stream: player.positionStream,
                  builder: (context, posSnap) {
                    final total = player.duration ?? Duration.zero;
                    final pos = open ? (posSnap.data ?? Duration.zero) : Duration.zero;
                    final max = total.inMilliseconds.toDouble();
                    return Column(children: [
                      Slider(
                        value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
                        max: max <= 0 ? 1 : max,
                        onChanged: open && max > 0 ? (v) => player.seek(Duration(milliseconds: v.round())) : null,
                      ),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(_clock(pos), style: const TextStyle(fontSize: 12)),
                        Text(_clock(total), style: const TextStyle(fontSize: 12)),
                      ]),
                    ]);
                  },
                ),
                StreamBuilder<PlayerState>(
                  stream: player.playerStateStream,
                  builder: (context, st) {
                    final playing = open && (st.data?.playing ?? false);
                    final finished = open && st.data?.processingState == ProcessingState.completed;
                    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton(
                        key: const Key('podcast-prev'),
                        tooltip: tr('Previous topic'),
                        iconSize: 32,
                        onPressed: open && idx > 0 ? player.seekToPrevious : null,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        key: const Key('podcast-play'),
                        tooltip: playing ? tr('Pause') : tr('Play'),
                        iconSize: 40,
                        onPressed: () async {
                          if (!open) return pp.open(episode);
                          if (finished) return pp.open(episode, chapter: 0);
                          playing ? player.pause() : player.play();
                        },
                        icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: const Key('podcast-next'),
                        tooltip: tr('Next topic'),
                        iconSize: 32,
                        onPressed: open && idx < episode.chapters.length - 1 ? player.seekToNext : null,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                    ]);
                  },
                ),
                StreamBuilder<double>(
                  stream: player.speedStream,
                  builder: (context, sp) => Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      for (final s in _speeds)
                        ChoiceChip(
                          label: Text('${s}x'.replaceAll('.0x', 'x')),
                          selected: (sp.data ?? 1.0) == s,
                          onSelected: (_) => player.setSpeed(s),
                        ),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, c) in episode.chapters.indexed)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              color: i == idx ? cs.primaryContainer : null,
              child: ExpansionTile(
                key: PageStorageKey('ch-${episode.id}-$i'),
                initiallyExpanded: i == idx,
                leading: IconButton(
                  tooltip: tr('Play'),
                  icon: Icon(i == idx ? Icons.graphic_eq_rounded : Icons.play_circle_outline_rounded),
                  onPressed: () => pp.open(episode, chapter: i),
                ),
                title: Text(c.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(_clock(Duration(milliseconds: (c.seconds * 1000).round()))),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  for (final t in c.readAlong.where((t) => t.trim().isNotEmpty))
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: SelectableText(t)),
                ],
              ),
            ),
        ]);
      },
    );
  }
}

String _clock(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

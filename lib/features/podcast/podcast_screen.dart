// /podcast: the Weekly Recap (docs/podcast.md §1). Fetches this week's script, turns it into audio on the phone
// (progress bar), plays it with the screen off (chapters = topics, lock-screen previous/next), keeps a small library
// of saved episodes, and offers the script as text for phones without a voice (§5b).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:outstagram/core/l10n/tr.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../core/platform.dart';
import '../../core/ui/math_text.dart';
import '../tutor/tutor_markdown.dart';
import '../../core/ui/feedback.dart';
import 'custom_podcast_sheet.dart';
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
  List<PodcastDraft> _drafts = const [];
  PodcastBuilder? _builder;
  String? _upgrading; // id of the script the server is making deeper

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
    _loadDrafts(lib);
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
      _upgrade(info);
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

  /// Contributor: fetch the deeper script while the student looks at the card. Making the audio first is fine: the
  /// deeper version is only swapped in while there is no audio and none is being made.
  Future<void> _upgrade(PodcastInfo info) async {
    if (!info.canUpgrade || _episode != null || _upgrading != null) return;
    setState(() => _upgrading = info.id);
    try {
      final better = await ref.read(podcastApiProvider).upgrade(info.id);
      if (!mounted || better.script == null) return;
      if (_info?.id == info.id && _episode == null && _progress == null) setState(() => _info = better);
    } catch (_) {
      // the script on screen is already a good one
    } finally {
      if (mounted) setState(() => _upgrading = null);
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
      final ep = await b.build(
        info!,
        introTitle: tr('Intro'),
        outroTitle: tr('Wrap-up'),
        onProgress: (p) => mounted ? setState(() => _progress = p) : null,
      );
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

  Future<void> _loadDrafts(List<Episode> lib) async {
    try {
      final d = await ref.read(podcastApiProvider).drafts(saved: {for (final e in lib) e.id});
      if (mounted) setState(() => _drafts = d);
    } catch (_) {
      // offline: no drafts list, the saved episodes still play
    }
  }

  Future<void> _openDraft(PodcastDraft d) async {
    try {
      final info = await ref.read(podcastApiProvider).get(d.id);
      if (!mounted) return;
      setState(() {
        if (_episode != null && !_library.any((e) => e.id == _episode!.id)) _library = [_episode!, ..._library];
        _info = info;
        _episode = null;
        _notReady = null;
        _error = null;
        _drafts = _drafts.where((x) => x.id != d.id).toList();
      });
      _upgrade(info);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _custom() async {
    final info = await showCustomPodcastSheet(context);
    if (info == null || !mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      // the weekly recap's saved episode stays in the library
      if (_episode != null && !_library.any((e) => e.id == _episode!.id)) _library = [_episode!, ..._library];
      _info = info;
      _episode = null;
      _notReady = null;
      _error = null;
    });
    _upgrade(info);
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('Saved to Downloads/{name}', {'name': name})), persist: false));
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
          IconButton(
            key: const Key('podcast-custom'),
            tooltip: tr('New podcast'),
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: _progress == null ? _custom : null,
          ),
          if (script != null)
            PopupMenuButton<String>(
              key: const Key('podcast-menu'),
              onSelected: (v) => v == 'text' ? _text() : _load(refresh: true),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'text', child: Text(tr('Save as text'))),
                PopupMenuItem(
                  value: 'refresh',
                  enabled: _progress == null,
                  child: Text(tr('Rebuild with my latest answers')),
                ),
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
              const _Waiting()
            else if (_episode != null)
              _PlayerCard(episode: _episode!)
            else if (_notReady != null)
              _Message(
                icon: Icons.hourglass_bottom_rounded,
                title: tr('Your recap is not ready yet'),
                body: _notReady!.code == 'cold_start'
                    ? tr(
                        'Answer at least {needed} questions this week ({answered} so far) and your recap will be ready.',
                        {'needed': _notReady!.needed, 'answered': _notReady!.answered},
                      )
                    : tr('No missed questions with a stored explanation this week. Nice work!'),
              )
            else if (_error != null && _episode == null)
              _Message(
                icon: Icons.cloud_off_rounded,
                title: tr("Couldn't load this week's recap"),
                body: tr('Your saved episodes below still play offline. Pull down to try again.'),
              )
            else if (script != null)
              _MakeCard(
                script: script,
                progress: _progress,
                noVoice: _noVoice,
                upgrading: _upgrading != null && _upgrading == info?.id,
                onMake: _progress == null ? _make : null,
                onText: _text,
              ),
            if (_drafts.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(
                tr('Not made into audio yet'),
                style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              for (final d in _drafts)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: Key('podcast-draft-${d.id}'),
                    leading: const Icon(Icons.graphic_eq_rounded),
                    title: Text(d.title),
                    subtitle: Text(tr('About {m}', {'m': _mins(d.seconds)})),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openDraft(d),
                  ),
                ),
            ],
            if (_library.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(
                tr('Saved episodes'),
                style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              for (final e in _library)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.podcasts_rounded),
                    title: Text(e.title),
                    subtitle: Text(
                      [e.weekStart ?? '', _mins(e.seconds), _mb(e.bytes)].where((x) => x.isNotEmpty).join(' · '),
                    ),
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
                  style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant),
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
        child: Column(
          children: [
            Icon(icon, size: 40, color: cs.primary),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

// --- design pieces ---------------------------------------------------------------------------------------------
// The podcast's look: a teal→blue cover tile (its own identity next to the green daily review and the purple streak),
// dark cards with a soft brand tint, and no bright fills behind text (the neon green is for accents and the play button).

/// The square cover art: a gradient tile with the podcast mark (an equaliser while playing).
class _Cover extends StatelessWidget {
  const _Cover({this.size = 64, this.playing = false});
  final double size;
  final bool playing;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(size * 0.28),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Brand.logoTeal, Brand.iceDeep],
      ),
      boxShadow: [BoxShadow(color: Brand.iceDeep.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 6))],
    ),
    child: Icon(playing ? Icons.graphic_eq_rounded : Icons.podcasts_rounded, color: Colors.white, size: size * 0.5),
  );
}

/// A card with a faint teal wash from the top-left corner.
class _Hero extends StatelessWidget {
  const _Hero({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cs.outlineVariant),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(Brand.logoTeal.withValues(alpha: 0.16), cs.surfaceContainer), cs.surfaceContainer],
        ),
      ),
      padding: const EdgeInsets.all(20),
      child: child,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, {this.trailing});
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
          if (trailing != null) Text(trailing!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
        ],
      ),
    );
  }
}

class _MakeCard extends StatelessWidget {
  const _MakeCard({
    required this.script,
    required this.progress,
    required this.noVoice,
    this.upgrading = false,
    this.onMake,
    required this.onText,
  });
  final PodcastScript script;
  final double? progress;
  final bool noVoice;
  final bool upgrading;
  final VoidCallback? onMake;
  final VoidCallback onText;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final topics = script.segments.where((s) => s.kind == 'topic').length;
    return _Hero(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Cover(size: 72, playing: progress != null),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(script.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
                    const SizedBox(height: 4),
                    Text(
                      tr('Made from the questions you missed'),
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(
                icon: Icons.schedule_rounded,
                text: tr('About {min}', {'min': _mins(script.estSeconds.toDouble())}),
              ),
              _Pill(icon: Icons.quiz_outlined, text: tr('{n} questions', {'n': script.questions})),
              _Pill(icon: Icons.layers_outlined, text: tr('{n} topics', {'n': topics})),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            tr('Made on your phone and saved, so it plays offline with the screen off.'),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 20),
          if (noVoice) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                tr(
                  "This phone has no offline voice for this language. Install the voice in Settings → Text-to-speech "
                  "(Google), or read the recap as text.",
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (upgrading && progress == null) ...[
            Row(
              key: const Key('podcast-upgrading'),
              children: [
                const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('Adding deeper explanations. This takes a minute or two, or make the audio now.'),
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          if (progress != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(value: progress, minHeight: 8, key: const Key('podcast-progress')),
            ),
            const SizedBox(height: 10),
            Text(
              tr('Making the audio… {p}%', {'p': (progress! * 100).round()}),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              tr('Keep this screen open. It takes about a minute.'),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ] else
            FilledButton.icon(
              key: const Key('podcast-make'),
              onPressed: onMake,
              icon: const Icon(Icons.graphic_eq_rounded),
              label: Text(tr('Make the audio')),
            ),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              onPressed: onText,
              icon: const Icon(Icons.notes_rounded),
              label: Text(tr('Read as text')),
            ),
          ),
        ],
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
    return ValueListenableBuilder<Episode?>(
      valueListenable: pp.current,
      builder: (context, _, _) => StreamBuilder<int?>(
        stream: player.currentIndexStream,
        builder: (context, idxSnap) {
          final open = pp.isOpen(episode);
          final idx = open ? (idxSnap.data ?? 0) : -1;
          final shown = idx >= 0 && idx < episode.chapters.length ? idx : 0;
          final ch = episode.chapters.isEmpty ? null : episode.chapters[shown];
          return StreamBuilder<PlayerState>(
            stream: player.playerStateStream,
            builder: (context, st) {
              final playing = open && (st.data?.playing ?? false);
              final finished = open && st.data?.processingState == ProcessingState.completed;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Hero(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _Cover(playing: playing),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    open
                                        ? tr('Chapter {n} of {total}', {'n': idx + 1, 'total': episode.chapters.length})
                                        : tr('{n} chapters · {min}', {
                                            'n': episode.chapters.length,
                                            'min': _mins(episode.seconds),
                                          }),
                                    style: TextStyle(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    open && ch != null ? ch.title : episode.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                                  ),
                                  if (open)
                                    Text(
                                      episode.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        StreamBuilder<Duration>(
                          stream: player.positionStream,
                          builder: (context, posSnap) {
                            final total = open ? (player.duration ?? Duration.zero) : Duration.zero;
                            final pos = open ? (posSnap.data ?? Duration.zero) : Duration.zero;
                            final max = total.inMilliseconds.toDouble();
                            final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
                            return Column(
                              children: [
                                SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 4,
                                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                                    inactiveTrackColor: cs.surfaceContainerHigh,
                                  ),
                                  child: Slider(
                                    value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
                                    max: max <= 0 ? 1 : max,
                                    onChanged: open && max > 0
                                        ? (v) => player.seek(Duration(milliseconds: v.round()))
                                        : null,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(_clock(pos), style: muted),
                                      Text(
                                        open
                                            ? '-${_clock(total - pos > Duration.zero ? total - pos : Duration.zero)}'
                                            : '',
                                        style: muted,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              tooltip: tr('Back 10 seconds'),
                              onPressed: open ? () => _skip(player, -10) : null,
                              icon: const Icon(Icons.replay_10_rounded),
                            ),
                            IconButton(
                              key: const Key('podcast-prev'),
                              tooltip: tr('Previous topic'),
                              iconSize: 34,
                              onPressed: open && idx > 0 ? player.seekToPrevious : null,
                              icon: const Icon(Icons.skip_previous_rounded),
                            ),
                            SizedBox(
                              width: 68,
                              height: 68,
                              child: IconButton.filled(
                                key: const Key('podcast-play'),
                                tooltip: playing ? tr('Pause') : tr('Play'),
                                iconSize: 38,
                                onPressed: () async {
                                  if (!open) return pp.open(episode);
                                  if (finished) return pp.open(episode, chapter: 0);
                                  playing ? player.pause() : player.play();
                                },
                                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                              ),
                            ),
                            IconButton(
                              key: const Key('podcast-next'),
                              tooltip: tr('Next topic'),
                              iconSize: 34,
                              onPressed: open && idx < episode.chapters.length - 1 ? player.seekToNext : null,
                              icon: const Icon(Icons.skip_next_rounded),
                            ),
                            IconButton(
                              tooltip: tr('Forward 10 seconds'),
                              onPressed: open ? () => _skip(player, 10) : null,
                              icon: const Icon(Icons.forward_10_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Center(
                          child: StreamBuilder<double>(
                            stream: player.speedStream,
                            builder: (context, sp) {
                              final speed = sp.data ?? 1.0;
                              final next = _speeds[(_speeds.indexOf(speed) + 1) % _speeds.length];
                              return ActionChip(
                                key: const Key('podcast-speed'),
                                avatar: const Icon(Icons.speed_rounded, size: 18),
                                label: Text(tr('Speed {x}', {'x': _speedLabel(speed)})),
                                tooltip: tr('Speed'),
                                onPressed: () => player.setSpeed(next),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  _Section(tr('Chapters'), trailing: _mins(episode.seconds)),
                  Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (i, c) in episode.chapters.indexed) ...[
                          if (i > 0) Divider(height: 1, indent: 64, color: cs.outlineVariant.withValues(alpha: 0.5)),
                          _ChapterRow(
                            n: i + 1,
                            title: c.title,
                            seconds: c.seconds,
                            current: i == idx,
                            playing: i == idx && playing,
                            onTap: () => pp.open(episode, chapter: i),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (ch != null && ch.readAlong.any((r) => r.show != null || r.text.trim().isNotEmpty)) ...[
                    _Section(tr('Read along'), trailing: ch.title),
                    for (final r in ch.readAlong)
                      if (r.show != null)
                        _QuestionBlock(r.show!)
                      else if (r.text.trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                          child: Text(r.text, style: TextStyle(color: cs.onSurfaceVariant, height: 1.45)),
                        ),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }

  static Future<void> _skip(AudioPlayer p, int s) async {
    final d = p.duration ?? Duration.zero;
    var to = p.position + Duration(seconds: s);
    if (to < Duration.zero) to = Duration.zero;
    if (to > d) to = d;
    await p.seek(to);
  }
}

/// One question of the read-along, the way the result screen reviews it: real maths, not the spoken words.
class _QuestionBlock extends StatelessWidget {
  const _QuestionBlock(this.q);
  final QuestionShow q;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant);
    Widget answer(IconData icon, Color color, String title, List<String> texts) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
                  ),
                  const SizedBox(height: 2),
                  for (final t in texts) MathText(t, displayInline: true, style: const TextStyle(fontSize: 15)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final picked = q.isNat ? [if (q.pickedValue != null) q.pickedValue!] : q.picked;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Question {n}', {'n': q.n}), style: label),
            if (q.stem.isNotEmpty) ...[
              const SizedBox(height: 6),
              MathText(q.stem, style: const TextStyle(fontSize: 15, height: 1.45)),
            ],
            if (picked.isNotEmpty) answer(Icons.close_rounded, cs.error, tr('Your answer'), picked),
            if (q.right.isNotEmpty) answer(Icons.check_rounded, cs.primary, tr('Right answer'), q.right),
            if (q.misconception != null) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lightbulb_outline_rounded, size: 18, color: Brand.gold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('Common mix-up: {label}', {'label': q.misconception!}),
                      style: const TextStyle(fontSize: 14, height: 1.4),
                    ),
                  ),
                ],
              ),
            ],
            if (q.explanation.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(tr('Explanation'), style: label),
              const SizedBox(height: 4),
              TutorMarkdown(cleanLatex(q.explanation)),
            ],
            for (final e in q.equations) ...[
              const SizedBox(height: 14),
              Text(e.name.isEmpty ? tr('Formula to remember') : e.name, style: label),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
                child: MathText('\$\$${e.latex}\$\$', style: const TextStyle(fontSize: 16)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _speedLabel(double s) => '${s}x'.replaceAll('.0x', 'x');

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.n,
    required this.title,
    required this.seconds,
    required this.current,
    required this.playing,
    required this.onTap,
  });
  final int n;
  final String title;
  final double seconds;
  final bool current;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        // the current chapter: a thin accent bar on the left and green text, never a bright fill behind text
        decoration: BoxDecoration(
          color: current ? cs.primary.withValues(alpha: 0.07) : null,
          border: Border(left: BorderSide(color: current ? cs.primary : Colors.transparent, width: 3)),
        ),
        padding: const EdgeInsets.fromLTRB(13, 12, 16, 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: current ? cs.primary : cs.surfaceContainerHigh),
              child: current
                  ? Icon(playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded, size: 18, color: cs.onPrimary)
                  : Text(
                      '$n',
                      style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: current ? FontWeight.w800 : FontWeight.w600,
                  color: current ? cs.primary : cs.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _clock(Duration(milliseconds: (seconds * 1000).round())),
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 13,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _clock(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The spinner; after a moment it says why: a paid plan's recap is written while this screen waits (up to a minute).
class _Waiting extends StatefulWidget {
  const _Waiting();

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting> {
  bool _slow = false;
  late final Timer _timer = Timer(const Duration(seconds: 3), () => setState(() => _slow = true));

  @override
  void initState() {
    super.initState();
    _timer; // starts it
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      children: [
        const CircularProgressIndicator(),
        if (_slow) ...[
          const SizedBox(height: 20),
          Text(
            tr('Writing your recap from the questions you missed. This can take up to a minute.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    ),
  );
}

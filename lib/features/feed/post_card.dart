import '../compose/compose_screen.dart' show postsVersionProvider;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/ui/equation_menu.dart';
import '../../core/ui/math_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../profile/profile_view.dart' show profileProvider;
import '../../core/auth/auth_controller.dart';
import '../../core/ui/avatar.dart';
import '../../core/ui/feedback.dart';
import '../../core/config/env.dart';
import '../social/moderation.dart';
import 'comments_sheet.dart';
import 'likes_sheet.dart';
import 'media_viewer.dart';
import 'models.dart';
import 'social_api.dart';
import 'package:outstagram/core/l10n/tr.dart';

class PostCard extends ConsumerStatefulWidget {
  const PostCard({super.key, required this.post, this.onDeleted, this.detail = false, this.highlightLatex});

  final Post post;

  /// Opened from "Saved equations": the caption equation to pulse.
  final String? highlightLatex;
  final VoidCallback? onDeleted;

  /// Shown on its own page (`/p/:id`): no "Open post" item.
  final bool detail;

  @override
  ConsumerState<PostCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<PostCard> with SingleTickerProviderStateMixin {
  late final _heart = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  var _page = 0;
  var _liking = false;

  Post get p => widget.post;

  @override
  void dispose() {
    _heart.dispose();
    super.dispose();
  }

  Future<void> _toggleLike({bool onlyLike = false}) async {
    if (_liking || (onlyLike && p.isLiked)) return;
    HapticFeedback.lightImpact();
    final was = p.isLiked;
    setState(() {
      p.isLiked = !was;
      p.likeCount += was ? -1 : 1;
      _liking = true;
    });
    try {
      final api = ref.read(socialApiProvider);
      await (was ? api.unlike(p.id) : api.like(p.id));
    } catch (e) {
      if (mounted) {
        setState(() {
          p.isLiked = was;
          p.likeCount += was ? 1 : -1;
        });
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _liking = false);
    }
  }

  void _doubleTapLike() {
    _heart.forward(from: 0);
    _toggleLike(onlyLike: true);
  }

  Future<void> _openComments() async {
    final added = await showCommentsSheet(context, p);
    if (added != 0 && mounted) setState(() => p.commentCount = (p.commentCount + added).clamp(0, 1 << 30));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Delete post?')),
        content: Text(tr('This removes it for everyone.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(socialApiProvider).deletePost(p.id);
      widget.onDeleted?.call();
      ref.invalidate(profileProvider(p.author)); // the post count
      ref.read(postsVersionProvider.notifier).bump(); // Home still listed it until a pull-to-refresh
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final me = ref.watch(authControllerProvider).value?.user.username;
    final mine = me == p.author;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // header
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 8),
        child: Row(children: [
          GestureDetector(onTap: () => context.push('/u/${p.author}'), child: Avatar(name: p.author, url: p.authorAvatar)),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              onTap: () => context.push('/u/${p.author}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.author, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  [if (p.category != null) '${p.category!.emoji} ${p.category!.display}', timeAgo(p.postedAt)].join(' · '),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                // G2: written in a study group (the chip opens the group page)
                if (p.groupSlug != null || p.groupOnly) ...[
                  const SizedBox(height: 3),
                  Wrap(spacing: 4, children: [
                    if (p.groupSlug != null)
                      GestureDetector(
                        onTap: () => context.push('/group/${p.groupSlug}'),
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 170),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            tr('in {name}', {'name': p.groupName ?? p.groupSlug!}),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: cs.primary),
                          ),
                        ),
                      ),
                    if (p.groupOnly)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          border: Border.all(color: cs.outlineVariant),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(tr('Group only'), style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                      ),
                  ]),
                ],
              ]),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz),
            onSelected: (v) {
              if (v == 'delete') _delete();
              if (v == 'share') sharePost(p);
              if (v == 'open') context.push('/p/${p.id}');
              if (v == 'report') showReportSheet(context, ref, ReportKind.post, p.id, author: p.author);
              if (v == 'block') confirmBlock(context, ref, p.author);
            },
            itemBuilder: (_) => [
              if (!widget.detail) PopupMenuItem(value: 'open', child: Text(tr('Open post'))),
              // A group-only post's link opens for members only; don't offer it to outsiders.
              if (!p.groupOnly) PopupMenuItem(value: 'share', child: Text(tr('Share link'))),
              if (mine) PopupMenuItem(value: 'delete', child: Text(tr('Delete'))),
              if (!mine) PopupMenuItem(value: 'report', child: Text(tr('Report'))),
              if (!mine) PopupMenuItem(value: 'block', child: Text(tr('Block @{p0}', {'p0': p.author}))),
            ],
          ),
        ]),
      ),
      // media
      if (p.media.isNotEmpty)
        GestureDetector(
          onTap: p.media[_page].isVideo ? null : () => openMediaViewer(context, p.media, _page),
          onDoubleTap: _doubleTapLike,
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(alignment: Alignment.center, children: [
              PageView.builder(
                itemCount: p.media.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) => _MediaView(media: p.media[i]),
              ),
              _HeartBurst(controller: _heart),
              if (p.media.length > 1)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                    child: Text('${_page + 1}/${p.media.length}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  ),
                ),
            ]),
          ),
        )
      else if (p.caption.isNotEmpty)
        GestureDetector(
          onDoubleTap: _doubleTapLike,
          child: Stack(alignment: Alignment.center, children: [
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 14),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [cs.primary.withValues(alpha: 0.16), cs.tertiary.withValues(alpha: 0.10)],
                ),
              ),
              child: PostCaption(text: p.caption, big: true, postId: p.id, highlight: widget.highlightLatex),
            ),
            _HeartBurst(controller: _heart),
          ]),
        ),
      // dots
      if (p.media.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < p.media.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                width: i == _page ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _page ? cs.primary : cs.outlineVariant,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ]),
        ),
      // actions
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
        child: Row(children: [
          IconButton(
            onPressed: _toggleLike,
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: Icon(
                p.isLiked ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                key: ValueKey(p.isLiked),
                color: p.isLiked ? const Color(0xFFFF3B6B) : null,
              ),
            ),
          ),
          InkWell(
            key: const Key('like-count'),
            borderRadius: BorderRadius.circular(8),
            onTap: p.likeCount > 0 ? () => showLikesSheet(context, p.id) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Text('${p.likeCount}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(onPressed: _openComments, icon: const Icon(Icons.mode_comment_outlined)),
          Text('${p.commentCount}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      ),
      if (p.media.isNotEmpty && p.caption.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
          child: PostCaption(text: p.caption, author: p.author, postId: p.id, highlight: widget.highlightLatex),
        ),
      if (p.commentCount > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
          child: GestureDetector(
            onTap: _openComments,
            child: Text(
              p.commentCount == 1 ? tr('View 1 comment') : tr('View all {p0} comments', {'p0': p.commentCount}),
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        ),
      const SizedBox(height: 16),
    ]);
  }
}

class _MediaView extends StatelessWidget {
  const _MediaView({required this.media});

  final Media media;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (media.isVideo) return PostVideo(url: media.url);
    // Presigned links change each time the server re-signs them: cache by object path, and decode at
    // screen width instead of full resolution (less memory, smoother scrolling).
    final px = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return CachedNetworkImage(
      imageUrl: media.url,
      cacheKey: Avatar.cacheKey(media.url),
      memCacheWidth: px,
      fit: BoxFit.cover,
      fadeInDuration: const Duration(milliseconds: 150),
      placeholder: (_, _) => Container(color: cs.surfaceContainerHigh),
      errorWidget: (_, _, _) => Container(
        color: cs.surfaceContainerHigh,
        child: Center(child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant, size: 40)),
      ),
    );
  }
}

class _HeartBurst extends StatelessWidget {
  const _HeartBurst({required this.controller});

  final AnimationController controller;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: controller,
          builder: (_, _) {
            final t = controller.value;
            if (t == 0 || t == 1) return const SizedBox.shrink();
            final scale = Curves.elasticOut.transform((t * 2).clamp(0, 1)) * 1.1;
            final opacity = t < 0.7 ? 1.0 : (1 - (t - 0.7) / 0.3);
            return Opacity(
              opacity: opacity,
              child: Transform.scale(
                scale: scale,
                child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 110,
                    shadows: [Shadow(blurRadius: 24, color: Colors.black38)]),
              ),
            );
          },
        ),
      );
}

/// Caption with hashtags in the brand colour.
/// Captions with maths: `$$…$$`, `\[…\]`, `\(…\)`, or `$…$` that opens before a non-space and closes
/// before a non-digit (so "$5 and $10" stays text, Pandoc's rule; same as the web's RichCaption).
/// Whether a caption renders LaTeX (the composer shows a preview then).
bool captionHasMath(String text) => _captionMath.hasMatch(text);

final _captionMath = RegExp(r'\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|\$(?=\S)(?:\\\$|[^$\n])+?(?<=\S)\$(?!\d)');

class PostCaption extends ConsumerWidget {
  const PostCaption({super.key, required this.text, this.author, this.big = false, this.postId, this.highlight});

  final String text;
  final String? author;
  final bool big;
  final String? postId;
  final String? highlight;

  static final _tag = RegExp(r'#\w+');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final base = TextStyle(fontSize: big ? 17 : 14.5, height: 1.35, color: cs.onSurface, fontWeight: big ? FontWeight.w500 : null);
    final spans = <InlineSpan>[
      if (author != null) TextSpan(text: '$author  ', style: const TextStyle(fontWeight: FontWeight.w700)),
    ];
    if (_captionMath.hasMatch(text)) {
      // LaTeX: long-press an equation to save or copy it.
      spans.add(WidgetSpan(
        child: MathText(
          text,
          style: base,
          strictDollars: true,
          highlight: highlight,
          onPickEquation: (latex, display) => showEquationMenu(
            context,
            ref,
            latex,
            display,
            EquationSource(source: 'post', postId: postId, context: text.length > 300 ? text.substring(0, 300) : text),
          ),
        ),
      ));
      return Text.rich(TextSpan(style: base, children: spans));
    }
    var i = 0;
    for (final m in _tag.allMatches(text)) {
      spans.add(TextSpan(text: text.substring(i, m.start)));
      spans.add(TextSpan(text: m.group(0), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)));
      i = m.end;
    }
    spans.add(TextSpan(text: text.substring(i)));
    return Text.rich(TextSpan(style: base, children: spans));
  }
}

/// The post's web link (`<WEB_BASE>/p/?id=<id>`: a real folder on the static host); the app opens it via
/// App Links at `/p/:id` (router.dart `appLinkTarget`).
String postLink(Post p) => '${Env.webBase}/p/?id=${Uri.encodeQueryComponent(p.id)}';

/// A profile's web link; the app opens it at `/u/:username`.
String profileLink(String username) => '${Env.webBase}/u/?name=${Uri.encodeQueryComponent(username)}';

Future<void> sharePost(Post p) => SharePlus.instance.share(ShareParams(
      text: [if (p.caption.isNotEmpty) p.caption.split('\n').first, postLink(p)].join('\n'),
      subject: tr('Post by @{p0} on Outstagram', {'p0': p.author}),
    ));

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../auth/brand_mark.dart';
import '../groups/groups_api.dart';
import '../streak/streak_api.dart';
import '../streak/streak_visuals.dart';
import '../compose/compose_screen.dart';
import 'models.dart';
import 'post_list.dart';
import 'social_api.dart';
import 'package:outstagram/core/l10n/tr.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  PostCategory? _category;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(socialApiProvider);
    final v = ref.watch(postsVersionProvider);
    final cs = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const BrandMark(size: 26),
          actions: [
            StreakChip(status: ref.watch(streakProvider).value),
            IconButton(
              tooltip: tr('Find people'),
              icon: const Icon(Icons.search_rounded),
              onPressed: () => context.push('/search'),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(96),
            child: Column(
              children: [
                TabBar(
                  dividerColor: Colors.transparent,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  tabs: [
                    Tab(
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Following'))),
                    ),
                    Tab(
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Explore'))),
                    ),
                  ],
                ),
                SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    children: [
                      _chip(tr('All'), null),
                      for (final c in PostCategory.values) _chip('${c.emoji} ${c.display}', c),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        body: TabBarView(
          children: [
            PostList(
              key: ValueKey('feed-${_category?.name}-$v'),
              pageSize: 20,
              loader: (page) => api.feed(page, category: _category),
              cached: () => api.cachedFeed(category: _category),
              empty: _EmptyFeed(onExplore: () => DefaultTabController.of(context).animateTo(1), color: cs.primary),
            ),
            PostList(
              key: ValueKey('explore-${_category?.name}-$v'),
              pageSize: 20,
              loader: (page) => api.explore(page, category: _category),
              cached: () => api.cachedExplore(category: _category),
              header: _category == null ? const _DiscoverGroupsHeader() : null,
              onRefresh: _category == null
                  ? () async {
                      ref.invalidate(discoverGroupsProvider);
                      try {
                        await ref.read(discoverGroupsProvider.future);
                      } catch (_) {
                        // keep the list as it was
                      }
                    }
                  : null,
              empty: Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: Text(tr('Nothing here yet. Be the first to post!'))),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, PostCategory? c) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: _category == c,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => setState(() => _category = c),
    ),
  );
}

class _EmptyFeed extends StatelessWidget {
  const _EmptyFeed({required this.onExplore, required this.color});

  final VoidCallback onExplore;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
    child: Column(
      children: [
        Icon(Icons.diversity_3_rounded, size: 64, color: color),
        const SizedBox(height: 16),
        Text(tr('Your feed is quiet'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(
          tr('Follow classmates to see their posts here, or browse what everyone is sharing.'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        FilledButton.tonal(onPressed: onExplore, child: Text(tr('Explore posts'))),
        const SizedBox(height: 8),
        TextButton(onPressed: () => context.push('/search'), child: Text(tr('Find people'))),
      ],
    ),
  );
}

Color _groupsPurple(BuildContext c) => Theme.of(c).brightness == Brightness.dark ? Brand.purple : Brand.purpleDeep;

/// G5: a horizontal "Best study groups" row at the top of Explore (public groups the user isn't
/// in, best first). Tapping a card opens its public page in the app (`/g/<slug>`) to join.
class _DiscoverGroupsHeader extends ConsumerWidget {
  const _DiscoverGroupsHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(discoverGroupsProvider).value ?? const <DiscoverGroup>[];
    if (groups.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final purple = _groupsPurple(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.diversity_3_rounded, size: 18, color: purple),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tr('Best study groups'),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                Text(tr('Public groups you can join'), style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 136,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _DiscoverGroupCard(group: groups[i], purple: purple),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscoverGroupCard extends StatelessWidget {
  const _DiscoverGroupCard({required this.group, required this.purple});

  final DiscoverGroup group;
  final Color purple;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final g = group;
    final initial = g.creator.username.isEmpty ? '?' : g.creator.username[0].toUpperCase();
    final meta = g.combinedPurpleDays > 0
        ? tr('{n} members · {p} purple days', {'n': g.memberCount, 'p': g.combinedPurpleDays})
        : tr('{n} members', {'n': g.memberCount});
    return SizedBox(
      width: 244,
      child: Material(
        color: cs.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cs.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/g/${g.slug}'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: purple.withValues(alpha: 0.18),
                      foregroundImage: (g.creator.avatarUrl ?? '').isNotEmpty
                          ? NetworkImage(g.creator.avatarUrl!)
                          : null,
                      child: Text(
                        initial,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: purple),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            g.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          Text(
                            tr('by @{username}', {'username': g.creator.username}),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: Text(
                    g.description.isEmpty ? tr('A public study group you can join.') : g.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.3, color: cs.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(Icons.people_alt_rounded, size: 13, color: purple),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cs.onSurface),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

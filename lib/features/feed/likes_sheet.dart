import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/net/api_client.dart';
import '../../core/ui/avatar.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// "Liked by": tap a post's like count (GET /posts/{id}/likes/{page}, 10 per page).
const likesPageSize = 10;

Future<List<String>> fetchLikers(Api api, String postId, int page) async => [
  for (final j in await api.get<List<dynamic>>('/posts/$postId/likes/$page')) '${(j as Map)['liker_username']}',
];

Future<void> showLikesSheet(BuildContext context, String postId) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => SizedBox(height: MediaQuery.sizeOf(context).height * 0.6, child: _Likes(postId)),
);

class _Likes extends ConsumerStatefulWidget {
  const _Likes(this.postId);
  final String postId;

  @override
  ConsumerState<_Likes> createState() => _LikesState();
}

class _LikesState extends ConsumerState<_Likes> {
  final _names = <String>[];
  int _page = 0;
  bool _done = false;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      final got = await fetchLikers(ref.read(apiProvider), widget.postId, _page + 1);
      if (!mounted) return;
      setState(() {
        _page++;
        _names.addAll(got.where((n) => !_names.contains(n)));
        _done = got.length < likesPageSize;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(children: [
      Text(tr('Liked by'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 8),
      const Divider(height: 1),
      Expanded(
        child: _names.isEmpty && !_loading
            ? Center(
                child: Text(_error != null ? '$_error' : tr('No likes yet'), style: TextStyle(color: cs.onSurfaceVariant)),
              )
            : ListView.builder(
                itemCount: _names.length + (_done ? 0 : 1),
                itemBuilder: (_, i) {
                  if (i == _names.length) {
                    if (!_loading && _error == null) WidgetsBinding.instance.addPostFrameCallback((_) => _more());
                    return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
                  }
                  final n = _names[i];
                  return ListTile(
                    leading: Avatar(name: n, radius: 16),
                    title: Text('@$n'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/u/$n');
                    },
                  );
                },
              ),
      ),
    ]);
  }
}

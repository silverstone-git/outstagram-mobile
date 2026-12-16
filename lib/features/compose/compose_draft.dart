import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../feed/models.dart';

/// Something to open the composer with: a result card ("Post to feed"), content shared from
/// another app ("Share to Outstagram"), or a study group ("Post to this group", G2).
class ComposeDraft {
  const ComposeDraft({
    this.images = const [],
    this.videos = const [],
    this.caption,
    this.category,
    this.groupSlug,
    this.groupName,
  });

  final List<Uint8List> images;

  /// Video files on the device (shared from another app); uploaded as they are.
  final List<String> videos;
  final String? caption;
  final PostCategory? category;

  /// G2: the group the post is written in (the group page's "Post" button).
  final String? groupSlug;
  final String? groupName;

  bool get isEmpty =>
      images.isEmpty && videos.isEmpty && (caption == null || caption!.trim().isEmpty) && groupSlug == null;
}

/// Set it, then navigate to `/create`; the composer takes it (and clears it) when it sees it.
final composeDraftProvider = NotifierProvider<ComposeDraftNotifier, ComposeDraft?>(ComposeDraftNotifier.new);

class ComposeDraftNotifier extends Notifier<ComposeDraft?> {
  @override
  ComposeDraft? build() => null;

  void set(ComposeDraft d) => state = d;

  ComposeDraft? take() {
    final d = state;
    state = null;
    return d;
  }
}

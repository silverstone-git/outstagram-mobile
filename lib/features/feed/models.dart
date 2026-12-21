import 'package:intl/intl.dart';
import '../../core/l10n/tr.dart';

/// outsie post categories: the API takes the label ("Exam Result") or the slug ("exam_result").
enum PostCategory {
  academic('Academic', '📚'),
  achievement('Achievement', '🏆'),
  examResult('Exam Result', '📊'),
  studyGroup('Study Group', '👥'),
  project('Project', '🛠️'),
  tech('Technology', '💻'),
  lifestyle('Lifestyle', '🌿'),
  vlog('Vlog', '🎬'),
  entertainment('Entertainment', '🎉'),
  business('Business', '💼');

  const PostCategory(this.label, this.emoji);

  /// The label in the app's language ([label] stays English: the API takes it).
  String get display => switch (this) {
    academic => tr('Academic'),
    achievement => tr('Achievement'),
    examResult => tr('Exam Result'),
    studyGroup => tr('Study Group'),
    project => tr('Project'),
    tech => tr('Technology'),
    lifestyle => tr('Lifestyle'),
    vlog => tr('Vlog'),
    entertainment => tr('Entertainment'),
    business => tr('Business'),
  };

  final String label;
  final String emoji;

  static PostCategory? parse(String? s) {
    if (s == null) return null;
    final key = s.toLowerCase().replaceAll(' ', '_');
    for (final c in values) {
      if (c.label == s || c.label.toLowerCase().replaceAll(' ', '_') == key) return c;
    }
    return key == 'tech' ? tech : null;
  }
}

class Media {
  const Media(this.url, this.isVideo);

  final String url;
  final bool isVideo;

  factory Media.fromJson(Object j) {
    if (j is String) return Media(j, _videoExt.hasMatch(j));
    final m = j as Map<String, dynamic>;
    final url = m['url'] as String;
    return Media(url, m['media_type'] == 'video' || _videoExt.hasMatch(url));
  }

  static final _videoExt = RegExp(r'\.(mp4|mov|webm|avi)(\?|$)', caseSensitive: false);
}

class Post {
  Post({
    required this.id,
    required this.author,
    required this.authorId,
    required this.caption,
    required this.category,
    required this.postedAt,
    required this.media,
    required this.isLiked,
    required this.likeCount,
    required this.commentCount,
    this.authorAvatar,
    this.audience = 'public',
    this.groupSlug,
    this.groupName,
  });

  final String id;
  final String author;
  final String? authorAvatar;
  final int authorId;
  final String caption;
  final PostCategory? category;
  final DateTime postedAt;
  final List<Media> media;
  bool isLiked;
  int likeCount;
  int commentCount;
  /// G2: "group" = members of [groupSlug] only; public posts written in a group carry the chip.
  final String audience;
  final String? groupSlug;
  final String? groupName;

  bool get groupOnly => audience == 'group';

  factory Post.fromJson(Map<String, dynamic> j) => Post(
        id: j['post_id'] as String,
        author: j['author'] as String,
        authorId: j['author_user_id'] as int,
        caption: (j['caption'] as String?) ?? '',
        category: PostCategory.parse(j['post_category'] as String?),
        // The server sends naive UTC timestamps.
        postedAt: DateTime.parse(_asUtc(j['datetime_posted'] as String)).toLocal(),
        media: [for (final m in (j['media_urls'] as List?) ?? const []) Media.fromJson(m as Object)],
        isLiked: j['is_liked'] == true,
        likeCount: (j['like_count'] as int?) ?? 0,
        commentCount: (j['comment_count'] as int?) ?? 0,
        authorAvatar: j['author_avatar_url'] as String?,
        audience: (j['audience'] as String?) ?? 'public',
        groupSlug: j['group_slug'] as String?,
        groupName: j['group_name'] as String?,
      );
}

class Comment {
  const Comment({required this.id, required this.author, required this.content, required this.at, this.authorAvatar});

  final int id;
  final String author;
  final String? authorAvatar;
  final String content;
  final DateTime at;

  factory Comment.fromJson(Map<String, dynamic> j) => Comment(
        id: j['comment_id'] as int,
        author: (j['author'] as String?) ?? 'someone',
        content: j['content'] as String,
        authorAvatar: j['author_avatar_url'] as String?,
        at: DateTime.parse(_asUtc(j['datetime_commented'] as String)).toLocal(),
      );
}

class UserSummary {
  const UserSummary({
    required this.username,
    required this.fullname,
    this.bio,
    this.avatar,
    this.youFollow = 0,
    this.isYou = false,
  });

  final String username;
  final String fullname;
  final String? bio;
  final String? avatar;

  /// Follower/following lists only: 0 none, 0.5 requested, 1 following.
  final double youFollow;
  final bool isYou;

  factory UserSummary.fromJson(Map<String, dynamic> j) => UserSummary(
        username: j['username'] as String,
        fullname: j['fullname'] as String,
        bio: j['bio'] as String?,
        avatar: j['avatar_url'] as String?,
        youFollow: (j['you_follow_them'] as num?)?.toDouble() ?? 0,
        isYou: j['is_you'] == true,
      );
}

/// `GET /users/{username}`. Follow fields: 0 none, 0.5 requested, 1 following.
class Profile {
  const Profile({
    required this.username,
    required this.fullname,
    this.bio,
    required this.posts,
    required this.followers,
    required this.following,
    required this.youFollow,
    required this.theyFollow,
    this.avatar,
    this.streak = 0,
    this.blockedByYou = false,
  });

  final String username;
  final String? avatar;

  /// You blocked this account (server hides their posts; the header offers Unblock).
  final bool blockedByYou;
  final String fullname;
  final String? bio;
  final int posts;
  final int followers;
  final int following;
  final double youFollow;
  final double theyFollow;

  /// Daily exam streak (freezes counted); 0 on older servers.
  final int streak;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        username: j['username'] as String,
        fullname: j['fullname'] as String,
        bio: j['bio'] as String?,
        posts: j['posts_count'] as int,
        followers: j['followers_count'] as int,
        following: j['following_count'] as int,
        youFollow: (j['you_follow_them'] as num).toDouble(),
        theyFollow: (j['they_follow_you'] as num).toDouble(),
        avatar: j['avatar_url'] as String?,
        streak: (j['streak'] as num?)?.toInt() ?? 0,
        blockedByYou: j['blocked_by_you'] == true,
      );
}

class FollowRequest {
  const FollowRequest({required this.id, required this.username, required this.at, this.avatar});

  final int id;
  final String username;
  final String? avatar;
  final DateTime? at;

  factory FollowRequest.fromJson(Map<String, dynamic> j) => FollowRequest(
        id: j['request_id'] as int,
        username: j['requester_username'] as String,
        avatar: j['requester_avatar_url'] as String?,
        at: j['datetime_requested'] == null ? null : DateTime.tryParse(_asUtc(j['datetime_requested'] as String))?.toLocal(),
      );
}

String _asUtc(String s) => RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s) ? s : '${s}Z';

/// "now", "5m", "3h", "2d", then a date.
String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return tr('now');
  if (d.inHours < 1) return tr('{n}m', {'n': d.inMinutes});
  if (d.inDays < 1) return tr('{n}h', {'n': d.inHours});
  if (d.inDays < 7) return tr('{n}d', {'n': d.inDays});
  final sameYear = t.year == DateTime.now().year;
  return DateFormat(sameYear ? 'd MMM' : 'd MMM y', intlLocale).format(t);
}

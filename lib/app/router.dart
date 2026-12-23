import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'rooted.dart';

import '../core/auth/auth_controller.dart';
import '../core/auth/session.dart';
import '../core/auth/study_only.dart';
import '../features/onboarding/welcome_screen.dart';
import '../features/account/account_api.dart' show socialProvider;
import '../features/account/account_screen.dart';
import '../features/account/verify_email_screen.dart';
import '../features/activity/activity_screen.dart';
import '../features/auth/email_code_screen.dart';
import '../features/auth/email_link_screen.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/register_screen.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/compose/compose_screen.dart';
import '../features/exams/exam_result_screen.dart';
import '../features/exams/exam_runner_screen.dart';
import '../features/exams/exam_session.dart';
import '../features/exams/exams_home_screen.dart';
import '../features/exams/flashcards.dart';
import '../features/podcast/podcast_screen.dart';
import '../features/notes/notes.dart';
import '../features/exams/lesson_screen.dart';
import '../features/exams/offline_packs_screen.dart';
import '../features/schedule/schedule_screen.dart';
import '../features/feed/home_screen.dart';
import '../features/groups/groups_screen.dart';
import '../features/feed/post_detail_screen.dart';
import '../features/profile/edit_profile_screen.dart';
import '../features/profile/follow_list_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/social/search_screen.dart';
import '../features/streak/streak_screen.dart';
import '../features/focus/focus_screen.dart';
import '../features/tutor/tutor_chat_screen.dart';
import '../features/tutor/tutor_library_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/i18n/language_picker.dart';
import '../features/social/moderation.dart' show BlockedAccountsScreen;

const _authRoutes = {'/sign-in', '/register', '/sign-in/email', '/forgot-password'};

/// Share links: `/p/?id=X` → `/p/X`, `/u/?name=Y` → `/u/Y` (prod, outstagram.aryan.cfd), the same under
/// `/outstagram/` (staging preview, aryan.cfd); anything else → the feed.
String appLinkTarget(Uri uri) {
  var seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (seg.isNotEmpty && seg.first == 'outstagram') seg = seg.sublist(1);
  final kind = seg.length == 1 ? seg.first : '';
  final id = uri.queryParameters['id']?.trim() ?? '';
  final name = uri.queryParameters['name']?.trim() ?? '';
  if (kind == 'p' && id.isNotEmpty) return '/p/${Uri.encodeComponent(id)}';
  if (kind == 'u' && name.isNotEmpty) return '/u/${Uri.encodeComponent(name)}';
  return '/feed';
}

/// True for an incoming share link (`/p/?id=…`, `/u/?name=…`, with or without `/outstagram`), as opposed to
/// the app's own `/p/<id>` and `/u/<name>` routes.
bool isShareLink(Uri uri) {
  final path = uri.path.endsWith('/') && uri.path.length > 1 ? uri.path.substring(0, uri.path.length - 1) : uri.path;
  return const {'/p', '/u', '/outstagram/p', '/outstagram/u'}.contains(path);
}

/// The magic link in the code email, opened through App Links: `/signin/?h=…` (prod,
/// outstagram.aryan.cfd) or `/outstagram/signin/?h=…` (staging, aryan.cfd) → `/email-link?h=…`. Null otherwise.
String? emailLinkTarget(Uri uri) {
  final path = uri.path.endsWith('/') && uri.path.length > 1 ? uri.path.substring(0, uri.path.length - 1) : uri.path;
  if (path != '/signin' && path != '/outstagram/signin') return null;
  return Uri(path: '/email-link', queryParameters: {'h': uri.queryParameters['h']?.trim() ?? ''}).toString();
}

/// Screens that need social features ([socialProvider]); without them these links open Exams.
bool isSocialPath(String loc) {
  final first = loc.split('/').elementAtOrNull(1);
  return const {'feed', 'create', 'search', 'u', 'p', 'groups', 'group', 'g'}.contains(first) || loc == '/focus/leaderboard';
}

/// Where studying without an account ([studyOnlyProvider]) can go; everything else opens `/study`.
bool isStudyOnlyPath(String loc) =>
    const {'/study', '/exam/run', '/exam/result', '/exams/offline', '/exams/flashcards', '/focus'}.contains(loc) ||
    loc.startsWith('/notes/') ||
    loc.startsWith('/exam/attempt/pending:');

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ValueNotifier<AsyncValue<Session?>>(const AsyncLoading());
  ref.listen(authControllerProvider, (_, next) => auth.value = next, fireImmediately: true);
  ref.onDispose(auth.dispose);
  final study = ValueNotifier<bool>(ref.read(studyOnlyProvider));
  ref.listen(studyOnlyProvider, (_, next) => study.value = next);
  ref.onDispose(study.dispose);

  // Where a launch was heading (a launcher shortcut / deep link such as /tutor) while the session was
  // still loading or nobody was signed in; we go there once signed in instead of the feed.
  String? pending;
  void remember(GoRouterState s) {
    final loc = s.matchedLocation;
    if (loc != '/splash' && loc != '/feed' && loc != '/study' && !_authRoutes.contains(loc)) pending = s.uri.toString();
  }

  return GoRouter(
    initialLocation: '/feed',
    refreshListenable: Listenable.merge([auth, study]),
    redirect: (context, state) {
      // Email sign-in links work signed in or out and while the session loads; the screen signs in itself
      // (the one screen that navigates after a sign-in: it may also have to ask for a new password).
      final link = emailLinkTarget(state.uri);
      if (link != null) return link;
      if (isShareLink(state.uri)) return appLinkTarget(state.uri); // then gated like any page
      final loc = state.matchedLocation;
      if (loc == '/email-link') return null;
      if (auth.value.isLoading && !auth.value.hasValue) {
        if (loc == '/splash') return null;
        remember(state);
        return '/splash';
      }
      final signedIn = auth.value.value != null;
      if (!signedIn && StudyOnly.active) return isStudyOnlyPath(Uri.decodeComponent(loc)) ? null : '/study';
      if (!signedIn) {
        if (_authRoutes.contains(loc)) return null;
        remember(state);
        return '/sign-in';
      }
      if (_authRoutes.contains(loc) || loc == '/splash' || loc == '/study') {
        final to = ref.read(authControllerProvider.notifier).takeLanding() ?? pending ?? '/feed';
        pending = null;
        return to;
      }
      if (isSocialPath(loc) && !ref.read(socialProvider)) return '/exams';
      return null;
    },
    routes: [
      GoRoute(path: '/study', builder: (_, _) => const ExamsHomeScreen()), // no account, no tabs
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(
        path: '/sign-in',
        builder: (_, _) => const FirstRunLanguageGate(child: SignInScreen()),
      ),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: '/sign-in/email', builder: (_, _) => const EmailCodeScreen()),
      GoRoute(
        path: '/email-link',
        builder: (_, s) => EmailLinkScreen(tokenHash: s.uri.queryParameters['h'] ?? ''),
      ),
      GoRoute(path: '/signin', redirect: (_, s) => emailLinkTarget(s.uri)),
      GoRoute(path: '/outstagram/signin', redirect: (_, s) => emailLinkTarget(s.uri)),
      GoRoute(
        path: '/forgot-password',
        builder: (_, s) => ForgotPasswordScreen(email: s.uri.queryParameters['email']),
      ),
      // Signed in: confirm / change email, change password (the reset flow, prefilled)
      GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      GoRoute(
        path: '/verify-email',
        builder: (_, s) => VerifyEmailScreen(onboarding: s.uri.queryParameters['onboarding'] == '1'),
      ),
      GoRoute(
        path: '/account',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const AccountScreen()),
      ),
      GoRoute(path: '/account/email', builder: (_, _) => const ChangeEmailScreen()),
      GoRoute(path: '/account/blocked', builder: (_, _) => const BlockedAccountsScreen()),
      GoRoute(
        path: '/account/password',
        builder: (_, s) => ForgotPasswordScreen(email: s.uri.queryParameters['email'], signedIn: true),
      ),
      GoRoute(
        path: '/streak',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: StreakScreen(startQuiz: s.uri.queryParameters['quiz'] == '1'),
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const SearchScreen()),
      ),
      GoRoute(
        path: '/u/:username',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: UserProfileScreen(username: s.pathParameters['username']!),
        ),
        routes: [
          GoRoute(
            path: 'followers',
            builder: (_, s) => FollowListScreen(username: s.pathParameters['username']!, initial: 'followers'),
          ),
          GoRoute(
            path: 'following',
            builder: (_, s) => FollowListScreen(username: s.pathParameters['username']!, initial: 'following'),
          ),
        ],
      ),
      GoRoute(
        path: '/p/:id',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: PostDetailScreen(postId: s.pathParameters['id']!, focusLatex: s.uri.queryParameters['eq']),
        ),
      ),
      // App Links (prod https://outstagram.aryan.cfd/p/?id=… and /u/?name=…, staging under aryan.cfd/outstagram)
      // arrive with that path; the top-level redirect maps them (isShareLink), these are a fallback.
      GoRoute(path: '/p', redirect: (_, s) => appLinkTarget(s.uri)),
      GoRoute(path: '/u', redirect: (_, s) => appLinkTarget(s.uri)),
      GoRoute(path: '/outstagram/p', redirect: (_, s) => appLinkTarget(s.uri)),
      GoRoute(path: '/outstagram/u', redirect: (_, s) => appLinkTarget(s.uri)),
      GoRoute(
        path: '/profile/edit',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const EditProfileScreen()),
      ),
      GoRoute(
        path: '/exams/schedules',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: ScheduleScreen(runId: int.tryParse(s.uri.queryParameters['run'] ?? '')),
        ),
      ),
      // Study groups (G1): my groups, one group's member view, and the invite deep link /g/<slug>?code=…&ref=…
      GoRoute(
        path: '/groups',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const GroupsScreen()),
      ),
      GoRoute(
        path: '/group/:slug',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: GroupDetailScreen(slug: s.pathParameters['slug']!),
        ),
      ),
      GoRoute(
        path: '/g/:slug',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: GroupInviteScreen(
            slug: s.pathParameters['slug']!,
            code: s.uri.queryParameters['code'],
            inviter: s.uri.queryParameters['ref'],
          ),
        ),
      ),
      GoRoute(
        path: '/exams/flashcards',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: FlashcardsScreen(initialTab: s.uri.queryParameters['tab'] == 'equations' ? 1 : 0),
        ),
      ),
      GoRoute(
        path: '/focus',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const FocusScreen()),
      ),
      GoRoute(
        path: '/focus/leaderboard',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const FocusLeaderboardScreen()),
      ),
      GoRoute(
        path: '/podcast',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const PodcastScreen()),
      ),
      GoRoute(
        path: '/exams/offline',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const OfflinePacksScreen()),
      ),
      // Exams run full-screen, outside the tab shell.
      GoRoute(path: '/exam/run', builder: (_, _) => const ExamRunnerScreen()),
      GoRoute(
        path: '/exam/lesson',
        builder: (_, s) => s.extra is LessonArgs ? LessonScreen(args: s.extra! as LessonArgs) : const ExamsHomeScreen(),
      ),
      GoRoute(
        path: '/exam/result',
        builder: (_, s) => s.extra is FinishedExam
            ? FreshResultScreen(finished: s.extra! as FinishedExam)
            : const ExamsHomeScreen(), // extra is lost if the route is restored from scratch
      ),
      GoRoute(
        path: '/exam/attempt/:id',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: AttemptScreen(
            attemptId: s.pathParameters['id']!,
            focusQuestionId: s.uri.queryParameters['q'],
            focusLatex: s.uri.queryParameters['eq'],
          ),
        ),
      ),
      GoRoute(
        path: '/notes/:group',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: NotesListScreen(group: s.pathParameters['group']!, title: s.uri.queryParameters['t'] ?? ''),
        ),
        routes: [
          GoRoute(
            path: ':topicId',
            builder: (_, s) => NoteScreen(topicId: int.tryParse(s.pathParameters['topicId'] ?? '') ?? 0),
          ),
        ],
      ),
      GoRoute(
        path: '/tutor',
        builder: (_, s) => Rooted(location: s.uri.toString(), child: const TutorLibraryScreen()),
      ),
      GoRoute(
        path: '/tutor/:attemptId/:questionId',
        builder: (_, s) => Rooted(
          location: s.uri.toString(),
          child: TutorChatScreen(
            attemptId: s.pathParameters['attemptId']!,
            questionId: s.pathParameters['questionId']!,
            question: s.extra is TutorQuestion ? s.extra! as TutorQuestion : null,
            focusLatex: s.uri.queryParameters['eq'],
            focusMessageId: int.tryParse(s.uri.queryParameters['mid'] ?? ''),
            coach: s.uri.queryParameters['coach'] == '1',
          ),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/feed', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/exams', builder: (_, _) => const ExamsHomeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/create', builder: (_, _) => const ComposeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/activity', builder: (_, _) => const ActivityScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen())],
          ),
        ],
      ),
    ],
  );
});

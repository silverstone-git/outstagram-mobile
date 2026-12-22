import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/api_client.dart';
import '../../core/offline/offline_extras.dart';
import '../account/account_api.dart';
import '../account/birth_date.dart';
import '../activity/follow_requests.dart';
import '../exams/engine/engine.dart' show subjects;
import '../exams/exam_api.dart';
import '../exams/exams_home_screen.dart' show attemptsProvider;
import '../exams/offline_library.dart';
import '../exams/offline_packs.dart';
import '../groups/group_appeals.dart';
import '../groups/group_nudges.dart';
import '../i18n/languages.dart';
import '../i18n/question_texts.dart';
import '../schedule/schedule_api.dart';
import '../streak/streak_api.dart';
import '../tutor/tutor_answers.dart';
import 'package:outstagram/core/l10n/tr.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  static List<(IconData, IconData, String)> get _tabs => [
    (Icons.home_outlined, Icons.home_rounded, tr('Home')),
    (Icons.school_outlined, Icons.school_rounded, tr('Exams')),
    (Icons.add_box_outlined, Icons.add_box_rounded, tr('Create')),
    (Icons.favorite_outline_rounded, Icons.favorite_rounded, tr('Activity')),
    (Icons.person_outline_rounded, Icons.person_rounded, tr('Profile')),
  ];
  static const _activity = 3;

  /// Under-18 accounts (or age unknown): Exams, Activity (tutor answers) and Profile. Same branch numbers.
  static const _studyOnly = [1, 3, 4];

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

/// The tabs exist only while signed in, so this is where follow requests are polled (badge + notification).
class _AppShellState extends ConsumerState<AppShell> {
  late final _poller = FollowRequestsPoller(() => ref.read(followRequestsProvider.notifier).reload());
  late final _nudgePoller = GroupNudgesPoller(() => ref.read(groupNudgesProvider.notifier).reload());
  late final _appealPoller = GroupAppealsPoller(() => ref.read(myAppealsProvider.notifier).reload());
  late final _answerPoller = TutorAnswersPoller(() => ref.read(tutorAnswersProvider.notifier).reload());
  late final AppLifecycleListener _life;
  Timer? _uploads;

  @override
  void initState() {
    super.initState();
    _poller.start();
    _nudgePoller.start();
    _appealPoller.start();
    _answerPoller.start();
    ref.read(tutorAnswersProvider); // first load (marks old answers read on first run)
    _life = AppLifecycleListener(
      onResume: () {
        ref.read(followRequestsProvider.notifier).reload();
        _poller.start();
        ref.read(groupNudgesProvider.notifier).reload();
        _nudgePoller.start();
        ref.read(myAppealsProvider.notifier).reload();
        _appealPoller.start();
        ref.read(tutorAnswersProvider.notifier).reload();
        _answerPoller.start();
        _uploadPending();
        if ((ref.read(languagesProvider).value?.length ?? 0) <= 1) ref.invalidate(languagesProvider); // was offline
      },
      onPause: () {
        _poller.stop();
        _nudgePoller.stop();
        _appealPoller.stop();
        _answerPoller.stop();
      },
    );
    // Questions saved for offline use also keep their texts in the user's exam and explanation languages.
    OfflineExtras.translate = (ids) async {
      final prefs = ref.read(prefsProvider.notifier);
      for (final lang in {prefs.langFor(LangSurface.exam), prefs.langFor(LangSurface.explain)}) {
        await QuestionTextStore.instance.prefetch(ref.read(apiProvider), ids, lang);
      }
    };
    // The language list (names for the exam language button) is cached on the first online start.
    unawaited(ref.read(languagesProvider.future));
    // Attempts finished offline (also when the connection dropped mid-exam) upload as soon as it's back.
    _uploads = Timer.periodic(const Duration(minutes: 2), (_) => _uploadPending());
    PendingAttempts.instance.uploaded.addListener(_onUploaded);
    // First sign-in steps (language, exam) until the synced `onboarded` preference is set, here or on the web.
    ref.listenManual(meProvider, (_, next) {
      final me = next.value;
      if (me == null) return;
      if (!me.social && !AppShell._studyOnly.contains(widget.shell.currentIndex)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.shell.goBranch(1);
        });
      }
      if (me.prefs['onboarded'] == true) {
        _askBirthDate(me);
        return;
      }
      if (_welcomeShown) return;
      _welcomeShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.push('/welcome');
      });
    }, fireImmediately: true);
    ref.listenManual(streakProvider, (_, next) => _keepQuizOffline(next.value?.subject), fireImmediately: true);
  }

  bool _uploading = false;
  bool _welcomeShown = false;
  bool _birthDateAsked = false;

  /// Once per launch, after the first sign-in steps.
  void _askBirthDate(Me me) {
    if (!me.needsBirthDate || _birthDateAsked) return;
    _birthDateAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showBirthDateSheet(context);
    });
  }

  Future<void> _uploadPending() async {
    if (_uploading || await PendingAttempts.instance.count == 0) return;
    _uploading = true;
    try {
      await PendingAttempts.instance.flush(ref.read(examApiProvider), streak: ref.read(streakProvider.notifier));
    } catch (_) {
      // still offline
    } finally {
      _uploading = false;
    }
  }

  void _onUploaded() {
    if (!mounted) return;
    ref.invalidate(attemptsProvider);
    ref.read(streakProvider.notifier).reload();
    ref.read(schedulesProvider.notifier).reload();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(tr("You're back online. Exams you finished offline are uploaded and count for your streak.")),
      ),
    );
  }

  /// Keeps a few days of pop-quiz questions on the phone, so the streak survives a day without internet.
  Future<void> _keepQuizOffline(String? subject) async {
    if (subject == null || !subjects.contains(subject)) return;
    final api = ref.read(examApiProvider);
    try {
      await QuizStash.instance.refresh(
        subject,
        (n) async => OfflineExtras.ofConfig(await api.practice(subject, count: n)),
      );
      await _backfillOffline();
    } catch (_) {
      // offline: try again next launch
    }
  }

  /// Once: figures and translations for packs and papers saved before they were kept with them (2026-12-09).
  static bool _backfilling = false;
  Future<void> _backfillOffline() async {
    const flag = 'offline_extras_backfill_v1';
    final prefs = await SharedPreferences.getInstance();
    if (_backfilling || prefs.getBool(flag) == true) return;
    _backfilling = true;
    try {
      await ref.read(apiProvider).get<Map<String, dynamic>>('/languages'); // online? (throws if not)
      await OfflineExtras.keep([
        ...await OfflinePacks.instance.allQuestions(),
        ...await OfflineLibrary.instance.allQuestions(),
      ]);
      await prefs.setBool(flag, true);
    } catch (_) {
      // offline: next launch
    } finally {
      _backfilling = false;
    }
  }

  @override
  void dispose() {
    _poller.stop();
    _nudgePoller.stop();
    _appealPoller.stop();
    _answerPoller.stop();
    _uploads?.cancel();
    PendingAttempts.instance.uploaded.removeListener(_onUploaded);
    _life.dispose();
    OfflineExtras.translate = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(uiLangProvider); // nav labels follow the app language
    final shell = widget.shell;
    final tabs = ref.watch(socialProvider)
        ? [for (var i = 0; i < AppShell._tabs.length; i++) i]
        : AppShell._studyOnly;
    final pending = ref.watch(pendingFollowRequestsProvider) + (ref.watch(tutorAnswersProvider).value?.length ?? 0);
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        // other scripts run wider: a smaller label keeps "Profile" in Tamil on one line
        labelTextStyle: latinUi
            ? null
            : const WidgetStatePropertyAll(TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
        selectedIndex: tabs.contains(shell.currentIndex) ? tabs.indexOf(shell.currentIndex) : 0,
        onDestinationSelected: (at) {
          final i = tabs[at];
          HapticFeedback.selectionClick();
          if (i == AppShell._activity) {
            ref.read(followRequestsProvider.notifier).reload();
            ref.read(groupNudgesProvider.notifier).reload();
            ref.read(myAppealsProvider.notifier).reload();
            ref.read(tutorAnswersProvider.notifier).reload();
          }
          // Tapping the current tab pops it to its root, like every big social app.
          shell.goBranch(i, initialLocation: i == shell.currentIndex);
        },
        destinations: [
          for (final (i, (icon, selected, label)) in AppShell._tabs.indexed)
            if (tabs.contains(i))
            NavigationDestination(
              icon: i == AppShell._activity && pending > 0
                  ? Badge(label: Text(pending > 9 ? '9+' : '$pending'), child: Icon(icon))
                  : Icon(icon),
              selectedIcon: i == AppShell._activity && pending > 0
                  ? Badge(label: Text(pending > 9 ? '9+' : '$pending'), child: Icon(selected))
                  : Icon(selected),
              label: label,
              tooltip: i == AppShell._activity && pending > 0
                  ? tr('{label}, {pending} follow requests', {'label': label, 'pending': pending})
                  : null,
            ),
        ],
      ),
    );
  }
}

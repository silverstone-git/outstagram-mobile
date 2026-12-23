import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/net/api_error.dart';
import '../../core/ui/bouncer.dart';
import '../account/verify_gate.dart';
import '../billing/paywall_sheet.dart';
import '../../core/ui/math_text.dart';
import '../exams/exam_api.dart';
import '../../core/ui/equation_menu.dart';
import '../i18n/language_widgets.dart';
import '../i18n/languages.dart';
import 'ai_options.dart';
import 'models.dart';
import 'tutor_answers.dart';
import 'tutor_api.dart';
import 'tutor_markdown.dart';
import 'package:outstagram/core/l10n/tr.dart';

List<String> get _suggestions => [
  tr('Why is my answer wrong?'),
  tr('Walk me through the solution'),
  tr('What concept is this testing?'),
];

/// What the chat header shows; passed as the route's `extra` when the caller already has it.
class TutorQuestion {
  const TutorQuestion({required this.text, this.topic, this.examTitle});
  final String text;
  final String? topic;
  final String? examTitle;
}

String tutorPath(String attemptId, String questionId, {bool coach = false}) =>
    '/tutor/${Uri.encodeComponent(attemptId)}/${Uri.encodeComponent(questionId)}${coach ? '?coach=1' : ''}';

/// `/tutor/:attemptId/:questionId`: the AI tutor for one question of a saved attempt
/// (parity with outstagram-web `QuestionChat.tsx`).
class TutorChatScreen extends ConsumerStatefulWidget {
  const TutorChatScreen({
    super.key,
    required this.attemptId,
    required this.questionId,
    this.question,
    this.focusLatex,
    this.focusMessageId,
    this.coach = false,
  });

  /// Opened from "Why not my answer?": asks the coach question once the history has loaded.
  final bool coach;

  final String attemptId;
  final String questionId;
  final TutorQuestion? question;

  /// Opened from "Saved equations": scroll to this equation (in reply [focusMessageId]) and pulse it.
  final String? focusLatex;
  final int? focusMessageId;

  @override
  ConsumerState<TutorChatScreen> createState() => _TutorChatScreenState();
}

class _TutorChatScreenState extends ConsumerState<TutorChatScreen> {
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <ChatMessage>[];
  final _stt = SpeechToText();

  bool _loading = true;
  bool _busy = false;

  /// Conversation language picked here (null: the user's default tutor language).
  String? _lang;

  String get _tutorLang => _lang ?? ref.read(prefsProvider.notifier).langFor(LangSurface.tutor);
  String? _status;
  String? _error;
  List<String> _chosen = const [];
  bool _allSkills = false;
  bool _skillsPicked = false; // the user changed them; don't re-guess
  CancelToken? _cancel;
  Timer? _paint;
  Timer? _waiting; // the last question is still being answered (asked before the student left): poll for it
  bool _listening = false;
  String _beforeVoice = '';

  @override
  void initState() {
    super.initState();
    _load();
    ref.read(tutorQuotaProvider.notifier).refresh();
    _draft.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    // An answer being written keeps streaming after the student leaves: it is saved, the library and Activity
    // show it, and a notification says it's ready (in _send).
    if (!_busy) _cancel?.cancel(tr('left the chat'));
    _paint?.cancel();
    _waiting?.cancel();
    if (_listening) _stt.stop();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final m = await ref.read(tutorApiProvider).chat(widget.attemptId, widget.questionId);
      if (!mounted) return;
      setState(() => _messages.addAll(m));
      if (widget.focusLatex == null) _toBottom(jump: true); // else the equation scrolls itself into view
      _read(m);
      _waitIfPending(m);
      if (widget.coach && !(m.isNotEmpty && m.last.isUser)) {
        _loading = false;
        unawaited(_send(tr('Why is my answer wrong? Show me with an example.'), mode: 'coach'));
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Answers on screen are read: they leave Activity and won't raise a notification.
  void _read(List<ChatMessage> m) {
    final ids = [
      for (final x in m)
        if (!x.isUser && x.id != null) x.id!,
    ];
    if (ids.isNotEmpty) unawaited(ref.read(tutorAnswersProvider.notifier).markRead(ids));
  }

  /// The last message is the student's and recent: the answer is still being written (they left mid-answer).
  /// Show that and reload every few seconds until it's there (or 10 minutes passed, as on the server).
  void _waitIfPending(List<ChatMessage> m) {
    if (m.isEmpty || !m.last.isUser || DateTime.now().difference(m.last.sentAt) > const Duration(minutes: 10)) return;
    setState(() => _status = tr('Tutor is still writing…'));
    var tries = 0;
    _waiting = Timer.periodic(const Duration(seconds: 6), (t) async {
      if (_busy || ++tries > 100) {
        t.cancel();
        if (mounted && !_busy) setState(() => _status = null);
        return;
      }
      try {
        final fresh = await ref.read(tutorApiProvider).chat(widget.attemptId, widget.questionId);
        if (!mounted || _busy || fresh.isEmpty || fresh.last.isUser) return;
        t.cancel();
        setState(() {
          _messages
            ..clear()
            ..addAll(fresh);
          _status = null;
        });
        _read(fresh);
        ref.invalidate(tutorThreadsProvider);
        if (_nearBottom) _toBottom();
      } catch (_) {
        // offline for a moment: next tick
      }
    });
  }

  bool get _pendingShown => _waiting?.isActive ?? false;

  /// ChatGPT-style trailing space: enough for a just-sent question to scroll to the top of the view.
  static double _padBottom(double height) => height > 112 ? height - 96 : 16;

  /// Scroll offset where the messages end (bottom of the trailing padding excluded): "the bottom" for
  /// following a stream / the jump button keeps the latest line at the bottom edge, not in blank space.
  double get _contentEnd {
    if (!_scroll.hasClients) return 0;
    final p = _scroll.position;
    final end = p.maxScrollExtent - _padBottom(p.viewportDimension);
    return end < 0 ? 0 : end;
  }

  void _toBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _contentEnd;
      _auto = true;
      if (jump) {
        _scroll.jumpTo(end);
        _auto = false;
      } else {
        _scroll
            .animateTo(end, duration: const Duration(milliseconds: 200), curve: Curves.easeOut)
            .whenComplete(() => _auto = false);
      }
    });
  }

  /// Reading comes first: a new question scrolls to its top and the view stays there while the answer streams.
  /// The view follows the stream only after the student goes to the very bottom (scrolling or the arrow button);
  /// scrolling up again stops it.
  bool _follow = true;
  bool _auto = false; // our own scrolls don't change _follow
  bool _showJump = false;
  final _lastUserKey = GlobalKey();

  bool get _atBottom => !_scroll.hasClients || _contentEnd - _scroll.position.pixels < 32;
  bool get _nearBottom => _follow;

  bool _userScrolling = false;

  /// Only the student's own drags and flings change _follow: the keyboard closing after send (the viewport grows)
  /// and our own scrolls also send scroll notifications, and must not turn following back on.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification) {
      _userScrolling = n.direction != ScrollDirection.idle;
      if (!_userScrolling && !_auto) _follow = _atBottom; // gesture (and its fling) ended
    } else if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _follow = _atBottom;
    }
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final b = _atBottom;
      if (_showJump == b) setState(() => _showJump = !b);
    }
    return false;
  }

  void _syncJump() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final show = !_atBottom;
      if (show != _showJump) setState(() => _showJump = show);
    });
  }

  Future<void> _jumpToBottom() async {
    HapticFeedback.selectionClick();
    _follow = true;
    setState(() => _showJump = false);
    if (!_scroll.hasClients) return;
    _auto = true;
    await _scroll.animateTo(_contentEnd, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    _auto = false;
    if (mounted && _follow && !_atBottom) _toBottom(jump: true); // it grew while we scrolled
  }

  /// After sending: bring the question to the top of the view (as far as the content allows).
  void _showQuestion() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scroll.hasClients) return;
      _auto = true;
      // the list builds lazily: an off-screen bubble has no context until we are near it
      if (_lastUserKey.currentContext == null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
        await WidgetsBinding.instance.endOfFrame;
      }
      final ctx = _lastUserKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
      }
      _auto = false;
      _syncJump();
    });
  }

  /// Deltas arrive every few ms; repaint at most ~16×/s.
  void _schedulePaint() {
    if (_paint?.isActive ?? false) return;
    _paint = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      final follow = _follow && !_userScrolling; // don't fight a finger on the screen
      setState(() {});
      if (follow) {
        _toBottom(jump: true);
      } else {
        _syncJump();
      }
    });
  }

  /// "Check my working" is on: the next message is the student's steps (tutor mode check, M4).
  bool _checking = false;

  void _twist() => _send(tr('Twist this question: give me a new version to try.'), mode: 'twist');

  Future<void> _send(String text, {String? mode}) async {
    final msg = text.trim();
    if (msg.isEmpty || _busy) return;
    if (_checking && mode == null) mode = 'check';
    _waiting?.cancel();
    final quota = ref.read(tutorQuotaProvider);
    if (quota != null && quota.isOut) {
      setState(
        () => _error = tr('You\'ve used all {p0} AI prompts for this hour.{p1}', {
          'p0': quota.limit,
          'p1': quota.resetHint,
        }),
      );
      if (quota.upgradeTo != null) {
        showPaywall(
          context,
          code: 'ai_quota',
          message: tr('You\'ve used all your AI prompts for this hour.'),
          needs: quota.upgradeTo,
        );
      } else {
        HapticFeedback.heavyImpact();
      }
      return;
    }
    FocusScope.of(context).unfocus();
    if (_listening) await _stt.stop();
    if (!mounted) return;
    HapticFeedback.lightImpact();
    final user = ChatMessage(role: 'user', content: msg);
    final bot = ChatMessage(role: 'assistant', content: '');
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
      _checking = false;
      _draft.clear();
      _messages.addAll([user, bot]);
      _follow = false;
    });
    _showQuestion();
    final cancel = _cancel = CancelToken();
    final container = ProviderScope.containerOf(context, listen: false); // still usable after the student leaves
    try {
      final stream = ref
          .read(tutorApiProvider)
          .ask(
            widget.attemptId,
            widget.questionId,
            msg,
            skills: _chosen,
            choice: ref.read(tutorPrefsProvider).choice(ref.read(aiOptionsProvider).value),
            lang: _tutorLang,
            mode: mode,
            cancel: cancel,
          );
      await for (final ev in stream) {
        if (!mounted) {
          // the student left: keep reading so the answer finishes, then tell them it's ready
          if (ev is TutorDone && ev.message.id != null) {
            unawaited(
              TutorAnswerMarks.notifyReady(
                id: ev.message.id!,
                route: tutorPath(widget.attemptId, widget.questionId),
                question: msg,
              ),
            );
          }
          continue;
        }
        switch (ev) {
          case TutorStatus(:final text):
            setState(() => _status = text);
          case TutorMeta(:final citations, :final model):
            // the server saved the question before this: the library under this screen shows "still writing"
            container.invalidate(tutorThreadsProvider);
            bot.citations = citations;
            bot.model = model;
            _status = null;
            _schedulePaint();
          case TutorNotice():
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(tr("Couldn't draw that figure. The answer explains it in words."))));
          case TutorDelta(:final text):
            bot.content += text;
            _status = null;
            _schedulePaint();
          case TutorDone(:final message, :final quota, :final model):
            bot.content = message.content;
            bot.citations = message.citations;
            bot.id = message.id;
            bot.model = model ?? bot.model;
            if (quota != null && !quota.byok) ref.read(tutorQuotaProvider.notifier).set(quota); // BYOK: own cap
            if (message.id != null) unawaited(container.read(tutorAnswersProvider.notifier).markRead([message.id!]));
        }
      }
      if (mounted) HapticFeedback.mediumImpact();
      container.invalidate(tutorThreadsProvider); // the library's message counts / order
    } catch (e) {
      if (!mounted || cancel.isCancelled) return;
      final err = ApiException.from(e is TutorStreamError ? ApiException(e.message) : e);
      final detail = err.detail;
      var byokOut = false;
      if (err.code == 'ai_quota' && detail is Map && detail['quota'] is Map) {
        final q = Quota.fromJson(Map<String, dynamic>.from(detail['quota'] as Map));
        byokOut = q.byok;
        if (!q.byok) ref.read(tutorQuotaProvider.notifier).set(q);
      }
      final q = ref.read(tutorQuotaProvider);
      setState(() {
        _messages.removeRange(_messages.length - 2, _messages.length);
        _draft.text = msg;
        _error = byokOut
            ? tr('Your own-key prompts for this hour are used up.')
            : err.code == 'ai_quota'
            ? '${err.message}${q?.resetHint ?? ''}'
            : err.message;
      });
      if (!showPaywallFor(context, err)) showVerifyEmailFor(context, err);
    } finally {
      _paint?.cancel();
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
        if (_nearBottom) _toBottom();
      }
      if (identical(_cancel, cancel)) _cancel = null;
    }
  }

  /// Long-press an equation in a reply: the equation menu (save remembers this reply).
  void _equation(PickedEquation eq, ChatMessage m, TutorQuestion? q) => showEquationMenu(
    context,
    ref,
    eq.latex,
    eq.display,
    EquationSource(
      source: 'tutor',
      attemptId: widget.attemptId,
      questionId: widget.questionId,
      messageId: m.id,
      skill: _chosen.firstOrNull,
      context: q == null ? null : (q.text.length > 300 ? q.text.substring(0, 300) : q.text),
    ),
  );

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _stt.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final ok = await _stt.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) setState(() => _listening = false);
      },
      onError: (e) {
        if (mounted) setState(() => _listening = false);
      },
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Voice input needs microphone access and a speech service on this phone.'))),
      );
      return;
    }
    HapticFeedback.lightImpact();
    _beforeVoice = _draft.text.trim().isEmpty ? '' : '${_draft.text.trim()} ';
    setState(() => _listening = true);
    await _stt.listen(
      onResult: (r) {
        _draft.value = TextEditingValue(
          text: '$_beforeVoice${r.recognizedWords}',
          selection: TextSelection.collapsed(offset: '$_beforeVoice${r.recognizedWords}'.length),
        );
      },
      listenOptions: SpeechListenOptions(
        partialResults: true,
        listenMode: ListenMode.dictation,
        pauseFor: const Duration(seconds: 4),
        // Hindi-family conversation: recognise Hindi speech (the tutor still writes Hinglish in Latin letters)
        localeId: _tutorLang.startsWith('hi') ? 'hi_IN' : null,
      ),
    );
  }

  void _toggleSkill(String s) {
    HapticFeedback.selectionClick();
    setState(() {
      _skillsPicked = true;
      if (_chosen.contains(s)) {
        if (_chosen.length > 1) _chosen = [..._chosen]..remove(s);
      } else {
        final next = [..._chosen, s];
        _chosen = next.length > 5 ? next.sublist(next.length - 5) : next;
      }
    });
  }

  Future<void> _openLink(String href) async {
    final uri = Uri.tryParse(href);
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final question = widget.question ?? _questionFromAttempt();
    ref.watch(prefsProvider); // the default tutor language can change on another screen
    final skills = ref.watch(tutorSkillsProvider(question?.topic)).value;
    if (skills != null && !_skillsPicked && _chosen.isEmpty) {
      _chosen = skills.pick(question?.topic);
    }
    final quota = ref.watch(tutorQuotaProvider);
    final out = quota?.isOut ?? false;
    final last = _messages.lastOrNull;
    final lastUser = _messages.where((m) => m.isUser).lastOrNull;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('AI tutor'), style: TextStyle(fontWeight: FontWeight.w800)),
            if (question?.examTitle?.isNotEmpty ?? false)
              Text(
                question!.examTitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
          ],
        ),
        actions: [
          LanguageButton(
            current: _tutorLang,
            tooltip: tr('Language of the conversation'),
            onSelected: (code) {
              setState(() => _lang = code);
              offerMakeDefault(context, ref, LangSurface.tutor, code, tr('The tutor answers'));
            },
          ),
          IconButton(
            tooltip: tr('Model, thinking, your own API key'),
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showTutorSettings(context),
          ),
          IconButton(
            tooltip: tr('Tutor library'),
            icon: const Icon(Icons.collections_bookmark_outlined),
            onPressed: () {
              // otherwise the field regains focus on return and the keyboard pops up
              FocusManager.instance.primaryFocus?.unfocus();
              context.push('/tutor');
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (question != null) _QuestionHeader(question: question),
          if (ref.watch(tutorPrefsProvider).label(ref.watch(aiOptionsProvider).value) case final who?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: ActionChip(
                avatar: const Icon(Icons.tune_rounded, size: 16),
                label: Text(who),
                visualDensity: VisualDensity.compact,
                onPressed: () => showTutorSettings(context),
              ),
            ),
          if (skills != null && skills.skills.length > 1)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(Icons.menu_book_rounded, size: 18, color: cs.onSurfaceVariant),
                  ),
                  // the books in use first, then the same subject's; other subjects behind "More books"
                  for (final s in relatedSkills(skills.skills, _chosen, all: _allSkills).shown)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(s.title),
                        selected: _chosen.contains(s.skill),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: _busy ? null : (_) => _toggleSkill(s.skill),
                      ),
                    ),
                  if (relatedSkills(skills.skills, _chosen, all: _allSkills).hidden > 0)
                    ActionChip(
                      key: const Key('more-books'),
                      avatar: const Icon(Icons.add_rounded, size: 16),
                      label: Text(tr('More books')),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _allSkills = true),
                    ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Bouncer()
                : LayoutBuilder(
                    builder: (context, constraints) => Stack(
                      children: [
                        NotificationListener<ScrollNotification>(
                          onNotification: _onScroll,
                          child: ListView(
                            controller: _scroll,
                            // jumping to a saved equation: build every reply so it can scroll itself into view
                            // scrollCacheExtent replaces this; switch with the material_ui migration (docs/TODO.md §9)
                            // ignore: deprecated_member_use
                            cacheExtent: widget.focusLatex != null ? 100000 : null,
                            // ChatGPT-style trailing space: a just-sent question can scroll to the top of the view
                            // instead of sitting low in a short chat.
                            padding: EdgeInsets.fromLTRB(12, 12, 12, _padBottom(constraints.maxHeight)),
                            children: [
                              if (_messages.isEmpty) _Intro(chosen: _chosen, busy: _busy, onPick: _send),
                              for (final m in _messages)
                                if (!(m == last && !m.isUser && m.content.isEmpty && _busy))
                                  _Bubble(
                                    key: m.isUser && identical(m, lastUser) ? _lastUserKey : null,
                                    message: m,
                                    streaming: _busy && m == last && !m.isUser,
                                    onPickEquation: (eq) => _equation(eq, m, question),
                                    onTapLink: _openLink,
                                    highlight:
                                        widget.focusLatex != null &&
                                            (widget.focusMessageId == null || widget.focusMessageId == m.id)
                                        ? widget.focusLatex
                                        : null,
                                  ),
                              if ((_busy && (last?.content.isEmpty ?? true)) || _pendingShown)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                  child: Row(
                                    children: [
                                      const StreamDot(),
                                      const SizedBox(width: 10),
                                      Text(_status ?? tr('Thinking…'), style: TextStyle(color: cs.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 12,
                          child: Center(
                            child: AnimatedScale(
                              scale: _showJump ? 1 : 0.6,
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutBack,
                              child: AnimatedOpacity(
                                opacity: _showJump ? 1 : 0,
                                duration: const Duration(milliseconds: 180),
                                child: IgnorePointer(
                                  ignoring: !_showJump,
                                  child: Material(
                                    color: cs.surfaceContainerHighest.withValues(alpha: 0.92),
                                    shape: CircleBorder(side: BorderSide(color: cs.outlineVariant)),
                                    elevation: 3,
                                    child: InkWell(
                                      customBorder: const CircleBorder(),
                                      onTap: _jumpToBottom,
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Icon(
                                          Icons.arrow_downward_rounded,
                                          size: 20,
                                          semanticLabel: tr('Scroll to the bottom'),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          _Composer(
            controller: _draft,
            busy: _busy,
            out: out,
            listening: _listening,
            error: _error,
            quota: quota,
            onSend: () => _send(_draft.text),
            onVoice: _busy ? null : _toggleVoice,
            checking: _checking,
            onTwist: _busy || out ? null : _twist,
            onCheck: (on) => setState(() => _checking = on),
          ),
        ],
      ),
    );
  }

  TutorQuestion? _questionFromAttempt() {
    final a = ref.watch(attemptProvider(widget.attemptId)).value;
    if (a == null) return null;
    final q = a.result.originalQuestions.where((q) => q.id == widget.questionId).firstOrNull;
    if (q == null) return TutorQuestion(text: '', examTitle: a.summary.title);
    return TutorQuestion(text: q.question, topic: q.topic, examTitle: a.summary.title);
  }
}

class _QuestionHeader extends StatefulWidget {
  const _QuestionHeader({required this.question});
  final TutorQuestion question;

  @override
  State<_QuestionHeader> createState() => _QuestionHeaderState();
}

class _QuestionHeaderState extends State<_QuestionHeader> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = widget.question;
    if (q.text.isEmpty) return const SizedBox.shrink();
    return InkWell(
      onTap: () => setState(() => _open = !_open),
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(maxHeight: _open ? MediaQuery.sizeOf(context).height * 0.4 : double.infinity),
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (q.topic != null)
                      Text(
                        q.topic!.toUpperCase(),
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 0.8,
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    MathText(q.text, maxLines: _open ? null : 2, style: const TextStyle(fontSize: 14, height: 1.35)),
                  ],
                ),
              ),
            ),
            Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.chosen, required this.busy, required this.onPick});

  final List<String> chosen;
  final bool busy;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final books = chosen.isEmpty ? 'subject' : chosen.map((c) => c.replaceAll('-', ' ')).join(' + ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.auto_awesome_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr(
                    'Ask anything about this question. Answers are grounded in the {books} books. Long-press an equation to save it.',
                    {'books': books},
                  ),
                  style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _suggestions) ActionChip(label: Text(s), onPressed: busy ? null : () => onPick(s)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.onPickEquation,
    required this.onTapLink,
    this.highlight,
    this.streaming = false,
  });

  final ChatMessage message;
  final bool streaming;
  final String? highlight;
  final ValueChanged<PickedEquation> onPickEquation;
  final void Function(String) onTapLink;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final m = message;
    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cs.primary,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(m.content, style: TextStyle(color: cs.onPrimary, fontSize: 15, height: 1.35)),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(4),
          bottomRight: Radius.circular(18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TutorMarkdown(m.content, onPickEquation: onPickEquation, onTapLink: onTapLink, highlight: highlight),
          if (streaming) const Padding(padding: EdgeInsets.only(top: 4, bottom: 6), child: StreamDot()),
          if (m.model != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(m.model!, style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
            ),
          if (m.citations.isNotEmpty) ...[
            const SizedBox(height: 8),
            Divider(height: 1, color: cs.outlineVariant),
            const SizedBox(height: 6),
            for (final (nums, title) in groupCitations(m.citations))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(Icons.menu_book_outlined, size: 14, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: MathText('[$nums] $title', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
          ],
          if (m.content.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: tr('Copy answer'),
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                color: cs.onSurfaceVariant,
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: m.content));
                  HapticFeedback.lightImpact();
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.busy,
    required this.out,
    required this.listening,
    required this.error,
    required this.quota,
    required this.onSend,
    required this.onVoice,
    required this.checking,
    required this.onTwist,
    required this.onCheck,
  });

  final bool checking;
  final VoidCallback? onTwist;
  final ValueChanged<bool> onCheck;
  final TextEditingController controller;
  final bool busy;
  final bool out;
  final bool listening;
  final String? error;
  final Quota? quota;
  final VoidCallback onSend;
  final VoidCallback? onVoice;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = quota;
    return Material(
      color: cs.surface,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: cs.outlineVariant)),
          ),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                  child: Text(error!, style: TextStyle(color: cs.error, fontSize: 13)),
                ),
              TutorModeChips(checking: checking, busy: busy, onTwist: onTwist, onCheck: onCheck),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: listening ? tr('Stop listening') : tr('Ask by voice'),
                    onPressed: onVoice,
                    color: listening ? cs.primary : cs.onSurfaceVariant,
                    icon: Icon(listening ? Icons.mic_rounded : Icons.mic_none_rounded),
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: checking ? 8 : 5,
                      maxLength: 2000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: listening
                            ? tr('Listening…')
                            : (out
                                  ? tr('Hourly AI limit reached')
                                  : (checking ? tr('Type your steps, one per line') : tr('Ask the tutor…'))),
                        counterText: '',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: tr('Send'),
                    onPressed: busy || controller.text.trim().isEmpty ? null : onSend,
                    icon: busy
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
              if (q != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    q.pill,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: q.isOut ? cs.error : cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The streaming indicator: a soft dot (white on dark, black on light) that breathes.
class StreamDot extends StatefulWidget {
  const StreamDot({super.key, this.size = 11});
  final double size;

  @override
  State<StreamDot> createState() => _StreamDotState();
}

class _StreamDotState extends State<StreamDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);
  late final _t = CurvedAnimation(parent: _c, curve: Curves.easeInOut);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    if (MediaQuery.of(context).disableAnimations) {
      return _dot(color.withValues(alpha: 0.6), 1);
    }
    return AnimatedBuilder(
      animation: _t,
      builder: (_, _) => _dot(color.withValues(alpha: 0.22 + 0.63 * _t.value), 0.78 + 0.22 * _t.value),
    );
  }

  Widget _dot(Color c, double scale) => Transform.scale(
    scale: scale,
    child: Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    ),
  );
}

/// "Twist this question" (M6) and "Check my working" (M4) above the composer.
class TutorModeChips extends StatelessWidget {
  const TutorModeChips({super.key, required this.checking, required this.busy, required this.onTwist, required this.onCheck});

  final bool checking;
  final bool busy;
  final VoidCallback? onTwist;
  final ValueChanged<bool> onCheck;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (checking)
              InputChip(
                key: const Key('tutor-checking'),
                avatar: const Icon(Icons.fact_check_rounded, size: 18),
                label: Text(tr('Checking your working')),
                onDeleted: () => onCheck(false),
              )
            else ...[
              ActionChip(
                key: const Key('tutor-twist'),
                avatar: const Icon(Icons.shuffle_rounded, size: 18),
                label: Text(tr('Twist this question')),
                onPressed: onTwist,
              ),
              const SizedBox(width: 8),
              ActionChip(
                key: const Key('tutor-check'),
                avatar: const Icon(Icons.fact_check_outlined, size: 18),
                label: Text(tr('Check my working')),
                onPressed: busy ? null : () => onCheck(true),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

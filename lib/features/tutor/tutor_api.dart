import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../exams/equation_cards.dart' show EquationCards;
import '../exams/offline_library.dart' show onlineOr;
import '../streak/local_alerts.dart';
import 'models.dart';
import 'sse.dart';
import 'tutor_answers.dart';
import 'tutor_store.dart';
import 'package:outstagram/core/l10n/tr.dart';

final tutorApiProvider = Provider<TutorApi>((ref) => TutorApi(ref.watch(apiProvider)));

/// The tutor's knowledge-bank skills, with the defaults for a question's topic (the server maps topic groups to
/// books, e.g. NEET biology -> NCERT biology). Cached per topic for the app run.
final tutorSkillsProvider = FutureProvider.family<SkillList, String?>((ref, topic) async {
  try {
    return await ref.watch(tutorApiProvider).skills(topic: topic);
  } catch (_) {
    return const SkillList([], 'physics');
  }
});

/// The hourly AI prompt quota. Chat screens refresh it on open and set it from each answer.
final tutorQuotaProvider = NotifierProvider<QuotaNotifier, Quota?>(QuotaNotifier.new);

class QuotaNotifier extends Notifier<Quota?> {
  @override
  Quota? build() => null;

  Future<void> refresh() async {
    try {
      set(await ref.read(tutorApiProvider).quota());
    } catch (_) {
      // the pill just stays hidden
    }
  }

  void set(Quota? q) {
    if (q == null) return;
    state = q;
    TutorAlerts.sync(q); // "your tutor is back" when the hour resets after running out
  }
}

final tutorThreadsProvider = FutureProvider.autoDispose<ThreadList>((ref) => ref.watch(tutorApiProvider).threads());
final favoriteEquationsProvider =
    FutureProvider.autoDispose<List<FavoriteEquation>>((ref) => ref.watch(tutorApiProvider).favorites());

class TutorApi {
  TutorApi(this._api);

  final Api _api;

  Future<List<dynamic>> _fetchChat(String attemptId, String questionId) async {
    final l = await _api.get<List<dynamic>>('/exam-attempts/$attemptId/chat', query: {'question_id': questionId});
    await TutorStore.instance.putChat(attemptId, questionId, l);
    return l;
  }

  /// Offline: the copy saved the last time this chat (or the Tutor library) was opened online.
  Future<List<ChatMessage>> chat(String attemptId, String questionId) async => [
    for (final m in await onlineOr(() => _fetchChat(attemptId, questionId),
        () => TutorStore.instance.chat(attemptId, questionId)))
      ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)),
  ];

  /// Saves the chats listed in the library for offline reading: new ones and ones with new messages.
  /// Once per app run.
  static bool _synced = false;
  Future<void> keepChatsOffline(List<ChatThread> threads) async {
    if (_synced) return;
    _synced = true;
    try {
      for (final t in threads.take(TutorStore.keep)) {
        final saved = await TutorStore.instance.chat(t.attemptId, t.questionId);
        if (saved != null && saved.length == t.messages) continue;
        await _fetchChat(t.attemptId, t.questionId);
      }
    } catch (e) {
      debugPrint('keeping tutor chats offline: $e');
      _synced = false;
    }
  }

  /// Streams the answer. Limit errors (402/429) and 404s arrive as [ApiException] before the first
  /// event; a failure mid-stream throws [TutorStreamError]. Cancel with [cancel].
  Stream<TutorEvent> ask(
    String attemptId,
    String questionId,
    String message, {
    List<String>? skills,
    Map<String, dynamic>? choice, // model / effort / byok (Pro, Contributor): see ai_options.dart
    String? lang, // conversation language (features/i18n); the server defaults to the user's tutor language
    String? mode, // 'coach': "Why not my answer?"; 'twist': a sibling question (M6); 'check': my working (M4)
    CancelToken? cancel,
  }) async* {
    final Response<ResponseBody> res;
    try {
      res = await _api.dio.post<ResponseBody>(
        '/exam-attempts/$attemptId/chat/stream',
        data: {
          'question_id': questionId,
          'message': message,
          if (skills != null && skills.isNotEmpty) 'skills': skills,
          'lang': ?lang,
          'mode': ?mode,
          ...?choice,
        },
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
          receiveTimeout: const Duration(seconds: 120),
        ),
      );
    } on DioException catch (e) {
      throw await streamError(e);
    }
    var done = false;
    try {
      await for (final sse in decodeSse(res.data!.stream)) {
        final ev = tutorEventFrom(sse.event, sse.data);
        if (ev == null) continue;
        if (ev is TutorDone) done = true;
        yield ev;
      }
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
    if (!done) throw TutorStreamError(tr('The answer was cut off. Please try again.'));
  }

  Future<SkillList> skills({String? topic}) async {
    final t = topic == null || topic.isEmpty ? null : (topic.length > 300 ? topic.substring(0, 300) : topic);
    final d = await _api.get<Map<String, dynamic>>('/ai/skills', query: t == null ? null : {'topic': t});
    return SkillList(
      [for (final s in (d['skills'] as List? ?? const [])) Skill.fromJson(Map<String, dynamic>.from(s as Map))],
      '${d['default'] ?? 'physics'}',
      defaults: [for (final s in (d['defaults'] as List? ?? const [])) '$s'],
    );
  }

  Future<Quota> quota() async => Quota.fromJson(await _api.get<Map<String, dynamic>>('/ai/quota'));

  Future<ThreadList> threads() async {
    var online = true;
    final d = await onlineOr(() async {
      final d = await _api.get<Map<String, dynamic>>('/ai/chats');
      unawaited(TutorStore.instance.putThreads(d));
      return d;
    }, () async {
      online = false;
      return TutorStore.instance.threads();
    });
    final list = ThreadList(
      [for (final t in (d['threads'] as List? ?? const [])) ChatThread.fromJson(Map<String, dynamic>.from(t as Map))],
      ThreadUsage.fromJson(Map<String, dynamic>.from((d['usage'] as Map?) ?? const {})),
    );
    if (online) unawaited(keepChatsOffline(list.threads));
    return list;
  }

  /// Answers from the last 3 days (Activity + notifications for ones written after the student left).
  Future<List<TutorAnswer>> recentAnswers() async => [
    for (final a in await _api.get<List<dynamic>>('/me/tutor-answers'))
      TutorAnswer.fromJson(Map<String, dynamic>.from(a as Map)),
  ];

  Future<void> deleteThread(String attemptId, String questionId) async {
    await _api.delete<dynamic>('/ai/chats', query: {'attempt_id': attemptId, 'question_id': questionId});
    await TutorStore.instance.removeChat(attemptId, questionId);
  }

  /// Saved equations: on this phone only while studying without an account.
  Future<List<FavoriteEquation>> favorites() async => StudyOnly.active ? [
    for (final c in await EquationCards.instance.local()) FavoriteEquation(id: c.id, latex: c.latex, display: true),
  ] : [
    for (final f in await onlineOr(() async {
      final l = await _api.get<List<dynamic>>('/favorites/equations');
      unawaited(TutorStore.instance.putFavorites(l));
      return l;
    }, TutorStore.instance.favorites))
      FavoriteEquation.fromJson(Map<String, dynamic>.from(f as Map)),
  ];

  Future<FavoriteEquation> addFavorite({
    required String latex,
    required bool display,
    String? skill,
    String? context,
    String? attemptId,
    String? questionId,
    int? messageId,
    String? postId,
    String? source,
  }) async => StudyOnly.active ? FavoriteEquation(id: (await EquationCards.instance.addLocal(latex)).id, latex: latex, display: display) : FavoriteEquation.fromJson(
    await _api.post<Map<String, dynamic>>(
      '/favorites/equations',
      data: {
        'latex': latex,
        'display': display,
        'skill': skill,
        'context': context,
        'attempt_id': attemptId,
        'question_id': questionId,
        'message_id': messageId,
        'post_id': postId,
        'source': source,
      },
    ),
  );

  Future<void> deleteFavorite(int id) => StudyOnly.active
      ? EquationCards.instance.removeLocal(id)
      : _api.delete<dynamic>('/favorites/equations/$id');
}

/// With `ResponseType.stream` an error response's body is still a byte stream; read and decode it so
/// [ApiException] sees FastAPI's `detail` (paywall code, quota, message).
Future<ApiException> streamError(DioException e) async {
  final res = e.response;
  final body = res?.data;
  if (res != null && body is ResponseBody) {
    try {
      final text = await utf8.decoder.bind(body.stream).join();
      Object? json;
      try {
        json = jsonDecode(text);
      } on FormatException {
        json = null;
      }
      return ApiException.from(
        DioException(
          requestOptions: e.requestOptions,
          type: e.type,
          response: Response<dynamic>(
            requestOptions: e.requestOptions,
            statusCode: res.statusCode,
            data: json,
            headers: res.headers,
          ),
        ),
      );
    } catch (_) {
      // fall through
    }
  }
  if (res?.statusCode == 502) {
    return ApiException(tr('The AI tutor is unavailable right now. Your prompt was not counted.'), status: 502);
  }
  return ApiException.from(e);
}

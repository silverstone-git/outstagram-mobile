// Mistake Podcast server calls (outstagram-server src/repository/podcast.py; docs/podcast.md §6 "Server status").
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import 'podcast_models.dart';

/// The server has nothing to recap yet (409 cold_start / nothing_to_review).
class RecapNotReady implements Exception {
  RecapNotReady({required this.code, required this.answered, required this.needed, required this.message});
  final String code;
  final int answered;
  final int needed;
  final String message;
}

class PodcastApi {
  PodcastApi(this.api);
  final Api api;

  /// This week's recap script (built by the server on first open). Throws [RecapNotReady] on 409.
  Future<PodcastInfo> weekly({bool refresh = false}) async {
    try {
      final j = await api.post<Map<String, dynamic>>('/me/podcasts/weekly', data: {'refresh': refresh});
      return PodcastInfo.fromJson(j);
    } on ApiException catch (e) {
      final d = e.detail;
      if (e.status == 409 && d is Map) {
        throw RecapNotReady(
          code: '${d['code']}',
          answered: (d['answered'] as num?)?.toInt() ?? 0,
          needed: (d['needed'] as num?)?.toInt() ?? 8,
          message: '${d['message'] ?? ''}',
        );
      }
      rethrow;
    }
  }

  Future<String> text(String id) async {
    try {
      final r = await api.dio.get<String>('/me/podcasts/$id.txt', options: Options(responseType: ResponseType.plain));
      return r.data ?? '';
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Contributor: the deeper version of a script. Takes about 80 s; the same script comes back if it can't be made now.
  Future<PodcastInfo> upgrade(String id) async {
    try {
      final r = await api.dio.post<Map<String, dynamic>>(
        '/me/podcasts/$id/upgrade',
        options: Options(receiveTimeout: const Duration(minutes: 3)),
      );
      return PodcastInfo.fromJson(r.data ?? const {});
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<void> delete(String id) => api.delete<dynamic>('/me/podcasts/$id');

  /// Custom podcasts from the last week that the phone has no audio for yet (no script bodies).
  Future<List<PodcastDraft>> drafts({Set<String> saved = const {}}) async {
    final j = await api.get<Map<String, dynamic>>('/me/podcasts');
    return customDrafts(j['podcasts'] as List? ?? const [], DateTime.now(), saved: saved);
  }

  /// One stored podcast with its script.
  Future<PodcastInfo> get(String id) async =>
      PodcastInfo.fromJson(await api.get<Map<String, dynamic>>('/me/podcasts/$id'));

  /// A custom podcast (Pro / Contributor). 402/429 come back as paywall [ApiException]s; 409 as [RecapNotReady].
  Future<PodcastInfo> custom({
    required String source,
    List<String> topics = const [],
    int days = 30,
    int minutes = 10,
  }) async {
    try {
      final j = await api.post<Map<String, dynamic>>(
        '/me/podcasts',
        data: {
          'kind': 'custom',
          'config': {'source': source, 'topics': topics, 'days': days, 'minutes': minutes},
        },
      );
      return PodcastInfo.fromJson(j);
    } on ApiException catch (e) {
      final d = e.detail;
      if (e.status == 409 && d is Map) {
        throw RecapNotReady(
          code: '${d['code']}',
          answered: (d['answered'] as num?)?.toInt() ?? 0,
          needed: 0,
          message: '${d['message'] ?? ''}',
        );
      }
      rethrow;
    }
  }

  /// Topics with missed questions in the last [days] days, most-missed first (the custom podcast's picker).
  Future<List<MissedTopic>> topics({int days = 90}) async {
    final j = await api.get<Map<String, dynamic>>('/me/podcasts/topics', query: {'days': days});
    return [
      for (final t in (j['topics'] as List? ?? const []))
        MissedTopic('${(t as Map)['topic']}', (t['missed'] as num?)?.toInt() ?? 0),
    ];
  }
}

class MissedTopic {
  const MissedTopic(this.topic, this.missed);
  final String topic;
  final int missed;
}

final podcastApiProvider = Provider<PodcastApi>((ref) => PodcastApi(ref.watch(apiProvider)));

/// A custom podcast script on the server that has not been turned into audio on this phone.
class PodcastDraft {
  const PodcastDraft({required this.id, required this.title, required this.seconds});
  final String id;
  final String title;
  final double seconds;
}

/// Ready custom scripts from the last 7 days, newest first, minus the ones already saved as audio.
List<PodcastDraft> customDrafts(List<dynamic> rows, DateTime now, {Set<String> saved = const {}}) {
  final cutoff = now.subtract(const Duration(days: 7));
  return [
    for (final r in rows)
      if (r is Map &&
          r['kind'] == 'custom' &&
          r['status'] == 'ready' &&
          !saved.contains('${r['id']}') &&
          (DateTime.tryParse('${r['created_at']}')?.isAfter(cutoff) ?? false))
        PodcastDraft(
          id: '${r['id']}',
          title: '${r['title'] ?? ''}',
          seconds: (r['est_seconds'] as num?)?.toDouble() ?? 0,
        ),
  ];
}

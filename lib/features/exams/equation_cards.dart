import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:outstagram/core/l10n/tr.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/bouncer.dart';
import '../../core/ui/equation_menu.dart';
import '../../core/ui/math_text.dart';

/// Daily Review 2.0 Phase 3 (docs/review-mix.md): equation cards. The server makes one per formula of a question
/// you got wrong (the question's `key_equations`) and one per saved equation (GET /me/recall?kind=equation).
/// The front asks for the formula by name, the back shows the LaTeX, and you grade yourself: Again / Hard / Good
/// (same Leitner boxes as the question cards). The last server copy is cached under [_cacheKey] so the deck works
/// offline; grades made offline wait in [_pendingKey] ([[card id, grade], ...]) until the next sync.
/// Without an account ([StudyOnly]) the deck is the equations saved on this phone, and nothing is sent.
class EquationCards {
  EquationCards._();
  static final instance = EquationCards._();
  static String get _cacheKey => StudyOnly.active ? StudyOnly.equationsKey : 'recall_eq_cache_v1';
  static const _pendingKey = 'recall_eq_pending_v1';
  static const gaps = [1, 3, 7, 14, 30];
  static const perSession = 20;

  Future<List<EquationCard>> _cached() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw == null) return [];
      return [
        for (final c in jsonDecode(raw) as List)
          if (EquationCard.fromJson(Map<String, dynamic>.from(c as Map)) case final EquationCard e) e,
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveCache(List<EquationCard> cards) async =>
      (await SharedPreferences.getInstance()).setString(_cacheKey, jsonEncode([for (final c in cards) c.toJson()]));

  Future<List<List<Object>>> _pending() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_pendingKey);
      if (raw == null) return [];
      return [
        for (final e in jsonDecode(raw) as List) [((e as List)[0] as num).toInt(), '${e[1]}'],
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _savePending(List<List<Object>> p) async =>
      (await SharedPreferences.getInstance()).setString(_pendingKey, jsonEncode(p));

  /// Saved equations without an account, newest first.
  Future<List<EquationCard>> local() => _cached();

  Future<EquationCard> addLocal(String latex) async {
    final all = await _cached();
    for (final c in all) {
      if (c.latex == latex.trim()) return c;
    }
    final now = DateTime.now();
    final id = all.fold(now.millisecondsSinceEpoch, (m, c) => max(m, c.id + 1));
    final card = EquationCard(id: id, latex: latex.trim(), source: 'saved', box: 0, dueAt: now);
    await _saveCache([card, ...all].take(300).toList());
    return card;
  }

  Future<void> removeLocal(int id) async => _saveCache([for (final c in await _cached()) if (c.id != id) c]);

  /// Send waiting grades, then refresh the cache. Throws when offline.
  @visibleForTesting
  Future<void> sync(Api api) async {
    final pending = await _pending();
    while (pending.isNotEmpty) {
      final p = pending.first;
      try {
        await api.post<dynamic>('/me/recall/grade', data: {'card_id': p[0], 'grade': p[1]});
      } on ApiException catch (e) {
        if (e.isNetwork) rethrow; // a deleted card (404) is dropped, offline keeps the queue
      }
      pending.removeAt(0);
      await _savePending(pending);
    }
    final d = await api.get<Map<String, dynamic>>('/me/recall', query: {'kind': 'equation', 'limit': 2000});
    await _saveCache([
      for (final c in d['cards'] as List? ?? const [])
        if (c is Map)
          if (EquationCard.fromJson(Map<String, dynamic>.from(c)) case final EquationCard e) e,
    ]);
  }

  /// Due cards (most overdue first) plus counts for the header.
  Future<EquationDeck> deck({Api? api}) async {
    if (api != null && !StudyOnly.active) {
      try {
        await sync(api).timeout(const Duration(seconds: 8));
      } catch (_) {
        // offline: the cached copy
      }
    }
    final all = await _cached();
    final now = DateTime.now();
    final due = [
      for (final c in all)
        if (!c.learnt && !c.dueAt.isAfter(now)) c,
    ]..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return EquationDeck(
      due.take(perSession).toList(),
      total: all.length,
      due: due.length,
      learnt: all.where((c) => c.learnt).length,
    );
  }

  /// Updates the cached schedule at once (works offline), then tells the server; a failed send is retried by [sync].
  Future<void> grade(EquationCard c, String grade, {Api? api}) async {
    var sent = false;
    if (api != null && !StudyOnly.active) {
      try {
        await api
            .post<dynamic>('/me/recall/grade', data: {'card_id': c.id, 'grade': grade})
            .timeout(const Duration(seconds: 8));
        sent = true;
      } catch (_) {}
    }
    if (StudyOnly.active) {
      await StudyOnly.markStudied();
    } else if (!sent) {
      await _savePending([
        ...await _pending(),
        [c.id, grade],
      ]);
    }
    final all = await _cached();
    final i = all.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      all[i] = all[i].graded(grade, DateTime.now());
      await _saveCache(all);
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in [_cacheKey, _pendingKey]) {
      await prefs.remove(k);
    }
  }
}

class EquationCard {
  const EquationCard({
    required this.id,
    required this.latex,
    this.name,
    this.when,
    this.source,
    required this.box,
    required this.dueAt,
  });
  final int id;
  final String latex;
  final String? name, when, source;
  final int box;
  final DateTime dueAt;

  bool get learnt => box >= EquationCards.gaps.length;
  bool get saved => source == 'saved';

  static EquationCard? fromJson(Map<String, dynamic> j) {
    final data = j['data'] is Map ? Map<String, dynamic>.from(j['data'] as Map) : const <String, dynamic>{};
    final latex = '${j['latex'] ?? data['latex'] ?? ''}'.trim();
    final id = (j['id'] as num?)?.toInt();
    final raw = '${j['due_at'] ?? ''}';
    // server times are naive UTC; the cache stores ISO with Z
    final due = DateTime.tryParse(raw.endsWith('Z') || raw.contains('+') ? raw : '${raw}Z');
    if (id == null || latex.isEmpty || due == null) return null;
    String? s(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
    return EquationCard(
      id: id,
      latex: latex,
      name: s(j['name'] ?? data['name']),
      when: s(j['when'] ?? data['when']),
      source: s(j['source'] ?? data['source']),
      box: (j['box'] as num?)?.toInt() ?? 0,
      dueAt: due,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'latex': latex,
    'name': name,
    'when': when,
    'source': source,
    'box': box,
    'due_at': dueAt.toUtc().toIso8601String(),
  };

  /// Same rules as the server (recall.apply_grade): good -> next box; hard -> same box, half the gap (≥ 1 day);
  /// again -> box 0, due now.
  EquationCard graded(String grade, DateTime now) {
    const g = EquationCards.gaps;
    var b = box;
    DateTime due;
    if (grade == 'good') {
      b = min(box + 1, g.length);
      due = b >= g.length ? now : now.add(Duration(days: g[min(b - 1, g.length - 1)]));
    } else if (grade == 'hard') {
      due = now.add(Duration(days: max(1, g[min(box, g.length - 1)] ~/ 2)));
    } else {
      b = 0;
      due = now;
    }
    return EquationCard(id: id, latex: latex, name: name, when: when, source: source, box: b, dueAt: due);
  }
}

class EquationDeck {
  const EquationDeck(this.cards, {required this.total, required this.due, required this.learnt});
  final List<EquationCard> cards;
  final int total, due, learnt;
}

final equationDeckProvider = FutureProvider.autoDispose<EquationDeck>(
  (ref) => EquationCards.instance.deck(api: ref.read(apiProvider)),
);

/// The Equations tab of `/exams/flashcards`: recall each formula, then grade yourself.
class EquationReview extends ConsumerStatefulWidget {
  const EquationReview({super.key});

  @override
  ConsumerState<EquationReview> createState() => _EquationReviewState();
}

class _EquationReviewState extends ConsumerState<EquationReview> {
  List<EquationCard>? _queue;
  var _shown = false;
  var _done = 0;

  Future<void> _grade(String grade) async {
    final q = _queue!;
    final c = q.removeAt(0);
    HapticFeedback.selectionClick();
    setState(() {
      if (grade == 'again') q.add(c); // once more later in this session
      if (grade != 'again') _done++;
      _shown = false;
    });
    await EquationCards.instance.grade(c, grade, api: ref.read(apiProvider));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ref
        .watch(equationDeckProvider)
        .when(
          loading: () => const Bouncer(),
          error: (e, _) => Center(child: Text('$e')),
          data: (d) {
            _queue ??= [...d.cards];
            final q = _queue!;
            if (d.total == 0) {
              return _Note(
                icon: Icons.functions_rounded,
                text: StudyOnly.active ? tr('No saved equations yet. Press and hold an equation in an explanation to save it here.') : tr(
                  'No formulas yet. When you miss a question, the formulas it needed show up here. '
                  'Equations you save do too.',
                ),
              );
            }
            if (q.isEmpty) {
              return _Note(
                icon: Icons.celebration_outlined,
                text: _done > 0
                    ? tr('Well done! {p0} formulas revised. Come back later for the next round.', {'p0': _done})
                    : tr('No formulas due right now. Come back later for the next round.'),
                footer: tr('{p0} formulas · {p1} learnt', {'p0': d.total, 'p1': d.learnt}),
              );
            }
            final c = q.first;
            final open = c.name == null && c.when == null; // nothing to ask by: show it, ask what it means
            final shown = _shown || open;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: _done / (_done + q.length)),
                Expanded(
                  child: ListView(
                    key: ValueKey('eq-${c.id}'),
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
                    children: [
                      Text(
                        c.saved ? tr('Saved equation') : tr('From a question you missed'),
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        c.name != null
                            ? tr('Formula for {name}?', {'name': c.name!})
                            : open
                            ? tr('Do you know what this means and when to use it?')
                            : tr('Which equation fits?'),
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.3),
                      ),
                      if (c.when != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          tr('When: {when}', {'when': c.when!}),
                          style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant, height: 1.35),
                        ),
                      ],
                      const SizedBox(height: 24),
                      Container(
                        key: const Key('eq-back'),
                        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: shown
                            ? SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: MathText(
                                  '\$\$${c.latex}\$\$',
                                  style: const TextStyle(fontSize: 18),
                                  onPickEquation: (latex, display) => showEquationMenu(context, ref, latex, display, const EquationSource(source: 'question')),
                                ),
                              )
                            : Center(
                                child: Text(
                                  tr('Say it or write it down, then check.'),
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: !shown
                        ? FilledButton(
                            key: const Key('eq-show'),
                            onPressed: () => setState(() => _shown = true),
                            child: Text(tr('Show formula')),
                          )
                        : Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  key: const Key('eq-again'),
                                  onPressed: () => _grade('again'),
                                  child: FittedBox(child: Text(tr('Again'))),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  key: const Key('eq-hard'),
                                  onPressed: () => _grade('hard'),
                                  child: FittedBox(child: Text(tr('Hard'))),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton(
                                  key: const Key('eq-good'),
                                  onPressed: () => _grade('good'),
                                  child: FittedBox(child: Text(tr('Good'))),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.footer});
  final IconData icon;
  final String text;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: cs.primary),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (footer != null) ...[
              const SizedBox(height: 8),
              Text(footer!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

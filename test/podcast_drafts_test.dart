import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/podcast/podcast_api.dart';
import 'package:outstagram/features/podcast/podcast_models.dart';

void main() {
  test('only a script the server offers to deepen is upgradable', () {
    expect(PodcastInfo.fromJson({'id': 'a', 'can_upgrade': true}).canUpgrade, isTrue);
    expect(PodcastInfo.fromJson({'id': 'a', 'can_upgrade': false}).canUpgrade, isFalse);
    expect(PodcastInfo.fromJson({'id': 'a'}).canUpgrade, isFalse); // older servers
  });

  final now = DateTime(2026, 12, 22, 12);
  Map<String, dynamic> row(String id, {String kind = 'custom', String status = 'ready', int daysAgo = 0}) => {
    'id': id,
    'kind': kind,
    'status': status,
    'title': 'T $id',
    'est_seconds': 300,
    'created_at': now.subtract(Duration(days: daysAgo)).toIso8601String(),
  };

  test('only ready custom scripts from the last week without saved audio', () {
    final d = customDrafts(
      [row('a'), row('b', kind: 'weekly'), row('c', status: 'failed'), row('d', daysAgo: 8), row('e'), 'junk'],
      now,
      saved: {'e'},
    );
    expect(d.map((x) => x.id), ['a']);
    expect(d.single.title, 'T a');
    expect(d.single.seconds, 300);
  });
}

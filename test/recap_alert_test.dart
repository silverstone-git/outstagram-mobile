import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/streak/local_alerts.dart';

void main() {
  test('practised this week -> next Monday 09:00', () {
    // Wed 2026-12-23
    final at = RecapAlerts.nextAt(DateTime(2026, 12, 23, 20, 15), {'2026-12-22'});
    expect(at, DateTime(2026, 12, 28, 9));
  });
  test('Sunday night still points at the coming Monday', () {
    expect(RecapAlerts.nextAt(DateTime(2026, 12, 27, 23), {'2026-12-27'}), DateTime(2026, 12, 28, 9));
  });
  test('nothing this week (only last week) -> no alert', () {
    expect(RecapAlerts.nextAt(DateTime(2026, 12, 23), {'2026-12-20', '2026-12-18'}), isNull);
    expect(RecapAlerts.nextAt(DateTime(2026, 12, 23), const {}), isNull);
  });
}

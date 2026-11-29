import 'package:flutter_test/flutter_test.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/core/security/pin_rules.dart';
import 'package:scrollvow/core/utilities/clock.dart';
import 'package:scrollvow/core/utilities/time_format.dart';

void main() {
  group('TimeFormat', () {
    test('minute of day in 12 and 24 hour form', () {
      expect(TimeFormat.minuteOfDay(0, use24Hour: false), '12:00 AM');
      expect(TimeFormat.minuteOfDay(540, use24Hour: false), '9:00 AM');
      expect(TimeFormat.minuteOfDay(720, use24Hour: false), '12:00 PM');
      expect(TimeFormat.minuteOfDay(1025, use24Hour: false), '5:05 PM');
      expect(TimeFormat.minuteOfDay(1439, use24Hour: false), '11:59 PM');
      expect(TimeFormat.minuteOfDay(540, use24Hour: true), '09:00');
      expect(TimeFormat.minuteOfDay(1380, use24Hour: true), '23:00');
    });

    test('ranges mark the next day', () {
      expect(TimeFormat.range(540, 1020, use24Hour: false), '9:00 AM – 5:00 PM');
      expect(TimeFormat.range(1380, 420, use24Hour: true), '23:00 – 07:00 (next day)');
    });

    test('durations', () {
      expect(TimeFormat.minutes(45), '45 min');
      expect(TimeFormat.minutes(480), '8 h');
      expect(TimeFormat.minutes(450), '7 h 30 min');
      expect(TimeFormat.minutes(0), '0 min');
      expect(TimeFormat.hours(2400), '40');
      expect(TimeFormat.hours(450), '7.5');
      expect(TimeFormat.hours(0), '0');
    });

    test('delays', () {
      expect(TimeFormat.delay(60), '1 hour');
      expect(TimeFormat.delay(240), '4 hours');
      expect(TimeFormat.delay(1440), '1 day');
      expect(TimeFormat.delay(4320), '3 days');
      expect(TimeFormat.delay(90), '90 minutes');
    });

    test('distance to a moment', () {
      final now = DateTime(2026, 3, 2, 10);
      expect(TimeFormat.until(DateTime(2026, 3, 2, 10, 0, 20), now), 'now');
      expect(TimeFormat.until(DateTime(2026, 3, 2, 10, 5), now), 'in 5 min');
      expect(TimeFormat.until(DateTime(2026, 3, 2, 13), now), 'in 3 h');
      expect(TimeFormat.until(DateTime(2026, 3, 2, 12, 10), now), 'in 2 h 10 min');
      expect(TimeFormat.until(DateTime(2026, 3, 3, 12), now), 'in 1 day');
      expect(TimeFormat.until(DateTime(2026, 3, 5, 10), now), 'in 3 days');
      expect(TimeFormat.until(DateTime(2026, 3, 1), now), 'now');
    });

    test('moments are shown relative to today', () {
      final now = DateTime(2026, 3, 2, 10);
      expect(TimeFormat.moment(DateTime(2026, 3, 2, 17), now, use24Hour: false), '5:00 PM');
      expect(TimeFormat.moment(DateTime(2026, 3, 3, 7), now, use24Hour: false), 'Tue 7:00 AM');
      expect(TimeFormat.moment(DateTime(2026, 3, 20, 7), now, use24Hour: true), '20 Mar, 07:00');
    });

    test('day keys round-trip', () {
      final day = DateTime(2026, 3, 2);
      expect(TimeFormat.dayKey(DateTime(2026, 3, 2, 23, 59)), 20260302);
      expect(TimeFormat.dayFromKey(20260302), day);
      expect(TimeFormat.dayKey(DateTime(2026, 12, 31)), 20261231);
    });
  });

  group('PinRules', () {
    test('accepts reasonable PINs', () {
      expect(PinRules.problemWith('4821'), isNull);
      expect(PinRules.problemWith('13579'), isNull);
      expect(PinRules.problemWith('90210773'), isNull);
    });

    test('rejects the wrong length', () {
      expect(PinRules.problemWith('123'), isNotNull);
      expect(PinRules.problemWith('123456789'), isNotNull);
      expect(PinRules.problemWith(''), isNotNull);
    });

    test('rejects anything that is not a digit', () {
      expect(PinRules.problemWith('12a4'), contains('digits'));
      expect(PinRules.problemWith('12 4'), contains('digits'));
      expect(PinRules.problemWith('١٢٣٤'), contains('digits'));
    });

    test('rejects repeated and sequential digits', () {
      for (final pin in const ['0000', '777777', '1234', '456789', '4321', '98765']) {
        expect(PinRules.problemWith(pin), contains('too easy'), reason: pin);
      }
    });
  });

  group('ManualClock', () {
    test('only moves when told to', () {
      final clock = ManualClock(DateTime(2026, 3, 2, 10));
      expect(clock.now(), DateTime(2026, 3, 2, 10));
      clock.advance(const Duration(hours: 2));
      expect(clock.now(), DateTime(2026, 3, 2, 12));
      clock.set(DateTime(2026, 1, 1));
      expect(clock.now(), DateTime(2026, 1, 1));
    });
  });

  group('models', () {
    test('selection descriptions', () {
      expect(SelectionSummary.empty.description, 'Nothing selected');
      expect(
        const SelectionSummary(
          applicationCount: 1,
          categoryCount: 0,
          webDomainCount: 0,
        ).description,
        '1 app',
      );
      expect(
        const SelectionSummary(
          applicationCount: 3,
          categoryCount: 2,
          webDomainCount: 1,
        ).description,
        '3 apps, 2 categories, 1 website',
      );
    });

    test('pending change progress is bounded', () {
      PendingChange change(int credited) => PendingChange(
        id: 'c',
        kind: PolicyOperationKind.setStrictMode,
        targetKey: 'strictMode',
        summary: 'Turn off strict mode',
        createdAt: DateTime(2026, 3, 2),
        effectiveAt: DateTime(2026, 3, 3),
        requiredSeconds: 100,
        creditedSeconds: credited,
        reasons: const [ReductionReason.strictModeDisabled],
        isReady: false,
      );
      expect(change(0).progress, 0);
      expect(change(50).progress, 0.5);
      expect(change(500).progress, 1);
    });

    test('monitoring health', () {
      final healthy = MonitoringReport(
        requested: 2,
        registered: 2,
        failures: const [],
        at: DateTime(2026),
      );
      final partial = MonitoringReport(
        requested: 2,
        registered: 1,
        failures: const [],
        at: DateTime(2026),
      );
      expect(healthy.isHealthy, isTrue);
      expect(partial.isHealthy, isFalse);
    });
  });
}

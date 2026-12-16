import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollvow/app/routes.dart';
import 'package:scrollvow/core/platform/protection_models.dart';
import 'package:scrollvow/features/backup/domain/backup_document.dart';
import 'package:scrollvow/features/reset/data/reset_store.dart';

import '../../support/fixtures.dart';
import '../../support/test_app.dart';

BackupDocument _document() => BackupDocument(
  createdAt: DateTime.utc(2026, 12, 13, 9),
  activation: const ActivationRequest(
    schedules: [Fixtures.office, Fixtures.sleep, Fixtures.vowEvening],
    strictMode: true,
    cooldownMinutes: 120,
    denyAppRemoval: false,
    selectionLists: [SelectionList(slot: 1, name: 'Social')],
    vows: [Fixtures.evenings],
    budgets: [UsageBudget(slot: 0, minutesPerDay: 45)],
  ),
  shieldMessages: const [
    ShieldMessage('More evenings with the kids'),
    ShieldMessage('Day by day', vowId: 'evenings'),
  ],
  resetAlternatives: const ['Walk round the block', 'Read ten pages'],
);

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('the backup document', () {
    test('survives a round trip', () {
      final decoded = BackupDocument.decode(_document().encode())!;
      expect(decoded.activation.schedules, _document().activation.schedules);
      expect(decoded.activation.strictMode, isTrue);
      expect(decoded.activation.cooldownMinutes, 120);
      expect(decoded.activation.selectionLists!.single.name, 'Social');
      expect(decoded.activation.vows, [Fixtures.evenings]);
      expect(decoded.activation.budgets!.single.minutesPerDay, 45);
      expect(decoded.shieldMessages, _document().shieldMessages);
      expect(decoded.resetAlternatives, ['Walk round the block', 'Read ten pages']);
      expect(decoded.createdAt.toUtc(), DateTime.utc(2026, 12, 13, 9));
    });

    test('holds no PIN, code, key or token', () {
      final text = _document().encode();
      for (final word in ['pin', 'secret', 'token', 'vowKey', 'partner']) {
        expect(text.toLowerCase(), isNot(contains(word.toLowerCase())), reason: word);
      }
    });

    test('anything else is refused whole', () {
      expect(BackupDocument.decode('not json'), isNull);
      expect(BackupDocument.decode('{"format":"other","version":1}'), isNull);
      expect(
        BackupDocument.decode(_document().encode().replaceFirst('"version":1', '"version":2')),
        isNull,
      );
      expect(
        BackupDocument.decode(
          _document().encode().replaceFirst('"strictMode":true', '"strictMode":"yes"'),
        ),
        isNull,
      );
    });

    test('describes itself for the confirmation', () {
      expect(_document().describe(), [
        '3 schedules',
        '1 vow',
        '1 named blocked list',
        '1 daily limit',
        'Strict mode on',
        '2 shield messages',
        '2 alternatives to scrolling',
      ]);
    });
  });

  group('the screens', () {
    late TestHarness harness;

    setUp(() => harness = TestHarness());
    tearDown(() => harness.dispose());

    testWidgets('Back up seals the configuration with a passphrase given twice', (tester) async {
      useTallSurface(tester);
      harness.gateway.seedActivePolicy(
        schedules: const [Fixtures.office, Fixtures.sleep],
        vows: const [],
      );
      await harness.pumpApp(tester);
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(Routes.backup);
      await settle(tester);

      bool saveEnabled() =>
          tester.widget<FilledButton>(find.byKey(const Key('backup-save'))).onPressed != null;
      expect(saveEnabled(), isFalse);
      await tester.enterText(find.byKey(const Key('backup-passphrase')), 'correct horse');
      await tester.enterText(find.byKey(const Key('backup-passphrase-repeat')), 'correct house');
      await settle(tester);
      expect(find.text('The two passphrases differ.'), findsOneWidget);
      expect(saveEnabled(), isFalse);

      await tester.enterText(find.byKey(const Key('backup-passphrase-repeat')), 'correct horse');
      await settle(tester);
      await _tap(tester, 'backup-save');

      final (contents, passphrase) = harness.gateway.exportedBackup!;
      expect(passphrase, 'correct horse');
      final document = BackupDocument.decode(contents)!;
      expect(document.activation.schedules.map((schedule) => schedule.id), ['office', 'sleep']);
      expect(find.text('Backup saved.'), findsOneWidget);
    });

    testWidgets('a backup is restored only as a first activation, after every check', (
      tester,
    ) async {
      useTallSurface(tester);
      harness.gateway
        ..nextPickedBackup = (_document().encode(), 'correct horse')
        ..pickReturnsFile = true;
      await harness.pumpApp(tester);
      await _tap(tester, 'restore-link');
      expect(find.text('Restore a backup'), findsOneWidget);

      await _tap(tester, 'restore-pick');
      await tester.enterText(find.byKey(const Key('restore-passphrase')), 'wrong horse');
      await settle(tester);
      await _tap(tester, 'restore-open');
      expect(find.text('That passphrase does not open this backup.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('restore-passphrase')), 'correct horse');
      await settle(tester);
      await _tap(tester, 'restore-open');
      expect(find.text('• 3 schedules'), findsOneWidget);

      bool activateEnabled() =>
          tester.widget<FilledButton>(find.byKey(const Key('restore-activate'))).onPressed != null;
      await _tap(tester, 'restore-confirm');
      expect(
        activateEnabled(),
        isFalse,
        reason: 'Screen Time access and the apps are still needed',
      );

      await _tap(tester, 'restore-authorize');
      await _tap(tester, 'restore-choose-apps');
      await letSnackBarsExpire(tester);
      expect(activateEnabled(), isTrue);
      expect((await harness.gateway.getPolicy()).isActivated, isFalse);

      await _tap(tester, 'restore-activate');

      final policy = await harness.gateway.getPolicy();
      expect(policy.isActivated, isTrue);
      expect(policy.schedules.map((schedule) => schedule.id), ['office', 'sleep', 'vow-evening']);
      expect(policy.vows.single.id, 'evenings');
      expect(harness.gateway.approvedShieldMessages, _document().shieldMessages);
      final alternatives = await ResetStore(harness.database).alternatives();
      expect(alternatives.map((alternative) => alternative.label), [
        'Walk round the block',
        'Read ten pages',
      ]);
      expect(find.byType(NavigationBar), findsOneWidget);
    });
  });
}

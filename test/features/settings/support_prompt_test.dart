import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kitabkhana/app/app_config.dart' show kDonateUrl;
import 'package:kitabkhana/app/settings_providers.dart';
import 'package:kitabkhana/data/db/app_database.dart';
import 'package:kitabkhana/features/settings/application/support_prompt.dart';
import 'package:kitabkhana/features/settings/presentation/support_prompt_dialog.dart';

import '../../helpers/fake_launcher.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late SupportPrompt prompt;

  setUp(() {
    db = createTestDb();
    prompt = SupportPrompt(db);
  });
  tearDown(() => db.close());

  group('SupportPrompt', () {
    test('asks after every second finished book', () async {
      final asks = <bool>[
        for (var i = 0; i < 6; i++) await prompt.recordFinish(),
      ];
      expect(asks, <bool>[false, true, false, true, false, true]);
    });

    test('never asks again once turned off', () async {
      await prompt.recordFinish();
      await prompt.turnOff();
      for (var i = 0; i < 4; i++) {
        expect(await prompt.recordFinish(), isFalse);
      }
    });

    test('keeps counting across instances', () async {
      expect(await prompt.recordFinish(), isFalse);
      expect(await SupportPrompt(db).recordFinish(), isTrue);
    });
  });

  group('dialog', () {
    late FakeLauncher launcher;

    /// Lets the real database work behind the prompt finish.
    Future<void> settle(WidgetTester t) async {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pumpAndSettle();
    }

    Future<void> finishOne(WidgetTester t) async {
      await t.tap(find.text('finish'));
      await settle(t);
    }

    Future<void> pump(WidgetTester t) async {
      launcher = FakeLauncher();
      final container = ProviderContainer(
        overrides: [
          supportPromptProvider.overrideWithValue(prompt),
          externalLauncherProvider.overrideWithValue(launcher),
        ],
      );
      addTearDown(container.dispose);
      await pumpThemed(
        t,
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => maybeAskForSupport(context, ref),
              child: const Text('finish'),
            ),
          ),
        ),
      );
    }

    testWidgets('shows on the second book and opens Ko-fi', (t) async {
      await pump(t);
      await finishOne(t);
      await t.pumpAndSettle();
      expect(find.text('Enjoying Kitabkhana?'), findsNothing);
      await finishOne(t);
      await t.pumpAndSettle();
      expect(find.text('Enjoying Kitabkhana?'), findsOneWidget);
      await t.tap(find.text('Buy me a coffee'));
      await settle(t);
      await t.pumpAndSettle();
      expect(find.text('Enjoying Kitabkhana?'), findsNothing);
      expect(launcher.opened, <Uri>[Uri.parse(kDonateUrl)]);
    });

    testWidgets("Don't ask again stops it for good", (t) async {
      await pump(t);
      await finishOne(t);
      await finishOne(t);
      await t.pumpAndSettle();
      await t.tap(find.text("Don't ask again"));
      await settle(t);
      for (var i = 0; i < 4; i++) {
        await finishOne(t);
        await t.pumpAndSettle();
        expect(find.text('Enjoying Kitabkhana?'), findsNothing);
      }
      expect(launcher.opened, isEmpty);
    });
  });
}

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kitabkhana/app/locale_provider.dart';
import 'package:kitabkhana/features/settings/domain/app_settings.dart';

import '../test/matrix/matrix.dart';

/// Temporary: every main screen in Bangla and Hindi on a real device, at
/// normal and 200% text. Fails on overflow or exceptions, saves a screenshot
/// per screen to the app's temp folder, and prints visible text that contains
/// Latin letters so untranslated strings can be spotted.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const size = Size(384, 832); // Galaxy A35: 1080x2340 at 2.8125 dpr.
  final outDir = Directory('${Directory.systemTemp.path}/locale_tour')
    ..createSync(recursive: true);

  for (final lang in <AppLanguage>[AppLanguage.bn, AppLanguage.hi]) {
    for (final scale in <double>[1, 2]) {
      for (final screen in matrixScreens) {
        final id = '${lang.name}_${screen.name}_x${scale.toInt()}';
        testWidgets(id, (t) async {
          final h = await openMatrixScreen(
            t,
            screen,
            size: size,
            textScale: scale,
          );
          final c = ProviderScope.containerOf(
            t.element(find.byType(MaterialApp).first),
          );
          c.read(languageControllerProvider.notifier).set(lang);
          await t.pumpAndSettle();

          final latin = <String>{};
          for (final e in find.byType(RichText).evaluate()) {
            final s = (e.widget as RichText).text.toPlainText().trim();
            if (RegExp('[A-Za-z]{2,}').hasMatch(s)) latin.add(s);
          }
          debugPrint('LATIN $id: ${latin.join(' | ')}');

          await t.runAsync(() async {
            final layer =
                t.binding.renderViews.first.debugLayer! as OffsetLayer;
            final ui.Image img = await layer.toImage(Offset.zero & size);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            File('${outDir.path}/$id.png')
                .writeAsBytesSync(bytes!.buffer.asUint8List());
          });

          void findOverflow(RenderObject r) {
            if (r is RenderFlex && r.toStringShort().contains('OVERFLOWING')) {
              final texts = <String>[];
              void collect(RenderObject o) {
                if (o is RenderParagraph) texts.add(o.text.toPlainText());
                o.visitChildren(collect);
              }

              collect(r);
              debugPrint(
                'OVERFLOW $id: ${r.size} creator=${r.debugCreator}\n'
                '  texts=${texts.join(' | ')}',
              );
            }
            r.visitChildren(findOverflow);
          }

          findOverflow(t.binding.renderViews.first);
          expect(t.takeException(), isNull);
          await closeMatrixScreen(t, h);
        });
      }
    }
  }
}

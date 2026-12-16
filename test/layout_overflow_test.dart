import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/main.dart';
import 'package:prism_ui/navigation_dock.dart' show NavigationDock;

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];

  testWidgets(
    'no horizontal overflow at 1280x800@1.0x and 520x680@2.0x',
    skip: bundle == null,
    (tester) async {
      late Directory temporary;
      late AppModel model;
      await tester.runAsync(() async {
        temporary = await Directory.systemTemp.createTemp('kazenlo-ui-');
        model = await AppModel.load(
          bundledDirectory: bundle,
          profileDirectory: temporary,
        );
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          await model.core.stop();
          model.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await temporary.delete(recursive: true);
        });
      });

      // 1280x800 @ 1.0x (desktop)
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(Kazenlo(model));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // The glass dock creates tooltips only for truncated labels. Its
      // accessibility buttons exist at every text scale.
      Finder tab(String label) => find.descendant(
        of: find.byType(NavigationDock),
        matching: find.bySemanticsLabel(label),
      );
      for (final page in [...Destination.values.skip(1), Destination.overview]) {
        expect(tab(page.label), findsOneWidget);
        await tester.tap(tab(page.label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(ValueKey(page)), findsOneWidget);
      }

      // No elevated adapter needed for navigation, focus and text scaling.
      tester.view.physicalSize = const Size(1160, 760);
      tester.view.devicePixelRatio = 1.5;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(tab('概览')).dy,
        lessThanOrEqualTo(760 / 1.5),
      );
      tester.platformDispatcher.clearTextScaleFactorTestValue();

      // 520x680 @ 2.0x (narrow mobile-like viewport)
      tester.view.physicalSize = const Size(520, 680);
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpWidget(Kazenlo(model));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

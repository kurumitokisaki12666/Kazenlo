import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/design/glass.dart';
import 'package:kazenlo/mobile_overview.dart';
import 'package:kazenlo/mobile_settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];
  testWidgets(
    'mobile overview and settings in every glass mode',
    skip: bundle == null,
    (tester) async {
      late Directory dir;
      late AppModel model;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('mobile-glass-');
        model = await AppModel.load(
          bundledDirectory: bundle,
          profileDirectory: dir,
        );
      });
      addTearDown(() async {
        model.dispose();
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await dir.delete(recursive: true);
        });
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      for (final mode in GlassMode.values) {
        final enabled = mode != GlassMode.still;
        final live = mode == GlassMode.ultra || mode == GlassMode.balanced;
        Widget shell(Widget child) => MaterialApp(
          home: Scaffold(
            body: prism.Theme(
              data: prism.ThemeData(),
              child: prism.LiquidGlassScope(
                enabled: enabled,
                child: prism.LiquidGlassHost(
                  enabled: enabled,
                  child: GlassScene(mode: mode, child: child),
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(shell(MobileOverview(model, (_) {})));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('连接 VPN'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(GlassPanel),
            matching: find.byType(prism.LiquidGlass),
          ),
          live ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(shell(MobileSettingsPage(model)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/settings_page.dart';
import 'package:kazenlo/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];
  test('probe validation keeps invalid URLs out of the controller', () {
    for (final url in [
      '',
      'ftp://host',
      'http://',
      'http://a:65536',
      'https://a:0',
      'http://a b',
      'https://name:secret@a',
      'http://a/#part',
      'https://a\\path',
    ]) {
      expect(AppModel.validProbe(url), isFalse, reason: url);
    }
    expect(
      AppModel.validProbe('https://cp.cloudflare.com/generate_204'),
      isTrue,
    );
  });

  test(
    'terminal variables reflect active protocols, addresses and shell quoting',
    () {
      expect(terminalProxyCommand('CMD', null, null, null), isNull);
      expect(
        terminalProxyCommand('CMD', null, '0.0.0.0:8123', null),
        'set "HTTP_PROXY=http://127.0.0.1:8123" && set "HTTPS_PROXY=http://127.0.0.1:8123"',
      );
      expect(
        terminalProxyCommand('Bash', null, null, '[::]:9001'),
        'export all_proxy="socks5h://[::1]:9001"',
      );
      expect(
        terminalProxyCommand(
          'PowerShell',
          null,
          '127.0.0.1:8911',
          '127.0.0.1:8912',
        ),
        contains(r'$env:ALL_PROXY="socks5h://127.0.0.1:8912"'),
      );
      expect(terminalProxyCommand('CMD', '127.0.0.1:99&x', null, null), isNull);
    },
  );

  test(
    'desktop preferences persist and invalid changes do not replace them',
    () async {
      final dir = await Directory.systemTemp.createTemp('kazenlo-preferences-');
      Future<AppModel> load() =>
          AppModel.load(bundledDirectory: bundle, profileDirectory: dir);
      var model = await load();
      Future<void> shutdown() async {
        await model.core.stop();
        model.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      addTearDown(() async {
        await shutdown();
        await dir.delete(recursive: true);
      });
      expect(model.version, '0.3.6+win.064');
      expect(await model.saveProbe('https://example.org/status', 3000), isTrue);
      expect(await model.saveProbe('ftp://ignored', 3000), isFalse);
      expect(await model.saveProbe('https://example.org/status', 0), isFalse);
      await model.setCustomBypass('localhost\r\n127.*;localhost');
      await model.setAutoStartCore(false);
      await model.setAutomaticCheck(false);
      await model.setTheme(ThemeMode.light);
      await shutdown();
      model = await load();
      expect(model.autoStartCore, isFalse);
      expect(model.checkCoreAutomatically, isFalse);
      expect(model.theme, ThemeMode.light);
      expect(model.delayTimeoutMs, 3000);
      expect(model.delayTestUrl, 'https://example.org/status');
      expect(model.customBypass, 'localhost;127.*');
      await model.autoStartOnLaunch();
      expect(model.core.hasProcess, isFalse);
      final file = File('${dir.path}/settings.json');
      final obj = jsonDecode(await file.readAsString()) as Map;
      for (final previous in ['0.3.4', '0.3.5-rc.1', '0.3.5+win.063']) {
        await shutdown();
        obj['version'] = previous;
        await file.writeAsString(jsonEncode(obj));
        model = await load();
        expect(model.version, '0.3.6+win.064');
        expect(model.theme, ThemeMode.light);
        expect(model.delayTimeoutMs, 3000);
        expect(model.customBypass, 'localhost;127.*');
      }
      obj['delayTestUrl'] = 'file:///unsafe';
      obj['delayTimeoutMs'] = -1;
      obj['version'] = '0.3.5';
      await shutdown();
      await file.writeAsString(jsonEncode(obj));
      model = await load();
      expect(model.delayTimeoutMs, 5000);
      expect(model.delayTestUrl, AppModel.defaultProbe);
      expect(model.version, '0.3.6+win.064');
      expect(model.theme, ThemeMode.light);
    },
    skip: bundle == null,
  );

  testWidgets(
    'Windows settings fit both themes and preserve unsubmitted edits across tabs',
    (tester) async {
      late AppModel model;
      late Directory dir;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('kaz-settings-widget-');
        model = await AppModel.load(
          bundledDirectory: bundle,
          profileDirectory: dir,
        );
      });
      addTearDown(() async {
        tester.view.reset();
        await tester.runAsync(() async {
          model.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await dir.delete(recursive: true);
        });
      });
      for (final large in [false, true]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = large
            ? const Size(480, 680)
            : const Size(1120, 720);
        await tester.pumpWidget(
          MaterialApp(
            theme: large ? Desk.lightTheme : Desk.darkTheme,
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(large ? 1.5 : 1),
                ),
                child: SettingsPage(model),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final url = find.byKey(const ValueKey('probe-url'));
        await tester.ensureVisible(url);
        await tester.enterText(url, 'bad');
        await tester.ensureVisible(find.text('保存测速设置'));
        await tester.tap(find.text('保存测速设置'));
        await tester.pumpAndSettle();
        expect(find.textContaining('请输入完整'), findsOneWidget);
        for (final tab in ['代理与规则', '更新与备份', '常规与测速']) {
          final target = find.text(tab);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(tester.widget<TextField>(url).controller!.text, 'bad');
      }
    },
    skip: bundle == null,
  );
}

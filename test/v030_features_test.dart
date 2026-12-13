import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/config.dart';
import 'package:path/path.dart' as p;

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];

  test('SubscriptionUserinfo parses standard Clash header', () {
    final info = SubscriptionUserinfo.parseHeader(
      'upload=1073741824; download=2147483648; total=10737418240; expire=1900000000',
    );
    expect(info, isNotNull);
    expect(info!.used, 3 * 1024 * 1024 * 1024);
    expect(info.ratio, closeTo(0.3, 0.001));
    expect(info.expire, 1900000000);
  });

  test(
    'v0.3.0 live integration: YAML override prepend-rules, /rules, /rules/diagnose, diagnostics & backup',
    skip: bundle == null,
    () async {
      final temp = await Directory.systemTemp.createTemp('kazenlo-v030-');
      final model = await AppModel.load(
        bundledDirectory: bundle,
        profileDirectory: temp,
      );
      try {
        // 1. Privacy masking
        await model.setPrivacyMode(true);
        expect(
          model.maskSensitive('https://secret.example.com/sub 198.51.100.42'),
          'https://*** 198.51.*.*',
        );

        // 2. Global declarative YAML override + real AvenRoute v0.3.2 /rules & /rules/diagnose
        await model.setGlobalOverrideYaml(
          'prepend-rules:\n  - DOMAIN-SUFFIX,kazenlo-override.test,REJECT\n',
        );
        await model.toggleCore();
        expect(model.running, isTrue);

        await model.refreshRules();
        expect(model.rulesSnapshot, isNotNull);
        expect(model.rulesSnapshot!.rules, isNotEmpty);
        expect(model.rulesSnapshot!.rules.first.payload, 'kazenlo-override.test');
        expect(model.rulesSnapshot!.rules.first.proxy, 'REJECT');

        final diag = await model.diagnoseRule('sub.kazenlo-override.test');
        expect(diag, isNotNull);
        expect(diag!.index, 1);
        expect(diag.target, 'REJECT');

        final fallback = await model.diagnoseRule('example.com');
        expect(fallback, isNotNull);
        expect(fallback!.target, 'DIRECT');

        // 3. Sanitized diagnostics FFI check
        final diagPath = p.join(temp.path, 'diag.txt');
        model.native.sanitizeDiagnostics(
          configText:
              'secret: "super-secret"\npassword: my-pass\nurl: https://sub.example.org/token\n',
          logs: ['[info] test ok'],
          outputPath: diagPath,
          version: 'Kazenlo v0.3.0',
        );
        final report = await File(diagPath).readAsString();
        expect(report, isNot(contains('super-secret')));
        expect(report, isNot(contains('my-pass')));
        expect(report, isNot(contains('sub.example.org')));
        expect(report, contains('<REDACTED>'));
        expect(report, contains('<REDACTED_URL>'));

        // 4. Backup export & import FFI check
        final backupPath = p.join(temp.path, 'backup.json');
        final settingsPath = p.join(temp.path, 'settings.json');
        model.native.exportBackup(settingsPath, backupPath);
        expect(await File(backupPath).exists(), isTrue);
        final restoredPath = p.join(temp.path, 'restored.json');
        model.native.importBackup(backupPath, restoredPath);
        expect(await File(restoredPath).exists(), isTrue);
      } finally {
        await model.core.stop();
        model.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await temp.delete(recursive: true);
      }
    },
  );
}

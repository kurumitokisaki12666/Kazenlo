import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/config.dart';
import 'package:kazenlo/mobile_config_page.dart';
import 'package:yaml/yaml.dart';

void main() {
  test(
    'Android runtime preserves custom DNS, injects defaults once and pins listeners',
    () {
      for (final input in [
        'dns: # comment\n    enable: false\n    nameserver: [resolver.invalid]',
        'dns: {enable: false, nameserver: [resolver.invalid]}',
      ]) {
        final yaml = AppModel.prepareAndroidRuntimeYaml(
          '$input\ntun: {enable: true}\nexternal-controller: "0.0.0.0:1234"',
          enableTun: false,
        );
        final parsed = loadYaml(yaml);
        expect(parsed['tun']['enable'], false);
        expect(parsed['external-controller'], '127.0.0.1:1234');
        expect(parsed['dns']['nameserver'].single, 'resolver.invalid');
        expect(parsed['dns']['fake-ip-filter'], contains('+.stun.*.*'));
        expect(
          AppModel.prepareAndroidRuntimeYaml(yaml, enableTun: false),
          yaml,
        );
      }
    },
  );
  test('Android respects explicit filters', () {
    final yaml = AppModel.prepareAndroidRuntimeYaml(
      'dns: {fake-ip-filter: []}',
      enableTun: true,
    );
    expect(loadYaml(yaml)['dns']['fake-ip-filter'], isEmpty);
  });
  test('QR capacity counts UTF8 bytes', () {
    expect(canShareQr('示例'), isTrue);
    expect(canShareQr('示' * 1000), isFalse);
    expect(canShareQr(''), isFalse);
  });
  test('metadata can clear a subscription', () {
    final item = StoredProfile.fromJson({
      'id': 'a',
      'name': 'a',
      'text': '',
      'sourceUrl': 'example.invalid',
    });
    expect(item.copyWith(clearSourceUrl: true).sourceUrl, isNull);
    expect(item.copyWith(name: 'b').sourceUrl, item.sourceUrl);
  });
}

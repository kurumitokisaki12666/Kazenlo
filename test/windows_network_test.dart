import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/config.dart';
import 'package:kazenlo/core_process.dart';
import 'package:kazenlo/subscription_fetcher.dart';

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];
  test(
    'Windows input recognizes IPv6 node URLs and subscription authorities',
    () {
      for (final scheme in [
        'vless',
        'ss',
        'socks5',
        'hy2',
        'anytls',
        'trojan',
        'tuic',
      ]) {
        expect(
          SubscriptionFetcher.isNodeInput(
            '$scheme://user@[2001:db8::10]:443#test',
          ),
          isTrue,
        );
      }
      expect(
        SubscriptionFetcher.isNodeInput(
          base64.encode(utf8.encode('socks5://[::1]:1080#local')),
        ),
        isTrue,
      );
      expect(
        SubscriptionFetcher.isNodeInput('https://[::1]:8080/sub'),
        isFalse,
      );
      expect(
        SubscriptionFetcher.normalizeSubscriptionUrl('[2001:db8::2]:443/sub'),
        'https://[2001:db8::2]:443/sub',
      );
      expect(
        SubscriptionFetcher.normalizeSubscriptionUrl(
          '订阅 HTTPS://[2001:db8::4]:8443/s?a=1,2&b=3',
        ),
        'HTTPS://[2001:db8::4]:8443/s?a=1,2&b=3',
      );
    },
  );

  Future<AppModel> init() async {
    final dir = await Directory.systemTemp.createTemp('desktop-net-');
    final model = await AppModel.load(
      bundledDirectory: bundle,
      profileDirectory: dir,
    );
    addTearDown(() async {
      if (model.core.hasProcess) await model.core.stop();
      model.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      await dir.delete(recursive: true);
    });
    return model;
  }

  test('IPv6 subscription through the running local Mixed listener', () async {
    final m = await init();
    m.replace(
      const Profile('local.yaml', 'mixed-port: 0\nrules: ["MATCH,DIRECT"]\n'),
    );
    await m.saveAndApply();
    await m.toggleCore();
    expect(m.running, isTrue, reason: m.applyFailure);
    expect(m.liveTunAvailable, isTrue);
    final sub = await HttpServer.bind(
      InternetAddress.loopbackIPv6,
      0,
      v6Only: true,
    );
    addTearDown(() => sub.close(force: true));
    int hits = 0;
    sub.listen((r) {
      hits++;
      r.response.write('socks5://[2001:db8::1]:1080#node-v6');
      r.response.close();
    });
    final ok = await m.importSubscriptionUrl(
      'http://[::1]:${sub.port}/sub',
      applyNow: false,
    );
    expect(ok, isTrue, reason: m.configurationMessage);
    expect(hits, 1);
    expect(m.saved.text, contains('2001:db8::1'));
    expect(m.saved.text, isNot(contains('[2001:db8::1]')));
  }, skip: bundle == null);

  test(
    'IPv6 HTTP subscription to real AvenRoute to a local IPv6 SOCKS server',
    () async {
      final model = await init();
      final peer = await ServerSocket.bind(
        InternetAddress.loopbackIPv6,
        0,
        v6Only: true,
      );
      final sub = await HttpServer.bind(
        InternetAddress.loopbackIPv6,
        0,
        v6Only: true,
      );
      addTearDown(() async {
        await peer.close();
        await sub.close(force: true);
      });
      final reached = Completer<void>();
      peer.listen((socket) {
        var step = 0;
        final bytes = <int>[];
        socket.listen(
          (data) {
            bytes.addAll(data);
            if (step == 0 &&
                bytes.length >= 2 &&
                bytes.length >= 2 + bytes[1]) {
              expect(bytes[0], 5);
              bytes.clear();
              step++;
              socket.add([5, 0]);
            } else if (step == 1 && bytes.length >= 10) {
              expect(bytes.sublist(0, 2), [5, 1]);
              socket.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
              if (!reached.isCompleted) reached.complete();
              step++;
            }
          },
          onDone: socket.destroy,
          onError: (_) => socket.destroy(),
        );
      });
      sub.listen((r) {
        r.response.write(
          base64.encode(utf8.encode('socks5://[::1]:${peer.port}#local-v6')),
        );
        r.response.close();
      });
      expect(
        await model.importSubscriptionUrl('http://[::1]:${sub.port}/sub'),
        isTrue,
        reason: model.configurationMessage,
      );
      expect(model.applyFailure, isNull);
      expect(model.proxies.containsKey('local-v6'), isTrue);
      await model.selectProxy('Proxy', 'local-v6');
      final uri = Uri.parse('http://${model.core.systemProxyAddress}');
      final client = await Socket.connect(uri.host, uri.port);
      addTearDown(client.destroy);
      client.write(
        'CONNECT 192.0.2.1:443 HTTP/1.1\r\nHost: 192.0.2.1:443\r\n\r\n',
      );
      await reached.future.timeout(const Duration(seconds: 5));
      expect(ascii.decode(await client.first), contains('200'));
      stdout.writeln('IPv6 subscription + IPv6 SOCKS5 upstream + CONNECT 200');
    },
    skip: bundle == null,
  );

  test(
    'live Windows controller rejects overlapping TUN capture without restarting',
    () async {
      final model = await init();
      const yaml =
          'mixed-port: 0\nexternal-controller: 127.0.0.1:0\ntun: {enable: false, auto-route: true, route-address: [198.18.0.0/15]}\nrules: ["MATCH,DIRECT"]\n';
      model.replace(const Profile('protected.yaml', yaml));
      await model.saveAndApply();
      expect(model.dirty, isFalse);
      if (!model.running) await model.toggleCore();
      expect(model.running, isTrue, reason: model.applyFailure);
      expect(model.liveTunAvailable, isTrue);
      final pid = model.core.pid;
      final port = model.core.mixed;
      for (var i = 0; i < 3; i++) {
        await model.setTunMode(true);
        expect(
          model.applyFailure,
          contains('198.18'),
          reason: model.applyFailure,
        );
        expect(model.core.pid, pid);
        expect(model.core.mixed, port);
        expect(model.tunEnabled, isFalse);
        expect(model.applied.text, yaml);
        await model.refreshRuntimeState();
        expect(model.liveTunAvailable, isTrue);
      }
      stdout.writeln('TUN rejected x3 / PID and Mixed listener preserved');
    },
    skip: bundle == null,
  );

  test(
    'live tun on/off only touches the switch endpoint and preserves edits',
    () async {
      final model = await init();
      const yaml = 'mixed-port: 0\nexternal-controller: 127.0.0.1:0\n';
      model.applied = model.saved = model.draft = const Profile(
        'lab.yaml',
        yaml,
      );
      final s = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => s.close(force: true));
      final requests = <bool>[];
      s.listen((r) async {
        expect(r.method, 'PATCH');
        expect(r.uri.path, '/tun/windows');
        final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
        requests.add(body['enabled'] as bool);
        r.response.write(jsonEncode(body));
        await r.response.close();
      });
      model.core
        ..phase = CorePhase.running
        ..apiUrl = 'http://127.0.0.1:${s.port}';
      model.liveTunAvailable = true;
      for (final on in [true, true, false, true, false]) {
        await model.setTunMode(on);
        expect(model.tunEnabled, on, reason: model.applyFailure);
        expect(model.applied.text, contains('enable: $on'));
        expect(model.dirty, isFalse);
      }
      model.edit('$yaml# pending');
      await model.setTunMode(true);
      expect(model.draft.text, endsWith('pending'));
      expect(requests, [true, false, true, false]);
    },
    skip: bundle == null,
  );
}

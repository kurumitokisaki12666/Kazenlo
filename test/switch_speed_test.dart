import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/app_model.dart';
import 'package:kazenlo/clash_api.dart';
import 'package:kazenlo/config.dart';
import 'package:kazenlo/core_process.dart';
import 'package:kazenlo/overview.dart';

void main() {
  final bundle = Platform.environment['KAZENLO_TEST_BUNDLE'];
  test('isolated probe reports HTTP errors and proxy-only success', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      r.response.statusCode = r.uri.path == '/unavailable' ? 503 : 204;
      r.response.close();
    });
    final address = '127.0.0.1:${server.port}';
    expect(await probeConnection(Uri.http(address, '/unavailable'), null), (
      'HTTP 503',
      false,
    ));
    expect(await probeConnection(Uri.http('127.0.0.1:1', '/'), address), (
      'HTTP 204',
      true,
    ));
  });

  test('connection polling reuses its local socket', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final ports = <int>{};
    server.listen((r) {
      expect(r.headers.value('X-Kazenlo-Poll'), '1');
      ports.add(r.connectionInfo!.remotePort);
      r.response.write('{}');
      r.response.close();
    });
    final api = ClashApiClient('http://127.0.0.1:${server.port}');
    try {
      for (int i = 0; i < 20; i++) {
        await api.getConnections();
      }
      expect(ports.length, 1);
    } finally {
      api.dispose();
      await server.close(force: true);
    }
  });

  test(
    'compatible subscriptions keep pid and reject invalid policy',
    skip: bundle == null,
    () async {
      final dir = await Directory.systemTemp.createTemp('switch-');
      final m = await AppModel.load(
        bundledDirectory: bundle,
        profileDirectory: dir,
      );
      addTearDown(() async {
        await m.core.stop();
        m.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await dir.delete(recursive: true);
      });
      const yaml =
          'mixed-port: 0\nexternal-controller: 127.0.0.1:0\n'
          'proxy-groups: [{name: Group, type: select, proxies: [DIRECT, REJECT]}]\n'
          'rules: ["MATCH,Group"]\n';
      m.profiles = [
        for (final id in ['A', 'B'])
          StoredProfile(id: id, name: '$id.yaml', text: '$yaml# $id'),
        const StoredProfile(
          id: 'invalid',
          name: 'invalid.yaml',
          text:
              '${yaml}strict-routing: true\nproxies: [{name: DIRECT, type: socks5, server: 127.0.0.1, port: 9}]',
        ),
        const StoredProfile(
          id: 'restart',
          name: 'different.yaml',
          text: '${yaml}socks-port: 0\n',
        ),
      ];
      await m.switchProfile('A');
      expect(m.running, isTrue, reason: m.applyFailure);
      final first = m.core.pid;
      await m.selectProxy('Group', 'REJECT');
      final times = <int>[];
      for (final id in ['B', 'A', 'B', 'A', 'B', 'A']) {
        final sw = Stopwatch()..start();
        await m.switchProfile(id);
        times.add(sw.elapsedMilliseconds);
        expect(m.applyFailure, isNull);
        expect(m.activeProfileId, id);
        expect(m.core.pid, first);
        expect(m.proxies['Group']?.now, id == 'A' ? 'REJECT' : 'DIRECT');
      }
      stdout.writeln('SWITCH ms=$times pid-preserved=true');
      await m.switchProfile('invalid');
      expect(m.applyFailure, isNotNull);
      expect(m.activeProfileId, 'A');
      expect(m.core.pid, first);
      expect(m.proxies['Group']?.now, 'REJECT');
      await m.switchProfile('restart');
      expect(m.applyFailure, isNull);
      expect(m.core.pid, isNot(first));
      expect(m.core.socks, isNotNull);
      expect(dir.listSync().where((f) => f.path.endsWith('.yaml')), isEmpty);
    },
  );

  test(
    'batch probes bounded, deduplicated, cancellable',
    skip: bundle == null,
    () async {
      final dir = await Directory.systemTemp.createTemp('delay-');
      final m = await AppModel.load(
        bundledDirectory: bundle,
        profileDirectory: dir,
      );
      final s = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() async {
        await s.close(force: true);
        m.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await dir.delete(recursive: true);
      });
      const probe = 'https://example.test/ping?name=a&region=b';
      expect(await m.saveProbe(probe, 3000), isTrue);
      final queries = <Map<String, String>>[];
      int n = 0, active = 0, peak = 0;
      s.listen((r) async {
        queries.add(r.uri.queryParameters);
        active++;
        n++;
        if (peak < active) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 100));
        active--;
        r.response.write('{"delay":45}');
        await r.response.close();
      });
      m.core
        ..apiUrl = 'http://127.0.0.1:${s.port}'
        ..phase = CorePhase.running;
      m.proxies = {
        'G': ProxyNodeInfo(
          name: 'G',
          type: 'Selector',
          delayMs: null,
          all: [for (int i = 0; i < 60; i++) 'n$i', 'n0', 'REJECT'],
        ),
      };
      final sw = Stopwatch()..start();
      await m.testGroupDelays('G');
      stdout.writeln('BATCH requests=$n peak=$peak ms=${sw.elapsedMilliseconds}');
      expect(n, 60);
      for (final query in queries) {
        expect(query['timeout'], '3000');
        expect(query['url'], probe);
      }
      expect(peak, inInclusiveRange(13, 20));
      expect(m.liveDelays.length, 60);
      m.liveDelays.clear();
      final pending = m.testGroupDelays('G');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      m.cancelDelayTests();
      await pending;
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(m.liveDelays, isEmpty);
      expect(n, lessThanOrEqualTo(80));
    },
  );
}

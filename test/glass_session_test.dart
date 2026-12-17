import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/design/glass.dart';
import 'package:kazenlo/subscription_fetcher.dart';

void main() {
  test('automatic glass reacts to sustained misses, recovers slowly', () {
    final budget = GlassBudget();
    for (int i = 0; i < 89; i++) {
      expect(budget.sample(20000, 60), false);
    }
    expect(budget.sample(20000, 60), true);
    expect(budget.level, GlassMode.light);
    for (int i = 0; i < 449; i++) {
      expect(budget.sample(2000, 60), false);
    }
    expect(budget.sample(2000, 60), true);
    expect(budget.level, GlassMode.balanced);
    budget.pressure();
    expect(budget.level, GlassMode.still);
  });

  test('device caps auto quality, explicit setting survives', () {
    final budget = GlassBudget();
    expect(
      budget.resolve(GlassMode.auto, lowRam: true, reduceMotion: false),
      GlassMode.light,
    );
    expect(
      budget.resolve(GlassMode.auto, lowRam: false, reduceMotion: true),
      GlassMode.still,
    );
    expect(
      budget.resolve(GlassMode.ultra, lowRam: true, reduceMotion: false),
      GlassMode.ultra,
    );
    for (int i = 0; i < 90; i++) {
      budget.sample(9000, 120);
    }
    expect(budget.level, GlassMode.light);
  });

  test('failed subscription proxy never reaches the origin directly', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await proxy.close(force: true);
      await origin.close(force: true);
    });
    var direct = 0, proxied = 0;
    origin.listen((req) {
      direct++;
      req.response.write('test fixture');
      req.response.close();
    });
    proxy.listen((req) {
      proxied++;
      req.response.statusCode = 503;
      req.response.close();
    });
    await expectLater(
      SubscriptionFetcher.fetch(
        'http://127.0.0.1:${origin.port}/fixture',
        localProxyPort: proxy.port,
      ),
      throwsFormatException,
    );
    expect(proxied, 1);
    expect(direct, 0);
  });
}

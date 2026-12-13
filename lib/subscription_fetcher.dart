import 'dart:convert';
import 'dart:io';

import 'config.dart';

class FetchedSubscription {
  const FetchedSubscription(this.text, {this.userinfo});
  final String text;
  final SubscriptionUserinfo? userinfo;
}

/// Robust subscription HTTP/HTTPS fetcher using Dart's native HttpClient
/// (full TLS 1.2/1.3, automatic gzip decompression, redirect following,
/// Subscription-Userinfo header parsing, and direct/proxy fallback).
class SubscriptionFetcher {
  static const _maxBytes = 12 * 1024 * 1024;
  static const _timeout = Duration(seconds: 20);

  static Future<String> fetch(String rawUrl) async =>
      (await fetchWithMeta(rawUrl)).text;

  static Future<FetchedSubscription> fetchWithMeta(String rawUrl) async {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('订阅链接无效，必须以 http:// 或 https:// 开头。');
    }

    // Try direct first, then fallback to system environment proxy if direct fails
    Object? lastError;
    for (final useDirect in [true, false]) {
      try {
        return await _fetchOnce(uri, direct: useDirect);
      } catch (err) {
        lastError = err;
      }
    }
    throw FormatException('拉取订阅失败：$lastError');
  }

  static Future<FetchedSubscription> _fetchOnce(
    Uri uri, {
    required bool direct,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..autoUncompress = true
      ..badCertificateCallback = (_, _, _) => true;
    if (direct) {
      client.findProxy = (_) => 'DIRECT';
    }
    try {
      final req = await client.getUrl(uri).timeout(_timeout);
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set(
        'User-Agent',
        'clash-verge/v2.0.0 mihomo/1.19 Kazenlo/0.3.0',
      );
      req.headers.set('Accept', '*/*');

      final resp = await req.close().timeout(_timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw FormatException('订阅服务器返回 HTTP ${resp.statusCode}');
      }

      final userinfo = SubscriptionUserinfo.parseHeader(
        resp.headers.value('subscription-userinfo'),
      );

      final bytes = <int>[];
      await for (final chunk in resp.timeout(_timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > _maxBytes) {
          throw const FormatException('订阅内容超过 12 MiB 限制。');
        }
      }
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('\uFEFF')) {
        text = text.substring(1);
      }
      if (text.trim().isEmpty) {
        throw const FormatException('订阅服务器返回了空内容。');
      }
      return FetchedSubscription(text, userinfo: userinfo);
    } finally {
      client.close(force: true);
    }
  }
}

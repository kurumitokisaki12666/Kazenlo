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

  static Future<String> fetch(String rawUrl, {int? localProxyPort}) async =>
      (await fetchWithMeta(rawUrl, localProxyPort: localProxyPort)).text;

  static String normalizeSubscriptionUrl(String rawUrl) {
    var s = rawUrl.trim();
    // Strip accidental quotes, whitespace, or trailing Chinese/ASCII punctuation
    s = s.replaceFirst(RegExp(r'''^[\s"'「『《【(]+'''), '');
    s = s.replaceFirst(RegExp(r'''[；;。，,、\s"'」』》】)]+$'''), '');
    // If pasted text contains an explicit http(s):// URL anywhere, extract it
    final embedded = RegExp(r'https?://[^\s；;。，,、]+').firstMatch(s);
    if (embedded != null) {
      return embedded.group(0)!;
    }
    // If user pasted a bare domain+path like `xn--9kqs1lo79d.cc/api/v1/...`,
    // automatically prepend `https://`!
    if (s.isNotEmpty &&
        !s.contains('://') &&
        RegExp(r'^[A-Za-z0-9.-]+\.[A-Za-z]{2,}(/|$|\?)').hasMatch(s)) {
      return 'https://$s';
    }
    return s;
  }

  static Future<FetchedSubscription> fetchWithMeta(
    String rawUrl, {
    int? localProxyPort,
  }) async {
    final trimmed = normalizeSubscriptionUrl(rawUrl);
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('订阅链接无效，请检查网址格式（支持直接粘贴域名或 https:// 链接）。');
    }

    // Try running local AvenRoute proxy first (if available, essential for GitHub/raw URLs
    // on Android in mainland China), then direct, then system environment proxy.
    final attempts = <({bool direct, int? proxyPort})>[
      if (localProxyPort != null && localProxyPort > 0)
        (direct: false, proxyPort: localProxyPort),
      (direct: true, proxyPort: null),
      (direct: false, proxyPort: null),
    ];
    Object? lastError;
    for (final attempt in attempts) {
      try {
        return await _fetchOnce(
          uri,
          direct: attempt.direct,
          proxyPort: attempt.proxyPort,
        );
      } catch (err) {
        lastError = err;
      }
    }
    throw FormatException('拉取订阅失败：$lastError');
  }

  static Future<FetchedSubscription> _fetchOnce(
    Uri uri, {
    required bool direct,
    int? proxyPort,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..autoUncompress = true
      ..badCertificateCallback = (_, _, _) => true;
    if (proxyPort != null && proxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    } else if (direct) {
      client.findProxy = (_) => 'DIRECT';
    }
    try {
      final req = await client.getUrl(uri).timeout(_timeout);
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set('User-Agent', 'clash-verge/v2.0.0');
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

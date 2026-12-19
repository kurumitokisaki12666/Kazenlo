import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'config.dart';

class FetchedSubscription {
  const FetchedSubscription(this.text, {this.userinfo});
  final String text;
  final SubscriptionUserinfo? userinfo;
}

/// Robust subscription HTTP/HTTPS fetcher using Dart's native HttpClient
/// (full TLS 1.2/1.3, automatic gzip decompression, redirect following,
/// Subscription-Userinfo header parsing, and explicit transport selection).
class SubscriptionFetcher {
  static const _maxBytes = 12 * 1024 * 1024;
  static const _timeout = Duration(seconds: 20);

  static Future<String> fetch(String rawUrl, {int? localProxyPort}) async =>
      (await fetchWithMeta(rawUrl, localProxyPort: localProxyPort)).text;

  static bool isNodeInput(String input) {
    final raw = input.trim();
    if (RegExp(
      r'^(vless|vmess|ss|trojan|hy2|hysteria2|tuic|anytls|socks5?)://',
      caseSensitive: false,
    ).hasMatch(raw)) {
      return true;
    }
    if (RegExp(
      r'^(proxies|mixed-port|proxy-providers|proxy-groups):',
      multiLine: true,
    ).hasMatch(raw)) {
      return true;
    }
    if (raw.length < 16 ||
        raw.contains('://') ||
        !RegExp(r'^[A-Za-z0-9+/=_\s-]+$').hasMatch(raw)) {
      return false;
    }
    try {
      final sample = raw
          .substring(0, raw.length.clamp(0, 256))
          .replaceAll(RegExp(r'\s'), '');
      final decoded = utf8.decode(
        base64.decode(sample.substring(0, sample.length ~/ 4 * 4)),
        allowMalformed: true,
      );
      return decoded.contains('://') ||
          decoded.contains('proxies:') ||
          decoded.contains('mixed-port:');
    } on FormatException {
      return false;
    }
  }

  static String normalizeSubscriptionUrl(String rawUrl) {
    var s = rawUrl.trim();
    // Strip accidental quotes, whitespace, or trailing Chinese/ASCII punctuation
    s = s.replaceFirst(RegExp(r'''^[\s"'「『《【(]+'''), '');
    s = s.replaceFirst(RegExp(r'''[；;。，,、\s"'」』》】)]+$'''), '');
    // If pasted text contains an explicit http(s):// URL anywhere, extract it
    final embedded = RegExp(
      r'https?://[^\s；。，、]+',
      caseSensitive: false,
    ).firstMatch(s);
    if (embedded != null) {
      return embedded.group(0)!;
    }
    if (RegExp(r'^\[[0-9A-Fa-f:.]+\](?::\d+)?(?:/|\?|$)').hasMatch(s)) {
      return 'https://$s';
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
    if (uri == null && trimmed.contains('::')) {
      throw const FormatException(
        'IPv6 订阅地址请使用方括号，例如 https://[2001:db8::1]:8443/sub。',
      );
    }
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.port <= 0 ||
        uri.port > 65535) {
      throw const FormatException('订阅链接无效，请检查网址格式（支持直接粘贴域名或 https:// 链接）。');
    }

    try {
      return await _fetchOnce(uri, proxyPort: localProxyPort);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('拉取订阅失败，请检查网络、证书和代理状态。');
    }
  }

  static Future<FetchedSubscription> _fetchOnce(
    Uri uri, {
    int? proxyPort,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..autoUncompress = true;
    if (proxyPort != null && proxyPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    } else {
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

      final bytes = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(_timeout)) {
        bytes.add(chunk);
        if (bytes.length > _maxBytes) {
          throw const FormatException('订阅内容超过 12 MiB 限制。');
        }
      }
      var text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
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

import 'dart:convert';
import 'dart:io';

class ProxyNodeInfo {
  const ProxyNodeInfo({
    required this.name,
    required this.type,
    required this.delayMs,
    this.now,
    this.icon,
    this.all = const [],
    this.delayHistory = const [],
    this.health,
  });

  final String name;
  final String type;
  final int? delayMs;
  final String? now;
  final String? icon;
  final List<String> all;
  final List<int> delayHistory;
  final int? health;

  bool get isGroup => all.isNotEmpty;
}

class ConnectionInfo {
  const ConnectionInfo({
    required this.id,
    required this.host,
    required this.network,
    required this.chain,
    required this.upload,
    required this.download,
  });

  final String id;
  final String host;
  final String network;
  final String chain;
  final int upload;
  final int download;
}

class TrafficSnapshot {
  const TrafficSnapshot({
    required this.uploadTotal,
    required this.downloadTotal,
    required this.activeConnections,
    this.connections = const [],
  });

  final int uploadTotal;
  final int downloadTotal;
  final int activeConnections;
  final List<ConnectionInfo> connections;
}

class ProxiesPayload {
  const ProxiesPayload(this.proxies, this.groupOrder, this.smartTakeover);
  final bool? smartTakeover;
  final Map<String, ProxyNodeInfo> proxies;
  final List<String> groupOrder;
}

class RuleEntry {
  const RuleEntry({
    required this.index,
    required this.type,
    required this.payload,
    required this.proxy,
    this.active = true,
    this.reason,
  });

  final int index;
  final String type;
  final String payload;
  final String proxy;
  final bool active;
  final String? reason;
}

class RulesSnapshot {
  const RulesSnapshot({
    required this.rules,
    required this.total,
    required this.active,
    required this.inactive,
  });

  final List<RuleEntry> rules;
  final int total;
  final int active;
  final int inactive;
}

class RuleDiagnoseResult {
  const RuleDiagnoseResult({
    required this.host,
    required this.port,
    required this.network,
    required this.index,
    required this.target,
    required this.mode,
  });

  final String host;
  final int port;
  final String network;
  final int index;
  final String target;
  final String mode;
}

class PolicyTrafficStat {
  const PolicyTrafficStat({
    required this.name,
    required this.upload,
    required this.download,
    required this.peakUp,
    required this.peakDown,
    required this.connections,
    required this.hourly,
  });

  final String name;
  final int upload;
  final int download;
  final int peakUp;
  final int peakDown;
  final int connections;
  final List<int> hourly;

  int get total => upload + download;
}

class PolicyStatsSnapshot {
  const PolicyStatsSnapshot({
    required this.startedAtMs,
    required this.nowMs,
    required this.uploadTotal,
    required this.downloadTotal,
    required this.policies,
  });

  static const empty = PolicyStatsSnapshot(
    startedAtMs: 0,
    nowMs: 0,
    uploadTotal: 0,
    downloadTotal: 0,
    policies: [],
  );

  final int startedAtMs;
  final int nowMs;
  final int uploadTotal;
  final int downloadTotal;
  final List<PolicyTrafficStat> policies;

  int get totalBytes => uploadTotal + downloadTotal;
}

class ControllerError implements Exception {
  const ControllerError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class ClashApiClient {
  ClashApiClient(this.baseUrl, {this.secret});

  final String baseUrl;
  final String? secret;
  final _client = HttpClient()
    ..idleTimeout = const Duration(seconds: 8)
    ..connectionTimeout = const Duration(seconds: 3)
    ..maxConnectionsPerHost = 20
    ..findProxy = (_) => 'DIRECT';

  HttpClient? _poll;
  HttpClient get _pollClient => _poll ??= (HttpClient()
    ..maxConnectionsPerHost = 1
    ..idleTimeout = const Duration(seconds: 8)
    ..connectionTimeout = const Duration(seconds: 3)
    ..findProxy = (_) => 'DIRECT');

  void dispose() {
    _poll?.close(force: true);
    _client.close(force: true);
  }

  Future<bool> reloadCompatible(String path) async {
    try {
      await _request(
        'PUT',
        '/configs?compatible=1',
        body: {'path': path},
        timeout: const Duration(seconds: 35),
      );
      return true;
    } on ControllerError catch (e) {
      if (e.status == 409) return false;
      rethrow;
    }
  }

  /// Unconditional in-place hot-reload (swaps router/proxies/rules/DNS inside
  /// the resident core without restarting the process).
  Future<void> reloadHot(String path) async {
    await _request(
      'PUT',
      '/configs',
      body: {'path': path},
      timeout: const Duration(seconds: 35),
    );
  }

  Future<void> attachAndroidTun({
    String sock = '@kazenlo_tun_fd',
    int mtu = 1400,
    bool ipv6 = false,
  }) async {
    await _request(
      'POST',
      '/tun/attach',
      body: {'sock': sock, 'mtu': mtu, 'ipv6': ipv6},
      timeout: const Duration(seconds: 10),
    );
  }

  Future<void> detachAndroidTun() async {
    await _request(
      'POST',
      '/tun/detach',
      timeout: const Duration(seconds: 5),
    );
  }

  Future<void> updateRewriteConfig(Map<String, dynamic> config) async {
    await _request(
      'PUT',
      '/rewrite',
      body: config,
      timeout: const Duration(seconds: 5),
    );
  }

  Future<Map<String, dynamic>> getConfigs() async {
    final res = await _request('GET', '/configs');
    return (res as Map<String, dynamic>?) ?? {};
  }

  Future<void> patchMode(String mode) async {
    await _request('PATCH', '/configs', body: {'mode': mode});
  }

  Future<void> patchSmartTakeover(bool enabled) async {
    await _request('PATCH', '/configs', body: {'smart-takeover': enabled});
  }

  Future<Map<String, int>> testGroupDelay(
    String groupName, {
    String? url,
    int timeoutMs = 5000,
  }) async {
    final effectiveUrl = url ?? 'http://www.gstatic.com/generate_204';
    final encoded = Uri.encodeComponent(groupName);
    final qUrl = Uri.encodeQueryComponent(effectiveUrl);
    final res = await _request(
      'GET',
      '/group/$encoded/delay?url=$qUrl&timeout=$timeoutMs',
      timeout: Duration(milliseconds: timeoutMs + 15000),
    );
    final out = <String, int>{};
    if (res is Map<String, dynamic>) {
      for (final entry in res.entries) {
        final v = entry.value;
        if (v is int) out[entry.key] = v;
      }
    }
    return out;
  }

  Future<ProxiesPayload> getProxies() async {
    final res = await _request('GET', '/proxies') as Map<String, dynamic>?;
    final raw = (res?['proxies'] as Map<String, dynamic>?) ?? {};
    final order = ((res?['groupOrder'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toList();
    final out = <String, ProxyNodeInfo>{};
    for (final entry in raw.entries) {
      final map = entry.value as Map<String, dynamic>;
      final historyRaw = (map['history'] as List<dynamic>?) ?? const [];
      final delayHistory = <int>[];
      for (final item in historyRaw) {
        if (item is Map && item['delay'] is int) {
          delayHistory.add(item['delay'] as int);
        }
      }
      final delay = delayHistory.isNotEmpty ? delayHistory.last : null;
      final health = map['health'] is int ? map['health'] as int : null;
      final all = ((map['all'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList();
      out[entry.key] = ProxyNodeInfo(
        name: entry.key,
        type: (map['type'] ?? 'Unknown').toString(),
        delayMs: delay,
        now: map['now']?.toString(),
        icon: map['icon']?.toString(),
        all: all,
        delayHistory: delayHistory,
        health: health,
      );
    }
    return ProxiesPayload(out, order, res?['smartTakeover'] as bool?);
  }

  Future<void> selectProxy(String groupName, String memberName) async {
    final encoded = Uri.encodeComponent(groupName);
    await _request('PUT', '/proxies/$encoded', body: {'name': memberName});
  }

  Future<int?> testDelay(
    String name, {
    String? url,
    int timeoutMs = 5000,
  }) async {
    final effectiveUrl =
        url ??
        (name.trim().toUpperCase() == 'DIRECT'
            ? 'http://connect.rom.miui.com/generate_204'
            : 'http://www.gstatic.com/generate_204');
    final encoded = Uri.encodeComponent(name);
    final qUrl = Uri.encodeQueryComponent(effectiveUrl);
    final res = await _request(
      'GET',
      '/proxies/$encoded/delay?url=$qUrl&timeout=$timeoutMs',
      timeout: Duration(milliseconds: timeoutMs + 2000),
    );
    if (res is Map<String, dynamic>) {
      return res['delay'] as int?;
    }
    return null;
  }

  Future<TrafficSnapshot> getConnections() async {
    final res = await _request('GET', '/connections') as Map<String, dynamic>?;
    final up = (res?['uploadTotal'] as int?) ?? 0;
    final down = (res?['downloadTotal'] as int?) ?? 0;
    final list = (res?['connections'] as List<dynamic>?) ?? const [];
    final items = <ConnectionInfo>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final meta = raw['metadata'] is Map ? raw['metadata'] as Map : const {};
      final host = (meta['host'] ?? meta['destinationIP'] ?? 'unknown')
          .toString();
      final port = meta['destinationPort']?.toString() ?? '';
      final chains = raw['chains'] is List
          ? (raw['chains'] as List).map((e) => e.toString()).join(' → ')
          : '';
      items.add(
        ConnectionInfo(
          id: (raw['id'] ?? '').toString(),
          host: port.isNotEmpty ? '$host:$port' : host,
          network: (meta['network'] ?? 'tcp').toString().toUpperCase(),
          chain: chains.isNotEmpty ? chains : 'DIRECT',
          upload: (raw['upload'] as int?) ?? 0,
          download: (raw['download'] as int?) ?? 0,
        ),
      );
    }
    return TrafficSnapshot(
      uploadTotal: up,
      downloadTotal: down,
      activeConnections: list.length,
      connections: items,
    );
  }

  Future<void> closeAllConnections() async {
    await _request('DELETE', '/connections');
  }

  Future<RulesSnapshot> getRules() async {
    final res = await _request('GET', '/rules') as Map<String, dynamic>?;
    final raw = (res?['rules'] as List<dynamic>?) ?? const [];
    final entries = <RuleEntry>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      entries.add(
        RuleEntry(
          index: (item['index'] as int?) ?? (i + 1),
          type: (item['type'] ?? '').toString(),
          payload: (item['payload'] ?? '').toString(),
          proxy: (item['proxy'] ?? '').toString(),
          active: item['active'] != false,
          reason: item['reason']?.toString(),
        ),
      );
    }
    return RulesSnapshot(
      rules: entries,
      total: (res?['total'] as int?) ?? entries.length,
      active: (res?['active'] as int?) ?? entries.length,
      inactive: (res?['inactive'] as int?) ?? 0,
    );
  }

  Future<RuleDiagnoseResult> diagnoseRule(
    String host, {
    int port = 443,
    String network = 'tcp',
  }) async {
    final qHost = Uri.encodeQueryComponent(host.trim());
    final res =
        await _request(
              'GET',
              '/rules/diagnose?host=$qHost&port=$port&network=$network',
            )
            as Map<String, dynamic>?;
    return RuleDiagnoseResult(
      host: host.trim(),
      port: port,
      network: network,
      index: (res?['index'] as int?) ?? 0,
      target: (res?['target'] ?? 'DIRECT').toString(),
      mode: (res?['mode'] ?? 'rule').toString(),
    );
  }

  Future<PolicyStatsSnapshot> fetchPolicyStats() async {
    final res = await _request('GET', '/stats/policies') as Map<String, dynamic>?;
    if (res == null) return PolicyStatsSnapshot.empty;
    final rawList = (res['policies'] as List<dynamic>?) ?? const [];
    final items = <PolicyTrafficStat>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final rawHourly = (raw['hourly'] as List<dynamic>?) ?? const [];
      final hourly = List<int>.generate(
        24,
        (i) => i < rawHourly.length ? ((rawHourly[i] as num?)?.toInt() ?? 0) : 0,
        growable: false,
      );
      items.add(
        PolicyTrafficStat(
          name: (raw['name'] ?? 'UNKNOWN').toString(),
          upload: (raw['upload'] as num?)?.toInt() ?? 0,
          download: (raw['download'] as num?)?.toInt() ?? 0,
          peakUp: (raw['peakUp'] as num?)?.toInt() ?? 0,
          peakDown: (raw['peakDown'] as num?)?.toInt() ?? 0,
          connections: (raw['connections'] as num?)?.toInt() ?? 0,
          hourly: hourly,
        ),
      );
    }
    return PolicyStatsSnapshot(
      startedAtMs: (res['startedAtMs'] as num?)?.toInt() ?? 0,
      nowMs: (res['nowMs'] as num?)?.toInt() ?? 0,
      uploadTotal: (res['uploadTotal'] as num?)?.toInt() ?? 0,
      downloadTotal: (res['downloadTotal'] as num?)?.toInt() ?? 0,
      policies: items,
    );
  }

  Future<void> resetPolicyStats() async {
    await _request('DELETE', '/stats/policies');
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final polling = method == 'GET' && path == '/connections';
    final client = polling ? _pollClient : _client;
    final req = await client.openUrl(method, uri).timeout(timeout);
    req.followRedirects = false;
    if (polling) {
      req.headers.set('X-Kazenlo-Poll', '1');
    }
    if (secret != null && secret!.isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $secret');
    }
    if (body != null) {
      final payload = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.contentLength = payload.length;
      req.add(payload);
    }
    final resp = await req.close().timeout(timeout);
    final raw = await resp.transform(utf8.decoder).join().timeout(timeout);
    if (resp.statusCode >= 300) {
      String detail = raw.trim();
      try {
        final parsed = jsonDecode(raw);
        if (parsed is Map && parsed['message'] is String) {
          detail = (parsed['message'] as String).trim();
        }
      } catch (_) {}
      throw ControllerError(
        resp.statusCode,
        detail.isNotEmpty ? detail : 'Clash API HTTP ${resp.statusCode}',
      );
    }
    if (raw.trim().isEmpty) return null;
    return jsonDecode(raw);
  }
}

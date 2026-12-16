import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'motion_widgets.dart';
import 'theme.dart';

class _ProbeTarget {
  const _ProbeTarget(this.name, this.url);
  final String name;
  final String url;
}

class _ProbeResult {
  const _ProbeResult({
    required this.ok,
    required this.statusCode,
    required this.latencyMs,
    this.error,
  });
  final bool ok;
  final int statusCode;
  final int latencyMs;
  final String? error;
}

/// Surge / FlClash-inspired Network Toolbox:
/// 1. Real streaming bandwidth speedtest through the active AvenRoute proxy
/// 2. Concurrent 10-site connectivity & unlock matrix
/// 3. Direct vs Proxied Exit IP & geolocation / ISP lookup
class NetworkToolsPage extends StatefulWidget {
  const NetworkToolsPage(this.model, {super.key});
  final AppModel model;

  @override
  State<NetworkToolsPage> createState() => _NetworkToolsPageState();
}

class _NetworkToolsPageState extends State<NetworkToolsPage> {
  static const _sites = [
    _ProbeTarget('Google', 'https://www.google.com/generate_204'),
    _ProbeTarget('YouTube', 'https://www.youtube.com/generate_204'),
    _ProbeTarget('ChatGPT', 'https://chatgpt.com/'),
    _ProbeTarget('Gemini', 'https://gemini.google.com/'),
    _ProbeTarget('GitHub', 'https://github.com/'),
    _ProbeTarget('Telegram', 'https://api.telegram.org/'),
    _ProbeTarget('Netflix', 'https://www.netflix.com/title/80018499'),
    _ProbeTarget('Disney+', 'https://www.disneyplus.com/'),
    _ProbeTarget('BiliBili', 'https://api.bilibili.com/x/web-interface/nav'),
    _ProbeTarget('Apple', 'http://captive.apple.com/hotspot-detect.html'),
  ];

  static const _speedSources = [
    ('Cloudflare 全球', 'https://speed.cloudflare.com/__down?bytes=25000000'),
    ('CacheFly CDN', 'https://cachefly.cachefly.net/50mb.test'),
    ('Hetzner EU', 'https://nbg1-speed.hetzner.com/100MB.bin'),
  ];

  // Speedtest state (4-thread concurrent streaming)
  var _speedSourceIdx = 0;
  var _speedTesting = false;
  var _speedCancel = false;
  double _currentBps = 0;
  double _peakBps = 0;
  double _avgBps = 0;
  double _progress = 0;
  int? _ttfbMs;
  String? _speedNote;
  final List<double> _speedBars = List<double>.filled(24, 0, growable: true);
  final List<HttpClient> _speedClients = [];

  // Connectivity matrix state
  var _probingSites = false;
  final Map<String, _ProbeResult> _siteResults = {};

  // Exit IP state
  var _checkingIp = false;
  Map<String, String>? _proxyIpInfo;
  Map<String, String>? _directIpInfo;
  String? _ipError;

  // DNS lookup & rule diagnose state
  final _dnsCtrl = TextEditingController(text: 'openai.com');
  var _dnsQuerying = false;
  String? _dnsResult;
  final _ruleHostCtrl = TextEditingController(text: 'youtube.com');
  var _ruleChecking = false;
  String? _ruleResult;

  AppModel get model => widget.model;

  @override
  void dispose() {
    _speedCancel = true;
    for (final c in _speedClients) {
      c.close(force: true);
    }
    _speedClients.clear();
    _dnsCtrl.dispose();
    _ruleHostCtrl.dispose();
    super.dispose();
  }

  String? get _proxyAddr => model.running ? model.core.systemProxyAddress : null;

  HttpClient _buildClient({required bool viaProxy, Duration timeout = const Duration(seconds: 8)}) {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback = (_, _, _) => true;
    final addr = _proxyAddr;
    if (viaProxy && addr != null && addr.isNotEmpty) {
      client.findProxy = (_) => 'PROXY $addr';
    } else {
      client.findProxy = (_) => 'DIRECT';
    }
    return client;
  }

  static String _fmtSpeed(double bps) {
    if (bps < 1024) return '${bps.toStringAsFixed(0)} B/s';
    if (bps < 1024 * 1024) return '${(bps / 1024).toStringAsFixed(1)} KB/s';
    return '${(bps / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }

  static String _fmtMbps(double bps) =>
      '${((bps * 8) / (1000 * 1000)).toStringAsFixed(1)} Mbps';

  Future<void> _runSpeedtest() async {
    if (_speedTesting) {
      _speedCancel = true;
      for (final c in _speedClients) {
        c.close(force: true);
      }
      _speedClients.clear();
      return;
    }
    final viaProxy = _proxyAddr != null;
    final (srcName, srcUrl) = _speedSources[_speedSourceIdx];
    setState(() {
      _speedTesting = true;
      _speedCancel = false;
      _currentBps = 0;
      _peakBps = 0;
      _avgBps = 0;
      _progress = 0;
      _ttfbMs = null;
      _speedBars.fillRange(0, _speedBars.length, 0);
      _speedNote = viaProxy
          ? '正在通过当前代理 4 线程测速（$srcName）…'
          : '内核未运行，正在直连 4 线程测速（$srcName）…';
    });

    const threads = 4;
    const durationSecs = 10;
    var totalRead = 0;
    var windowRead = 0;
    var firstByteRecorded = false;
    final globalSw = Stopwatch()..start();
    Stopwatch? dlSw;

    final sampler = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_speedCancel || !mounted || dlSw == null) return;
      final elapsedMs = dlSw!.elapsedMilliseconds;
      final inst = windowRead / 0.25;
      windowRead = 0;
      final avg = elapsedMs > 0 ? totalRead / (elapsedMs / 1000.0) : 0.0;
      setState(() {
        _currentBps = inst;
        if (inst > _peakBps) _peakBps = inst;
        _avgBps = avg;
        _progress = (elapsedMs / (durationSecs * 1000)).clamp(0.0, 1.0);
        _speedBars.removeAt(0);
        _speedBars.add(inst);
      });
      if (elapsedMs >= durationSecs * 1000) {
        _speedCancel = true;
        for (final c in _speedClients) {
          c.close(force: true);
        }
      }
    });

    var anySuccess = false;
    Object? lastErr;
    Future<void> worker() async {
      final client = _buildClient(
        viaProxy: viaProxy,
        timeout: const Duration(seconds: 10),
      );
      _speedClients.add(client);
      try {
        final req = await client
            .getUrl(Uri.parse(srcUrl))
            .timeout(const Duration(seconds: 10));
        req.headers.set('User-Agent', 'Kazenlo/${AppModel.appVersion}');
        final resp = await req.close().timeout(const Duration(seconds: 10));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw FormatException('HTTP ${resp.statusCode}');
        }
        anySuccess = true;
        if (!firstByteRecorded) {
          firstByteRecorded = true;
          dlSw = Stopwatch()..start();
          if (mounted) {
            setState(() => _ttfbMs = globalSw.elapsedMilliseconds);
          }
        }
        await for (final chunk in resp.timeout(const Duration(seconds: 12))) {
          if (_speedCancel || !mounted) break;
          totalRead += chunk.length;
          windowRead += chunk.length;
        }
      } catch (e) {
        lastErr = e;
      } finally {
        client.close(force: true);
      }
    }

    try {
      await Future.wait(List.generate(threads, (_) => worker()));
      final secs = (dlSw?.elapsedMilliseconds ?? 0) / 1000.0;
      final finalAvg = secs > 0 ? totalRead / secs : 0.0;
      if (mounted) {
        setState(() {
          if (!anySuccess && totalRead == 0) {
            _speedNote = '测速失败：${lastErr ?? "无法连接测速节点"}（可切换上方测速源重试）';
          } else {
            _avgBps = finalAvg;
            if (finalAvg > _peakBps) _peakBps = finalAvg;
            _currentBps = finalAvg;
            _progress = 1.0;
            _speedNote =
                '测速完成（$srcName · 4 线程）· 共下载 ${(totalRead / (1024 * 1024)).toStringAsFixed(1)} MB（${_fmtMbps(finalAvg)}）';
          }
        });
      }
    } finally {
      sampler.cancel();
      for (final c in _speedClients) {
        c.close(force: true);
      }
      _speedClients.clear();
      if (mounted) {
        setState(() => _speedTesting = false);
      }
    }
  }

  Future<void> _runSiteMatrix() async {
    if (_probingSites) return;
    setState(() {
      _probingSites = true;
      _siteResults.clear();
    });
    final viaProxy = _proxyAddr != null;
    await Future.wait(
      _sites.map((site) async {
        final client = _buildClient(
          viaProxy: viaProxy,
          timeout: const Duration(seconds: 6),
        );
        final sw = Stopwatch()..start();
        try {
          final req = await client
              .getUrl(Uri.parse(site.url))
              .timeout(const Duration(seconds: 6));
          req.followRedirects = false;
          req.headers.set('User-Agent', 'Mozilla/5.0 Kazenlo');
          final resp = await req.close().timeout(const Duration(seconds: 6));
          await resp.drain<void>().timeout(const Duration(seconds: 2)).catchError((_) {});
          final ms = sw.elapsedMilliseconds;
          if (mounted) {
            setState(() {
              _siteResults[site.name] = _ProbeResult(
                ok: resp.statusCode < 500,
                statusCode: resp.statusCode,
                latencyMs: ms,
              );
            });
          }
        } catch (e) {
          if (mounted) {
            setState(() {
              _siteResults[site.name] = _ProbeResult(
                ok: false,
                statusCode: 0,
                latencyMs: sw.elapsedMilliseconds,
                error: e.toString(),
              );
            });
          }
        } finally {
          client.close(force: true);
        }
      }),
    );
    if (mounted) {
      setState(() => _probingSites = false);
    }
  }

  Future<Map<String, String>?> _fetchIpInfo({required bool viaProxy}) async {
    final endpoints = [
      'https://ipwho.is/',
      'https://api.ip.sb/geoip',
    ];
    for (final url in endpoints) {
      final client = _buildClient(
        viaProxy: viaProxy,
        timeout: const Duration(seconds: 7),
      );
      final sw = Stopwatch()..start();
      try {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 7));
        req.headers.set('User-Agent', 'Kazenlo/${AppModel.appVersion}');
        final resp = await req.close().timeout(const Duration(seconds: 7));
        if (resp.statusCode < 200 || resp.statusCode >= 300) continue;
        final body = await resp
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 5));
        final data = jsonDecode(body) as Map<String, dynamic>;
        final ip = (data['ip'] ?? data['query'] ?? '').toString();
        if (ip.isEmpty) continue;
        final conn = data['connection'] is Map
            ? data['connection'] as Map<String, dynamic>
            : null;
        final loc = [
          data['country'],
          data['region'] ?? data['regionName'],
          data['city'],
        ].where((e) => e != null && e.toString().isNotEmpty).join(' · ');
        final isp = (conn?['isp'] ??
                conn?['org'] ??
                data['isp'] ??
                data['organization'] ??
                data['org'] ??
                '')
            .toString();
        return {
          'ip': ip,
          'loc': loc.isEmpty ? '未知地区' : loc,
          'isp': isp,
          'ms': '${sw.elapsedMilliseconds} ms',
        };
      } catch (_) {
        // try next HTTPS endpoint
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  Future<void> _runIpCheck() async {
    if (_checkingIp) return;
    setState(() {
      _checkingIp = true;
      _ipError = null;
    });
    final hasProxy = _proxyAddr != null;
    final results = await Future.wait([
      hasProxy ? _fetchIpInfo(viaProxy: true) : Future<Map<String, String>?>.value(null),
      _fetchIpInfo(viaProxy: false),
    ]);
    if (!mounted) return;
    setState(() {
      _proxyIpInfo = results[0];
      _directIpInfo = results[1];
      if (_proxyIpInfo == null && _directIpInfo == null) {
        _ipError = '无法获取出口 IP 信息，请检查网络连接。';
      }
      _checkingIp = false;
    });
  }

  Future<void> _runDnsLookup() async {
    final host = _dnsCtrl.text.trim();
    if (_dnsQuerying || host.isEmpty) return;
    setState(() {
      _dnsQuerying = true;
      _dnsResult = '正在查询 $host 的 DoH DNS 记录…';
    });
    final client = _buildClient(
      viaProxy: _proxyAddr != null,
      timeout: const Duration(seconds: 7),
    );
    final sw = Stopwatch()..start();
    try {
      final uri = Uri.parse(
        'https://cloudflare-dns.com/dns-query?name=${Uri.encodeQueryComponent(host)}&type=A',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 7));
      req.headers.set('Accept', 'application/dns-json');
      final resp = await req.close().timeout(const Duration(seconds: 7));
      final body = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final answers = (json['Answer'] as List?) ?? const [];
      final ips = answers
          .whereType<Map>()
          .map((a) => '${a['data']} (TTL ${a['TTL']}s)')
          .toList();
      if (mounted) {
        setState(() {
          _dnsResult = ips.isEmpty
              ? '未查到 A 记录（耗时 ${sw.elapsedMilliseconds} ms）'
              : '耗时 ${sw.elapsedMilliseconds} ms · 命中 ${ips.length} 条：\n${ips.join('\n')}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _dnsResult = 'DNS 查询失败：$e');
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _dnsQuerying = false);
    }
  }

  Future<void> _runRuleDiagnose() async {
    final raw = _ruleHostCtrl.text.trim();
    if (_ruleChecking || raw.isEmpty) return;
    if (!model.running) {
      setState(() => _ruleResult = '请先启动 AvenRoute 内核后再测试规则分流。');
      return;
    }
    setState(() {
      _ruleChecking = true;
      _ruleResult = '正在诊断分流策略…';
    });
    var host = raw;
    var port = 443;
    final colon = raw.lastIndexOf(':');
    if (colon > 0) {
      final p = int.tryParse(raw.substring(colon + 1));
      if (p != null && p > 0 && p <= 65535) {
        host = raw.substring(0, colon);
        port = p;
      }
    }
    try {
      final res = await model.diagnoseRule(host, port: port);
      if (mounted) {
        setState(() {
          _ruleResult = res == null
              ? '内核未返回诊断结果。'
              : '模式：${res.mode} · 命中规则 #${res.index + 1}\n目标出站：${res.target}（${res.host}:${res.port}/${res.network}）';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _ruleResult = '诊断失败：$e');
      }
    } finally {
      if (mounted) setState(() => _ruleChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final theme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: bottomInset + 108),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Bandwidth Speedtest Card
          MotionEntrance(
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.speed_rounded, size: 18, color: colors.accent),
                        const SizedBox(width: 8),
                        Text('代理带宽测速', style: theme.titleMedium),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: _runSpeedtest,
                          icon: Icon(
                            _speedTesting
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                            size: 16,
                          ),
                          label: Text(_speedTesting ? '停止' : '开始测速'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Selectable multi-CDN speedtest source pills
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < _speedSources.length; i++)
                          GestureDetector(
                            onTap: _speedTesting
                                ? null
                                : () => setState(() => _speedSourceIdx = i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: _speedSourceIdx == i
                                    ? colors.accent.withValues(
                                        alpha: colors.isDark ? 0.22 : 0.14,
                                      )
                                    : colors.panelSubtle,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _speedSourceIdx == i
                                      ? colors.accent
                                      : colors.line,
                                ),
                              ),
                              child: Text(
                                _speedSources[i].$1,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: _speedSourceIdx == i
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _speedSourceIdx == i
                                      ? colors.accent
                                      : colors.muted,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          _fmtSpeed(_currentBps),
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            fontFeatures: Desk.tabular,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _fmtMbps(_currentBps),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: colors.accent,
                            fontFeatures: Desk.tabular,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // 24-bar live throughput meter
                    SizedBox(
                      height: 40,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final v in _speedBars)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 1.5,
                                ),
                                child: FractionallySizedBox(
                                  heightFactor: _peakBps > 0
                                      ? (v / _peakBps).clamp(0.08, 1.0)
                                      : 0.08,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: v > 0
                                          ? colors.accent.withValues(alpha: 0.85)
                                          : colors.line,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: _speedTesting
                            ? (_progress > 0 ? _progress : null)
                            : _progress,
                        minHeight: 5,
                        backgroundColor: colors.panelSubtle,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _TinyMetric(
                            label: '峰值速度',
                            value: _fmtSpeed(_peakBps),
                          ),
                        ),
                        Expanded(
                          child: _TinyMetric(
                            label: '平均速度',
                            value: _fmtSpeed(_avgBps),
                          ),
                        ),
                        Expanded(
                          child: _TinyMetric(
                            label: '首包延迟',
                            value: _ttfbMs == null ? '—' : '$_ttfbMs ms',
                          ),
                        ),
                      ],
                    ),
                    if (_speedNote != null) ...[
                      const SizedBox(height: 8),
                      Text(_speedNote!, style: theme.bodySmall),
                    ],
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 2. Site Connectivity & Unlock Matrix
          MotionEntrance(
            delay: const Duration(milliseconds: 60),
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.language_rounded, size: 18, color: colors.good),
                        const SizedBox(width: 8),
                        Text('网站连通性矩阵', style: theme.titleMedium),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: _probingSites ? null : _runSiteMatrix,
                          icon: _probingSites
                              ? const SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.radar_rounded, size: 15),
                          label: Text(_probingSites ? '检测中…' : '一键检测'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final site in _sites)
                          _SiteChip(
                            name: site.name,
                            result: _siteResults[site.name],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 3. Exit IP & Geolocation Lookup
          MotionEntrance(
            delay: const Duration(milliseconds: 110),
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.travel_explore_rounded, size: 18, color: colors.warn),
                        const SizedBox(width: 8),
                        Text('出口 IP 与归属地检测', style: theme.titleMedium),
                        const Spacer(),
                        OutlinedButton(
                          onPressed: _checkingIp ? null : _runIpCheck,
                          child: Text(_checkingIp ? '查询中…' : '查询 IP'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_ipError != null)
                      Text(
                        _ipError!,
                        style: theme.bodySmall?.copyWith(color: colors.bad),
                      )
                    else if (_proxyIpInfo == null && _directIpInfo == null)
                      Text(
                        '一键对比当前代理落地 IP 与本机直连 IP，检查分流与伪装效果。',
                        style: theme.bodySmall,
                      )
                    else ...[
                      if (_proxyIpInfo != null)
                        _IpInfoRow(
                          badge: _proxyAddr != null ? '代理落地' : '当前出口',
                          badgeColor: colors.accent,
                          ip: model.maskSensitive(_proxyIpInfo!['ip']!),
                          loc: _proxyIpInfo!['loc']!,
                          isp: _proxyIpInfo!['isp']!,
                          ms: _proxyIpInfo!['ms']!,
                        ),
                      if (_directIpInfo != null) ...[
                        const Divider(height: 18),
                        _IpInfoRow(
                          badge: '本机直连',
                          badgeColor: colors.good,
                          ip: model.maskSensitive(_directIpInfo!['ip']!),
                          loc: _directIpInfo!['loc']!,
                          isp: _directIpInfo!['isp']!,
                          ms: _directIpInfo!['ms']!,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 4. DNS DoH Query Tool
          MotionEntrance(
            delay: const Duration(milliseconds: 110),
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.dns_rounded, size: 18, color: colors.accent),
                        const SizedBox(width: 8),
                        Text('DNS 解析查询（DoH）', style: theme.titleMedium),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _dnsCtrl,
                            decoration: const InputDecoration(
                              hintText: '输入域名，如 openai.com',
                              isDense: true,
                            ),
                            onSubmitted: (_) => unawaited(_runDnsLookup()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _dnsQuerying ? null : _runDnsLookup,
                          child: Text(_dnsQuerying ? '查询中' : '查询'),
                        ),
                      ],
                    ),
                    if (_dnsResult != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.panelSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colors.line),
                        ),
                        child: SelectableText(
                          _dnsResult!,
                          style: Desk.mono.copyWith(
                            fontSize: 12,
                            color: colors.ink,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 5. Rule Routing Diagnose Tool
          MotionEntrance(
            delay: const Duration(milliseconds: 140),
            child: Panel(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.alt_route_rounded,
                          size: 18,
                          color: colors.good,
                        ),
                        const SizedBox(width: 8),
                        Text('规则分流命中诊断', style: theme.titleMedium),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ruleHostCtrl,
                            decoration: const InputDecoration(
                              hintText: '输入域名或 host:port，如 youtube.com',
                              isDense: true,
                            ),
                            onSubmitted: (_) => unawaited(_runRuleDiagnose()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _ruleChecking ? null : _runRuleDiagnose,
                          child: Text(_ruleChecking ? '诊断中' : '测试'),
                        ),
                      ],
                    ),
                    if (_ruleResult != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.panelSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colors.line),
                        ),
                        child: SelectableText(
                          _ruleResult!,
                          style: Desk.mono.copyWith(
                            fontSize: 12,
                            color: colors.ink,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TinyMetric extends StatelessWidget {
  const _TinyMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: colors.muted)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: colors.ink,
            fontFeatures: Desk.tabular,
          ),
        ),
      ],
    );
  }
}

class _SiteChip extends StatelessWidget {
  const _SiteChip({required this.name, this.result});
  final String name;
  final _ProbeResult? result;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final res = result;
    final dotColor = res == null
        ? colors.subtle
        : res.ok
        ? (res.latencyMs < 500 ? colors.good : colors.warn)
        : colors.bad;
    final tail = res == null
        ? '待测'
        : res.ok
        ? '${res.latencyMs}ms'
        : '超时';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: colors.panelSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: res == null ? colors.line : dotColor.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            name,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: colors.ink,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            tail,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: dotColor,
              fontFeatures: Desk.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

class _IpInfoRow extends StatelessWidget {
  const _IpInfoRow({
    required this.badge,
    required this.badgeColor,
    required this.ip,
    required this.loc,
    required this.isp,
    required this.ms,
  });

  final String badge;
  final Color badgeColor;
  final String ip;
  final String loc;
  final String isp;
  final String ms;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            BadgeChip(badge, color: badgeColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ip,
                style: Desk.mono.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
            ),
            Text(
              ms,
              style: TextStyle(
                fontSize: 11.5,
                color: colors.subtle,
                fontFeatures: Desk.tabular,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          isp.isEmpty ? loc : '$loc · $isp',
          style: TextStyle(fontSize: 12, color: colors.muted),
        ),
      ],
    );
  }
}

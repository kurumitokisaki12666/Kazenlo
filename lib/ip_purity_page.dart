import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'theme.dart';

class _PuritySite {
  const _PuritySite(this.name, this.tag, this.url);
  final String name;
  final String tag;
  final String url;
}

/// Embedded IP Purity & Risk Score inspector powered by Android WebView +
/// AndroidX ProxyController, automatically routing through the active AvenRoute
/// local proxy port so every site inspects the REAL selected proxy node.
class IpPurityPage extends StatefulWidget {
  const IpPurityPage(this.model, {super.key});
  final AppModel model;

  @override
  State<IpPurityPage> createState() => _IpPurityPageState();
}

class _IpPurityPageState extends State<IpPurityPage> {
  static const _sites = [
    _PuritySite('IPPure', '纯净度评分', 'https://ippure.com/'),
    _PuritySite('Ping0', '风控 / 家宽', 'https://ping0.cc/'),
    _PuritySite('Scamalytics', '欺诈分 0-100', 'https://scamalytics.com/ip'),
    _PuritySite('IPCheck.ing', '防泄漏全检', 'https://ipcheck.ing/'),
    _PuritySite('Sukka IP', '分流对照', 'https://ip.skk.moe/'),
    _PuritySite('BrowserLeaks', '指纹泄漏', 'https://browserleaks.com/ip'),
  ];

  int _siteIndex = 0;
  int _progress = 0;
  bool _useProxy = true;
  MethodChannel? _webChannel;

  AppModel get model => widget.model;

  int get _activeProxyPort {
    if (!_useProxy || !model.running) return 0;
    final raw = model.core.systemProxyAddress;
    if (raw == null) return 0;
    final idx = raw.lastIndexOf(':');
    if (idx < 0) return 0;
    return int.tryParse(raw.substring(idx + 1)) ?? 0;
  }

  void _onPlatformViewCreated(int id) {
    final ch = MethodChannel('com.kazenlo.app/purity_webview_$id');
    _webChannel = ch;
    ch.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'progress') {
        final p = (call.arguments as int?) ?? 0;
        setState(() => _progress = p);
      } else if (call.method == 'pageFinished') {
        setState(() => _progress = 100);
      }
    });
  }

  Future<void> _selectSite(int idx) async {
    setState(() {
      _siteIndex = idx;
      _progress = 8;
    });
    await _webChannel?.invokeMethod('loadUrl', {
      'url': _sites[idx].url,
      'proxyPort': _activeProxyPort,
    });
  }

  Future<void> _reload() async {
    setState(() => _progress = 8);
    await _webChannel?.invokeMethod('reload', {
      'proxyPort': _activeProxyPort,
    });
  }

  Future<void> _goBack() async {
    await _webChannel?.invokeMethod('goBack');
  }

  Future<void> _toggleProxyMode() async {
    setState(() {
      _useProxy = !_useProxy;
      _progress = 8;
    });
    await _webChannel?.invokeMethod('loadUrl', {
      'url': _sites[_siteIndex].url,
      'proxyPort': _activeProxyPort,
    });
  }

  @override
  void dispose() {
    _webChannel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final proxyPort = _activeProxyPort;
    final activeNode = model.proxyGroups.isNotEmpty
        ? (model.proxyGroups.first.now ?? '默认策略')
        : '未选择节点';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Site selector chips
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _sites.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              final s = _sites[idx];
              final selected = idx == _siteIndex;
              return GestureDetector(
                onTap: () => unawaited(_selectSite(idx)),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.accent.withValues(
                            alpha: colors.isDark ? 0.22 : 0.14,
                          )
                        : colors.panelSolid,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? colors.accent : colors.line,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.name,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: selected ? colors.accent : colors.ink,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        s.tag,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: selected
                              ? colors.accent.withValues(alpha: 0.85)
                              : colors.subtle,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        // Proxy route indicator + Back / Reload bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: colors.panelSolid,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.line),
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => unawaited(_toggleProxyMode()),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: proxyPort > 0
                        ? colors.good.withValues(alpha: 0.14)
                        : colors.panelSubtle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: proxyPort > 0 ? colors.good : colors.warn,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        proxyPort > 0 ? '代理检测' : '直连对照',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: proxyPort > 0 ? colors.good : colors.warn,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  proxyPort > 0
                      ? '节点：$activeNode (:$proxyPort)'
                      : '当前未走代理（点左侧切换）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: colors.muted),
                ),
              ),
              IconButton(
                onPressed: () => unawaited(_goBack()),
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 15),
                tooltip: '后退',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => unawaited(_reload()),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                tooltip: '重新检测',
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Embedded WebView card
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset + 96),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                decoration: BoxDecoration(
                  color: colors.panelSolid,
                  border: Border.all(color: colors.line),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    if (_progress > 0 && _progress < 100)
                      LinearProgressIndicator(
                        value: _progress / 100.0,
                        minHeight: 2.5,
                        color: colors.accent,
                        backgroundColor: Colors.transparent,
                      ),
                    Expanded(
                      child: Platform.isAndroid
                          ? AndroidView(
                              viewType: 'com.kazenlo.app/purity_webview',
                              layoutDirection: TextDirection.ltr,
                              creationParams: {
                                'url': _sites[_siteIndex].url,
                                'proxyPort': proxyPort,
                                'dark': colors.isDark,
                              },
                              creationParamsCodec: const StandardMessageCodec(),
                              onPlatformViewCreated: _onPlatformViewCreated,
                              gestureRecognizers: const {
                                Factory<OneSequenceGestureRecognizer>(
                                  EagerGestureRecognizer.new,
                                ),
                              },
                            )
                          : Center(
                              child: Text(
                                '内嵌纯度检测页仅在 Android 端可用',
                                style: TextStyle(color: colors.muted),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

import 'dart:convert';

import 'native.dart';

const matchLabels = {
  'domain': '域名',
  'domain_suffix': '域名后缀',
  'ip_cidr': 'CIDR',
};
const actionLabels = {'direct': '直连', 'reject': '拒绝'};

class Profile {
  const Profile(this.name, this.text);
  factory Profile.fromJson(Map<dynamic, dynamic> data) =>
      Profile(data['name'] as String, data['text'] as String);

  final String name;
  final String text;

  bool get isYaml {
    final lower = name.toLowerCase();
    if (lower.endsWith('.yaml') || lower.endsWith('.yml')) return true;
    if (lower.endsWith('.toml')) return false;
    for (final line in const LineSplitter().convert(text)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      if (t.startsWith('[')) return false;
      final colon = t.indexOf(':');
      final eq = t.indexOf('=');
      return colon >= 0 && (eq < 0 || colon < eq);
    }
    return false;
  }

  Map<String, String> toJson() => {'name': name, 'text': text};

  @override
  bool operator ==(Object other) =>
      other is Profile && other.name == name && other.text == text;

  @override
  int get hashCode => Object.hash(name, text);
}

class SubscriptionUserinfo {
  const SubscriptionUserinfo({
    this.upload = 0,
    this.download = 0,
    this.total = 0,
    this.expire,
  });

  factory SubscriptionUserinfo.fromJson(Map<dynamic, dynamic> data) =>
      SubscriptionUserinfo(
        upload: (data['upload'] as num?)?.toInt() ?? 0,
        download: (data['download'] as num?)?.toInt() ?? 0,
        total: (data['total'] as num?)?.toInt() ?? 0,
        expire: (data['expire'] as num?)?.toInt(),
      );

  static SubscriptionUserinfo? parseHeader(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    var upload = 0;
    var download = 0;
    var total = 0;
    int? expire;
    var found = false;
    for (final part in header.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq).trim().toLowerCase();
      final v = int.tryParse(part.substring(eq + 1).trim());
      if (v == null) continue;
      switch (k) {
        case 'upload':
          upload = v;
          found = true;
        case 'download':
          download = v;
          found = true;
        case 'total':
          total = v;
          found = true;
        case 'expire':
          expire = v > 0 ? v : null;
          found = true;
      }
    }
    if (!found) return null;
    return SubscriptionUserinfo(
      upload: upload,
      download: download,
      total: total,
      expire: expire,
    );
  }

  final int upload;
  final int download;
  final int total;
  final int? expire;

  int get used => upload + download;
  double get ratio => total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;

  Map<String, dynamic> toJson() => {
    'upload': upload,
    'download': download,
    'total': total,
    if (expire != null) 'expire': expire,
  };
}

class StoredProfile {
  const StoredProfile({
    required this.id,
    required this.name,
    required this.text,
    this.sourceUrl,
    this.updatedAt,
    this.userinfo,
  });

  factory StoredProfile.fromJson(Map<dynamic, dynamic> data) => StoredProfile(
    id: data['id'] as String,
    name: data['name'] as String,
    text: data['text'] as String,
    sourceUrl: data['sourceUrl'] as String?,
    updatedAt: data['updatedAt'] as String?,
    userinfo: data['userinfo'] is Map
        ? SubscriptionUserinfo.fromJson(data['userinfo'] as Map)
        : null,
  );

  final String id;
  final String name;
  final String text;
  final String? sourceUrl;
  final String? updatedAt;
  final SubscriptionUserinfo? userinfo;

  Profile toProfile() => Profile(name, text);

  StoredProfile copyWith({
    String? name,
    String? text,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? updatedAt,
    SubscriptionUserinfo? userinfo,
  }) => StoredProfile(
    id: id,
    name: name ?? this.name,
    text: text ?? this.text,
    sourceUrl: clearSourceUrl ? null : sourceUrl ?? this.sourceUrl,
    updatedAt: updatedAt ?? this.updatedAt,
    userinfo: userinfo ?? this.userinfo,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'text': text,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (updatedAt != null) 'updatedAt': updatedAt,
    if (userinfo != null) 'userinfo': userinfo!.toJson(),
  };
}

class ParsedConfig {
  ParsedConfig.fromMap(Map<String, dynamic> map)
    : isYaml = map['format'] == 'yaml',
      mixedPort = (map['mixed_port'] as int?) ?? 0,
      socksPort = (map['socks_port'] as int?) ?? 0,
      httpPort = (map['http_port'] as int?) ?? 0,
      hasTun = map['has_tun'] == true,
      tunEnabled = map['tun_enabled'] == true,
      allowLan = (map['allow_lan'] as bool?) ?? false,
      mode = (map['mode'] as String?) ?? 'rule',
      externalController = map['external_controller'] as String?,
      secret = map['secret'] as String?,
      proxyCount = (map['proxy_count'] as int?) ?? 0,
      groupCount = (map['group_count'] as int?) ?? 0,
      ruleCount = map['format'] == 'yaml'
          ? ((map['rule_count'] as int?) ?? 0)
          : ((map['rules'] as List<dynamic>?)?.length ?? 0),
      legacySocks = map['socks5'] as String?,
      legacyHttp = map['http_connect'] as String?;

  final bool isYaml;
  final int mixedPort;
  final int socksPort;
  final int httpPort;
  final bool hasTun;
  final bool tunEnabled;
  final bool allowLan;
  final String mode;
  final String? externalController;
  final String? secret;
  final int proxyCount;
  final int groupCount;
  final int ruleCount;
  final String? legacySocks;
  final String? legacyHttp;

  List<String> get configuredEndpoints {
    if (!isYaml) {
      return [?legacySocks, ?legacyHttp];
    }
    final host = allowLan ? '0.0.0.0' : '127.0.0.1';
    return [
      if (mixedPort > 0) '$host:$mixedPort',
      if (socksPort > 0) '$host:$socksPort',
      if (httpPort > 0) '$host:$httpPort',
    ];
  }
}

class Rule {
  Rule(this.match, this.value, this.action);

  String match;
  String value;
  String action;
}

class RuleTable {
  RuleTable.fromMap(Map<String, dynamic> map)
    : socks = map['socks5'] as String,
      http = map['http_connect'] as String,
      action = map['default_action'] as String,
      rules = (map['rules'] as List<dynamic>)
          .map(
            (entry) => Rule(
              entry['match'] as String,
              entry['value'] as String,
              entry['action'] as String,
            ),
          )
          .toList();

  String socks;
  String http;
  String action;
  final List<Rule> rules;

  static RuleTable? editable(NativeCore native, String source) {
    try {
      final parsed = native.parse(source);
      if (parsed['format'] != 'toml') return null;
      final table = RuleTable.fromMap(parsed);
      final normalized = source.replaceAll('\r\n', '\n').trim();
      return normalized == table.toToml().trim() ? table : null;
    } on FormatException {
      return null;
    }
  }

  String toToml() {
    final output = StringBuffer()
      ..writeln('socks5 = ${jsonEncode(socks)}')
      ..writeln('http_connect = ${jsonEncode(http)}')
      ..writeln('default_action = ${jsonEncode(action)}');
    for (final rule in rules) {
      output
        ..writeln()
        ..writeln('[[rules]]')
        ..writeln('match = ${jsonEncode(rule.match)}')
        ..writeln('value = ${jsonEncode(rule.value)}')
        ..writeln('action = ${jsonEncode(rule.action)}');
    }
    return output.toString();
  }
}

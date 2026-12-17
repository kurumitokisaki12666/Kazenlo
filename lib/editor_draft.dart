import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A separate, uncommitted snapshot. No draft ever enters the runtime profile.
class EditorDraft {
  EditorDraft._(this.id, this.fields)
    : initial = fields.map((c) => c.text).toList();

  static const channel = MethodChannel('com.kazenlo.app/drafts');
  static final _active = <EditorDraft>{};
  static final _writes = <Future<void>>{};
  static void install() {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'flush') await flush();
    });
  }

  static Future<void> flush() async {
    for (final d in _active.toList()) {
      if (d.failed || d.timer?.isActive == true) d._snapshot();
    }
    await Future.wait(_writes.toList());
  }

  final String id;
  final List<TextEditingController> fields;
  List<String> initial;
  Timer? timer;
  bool restored = false;
  bool failed = false;
  bool enabled = false;

  static Future<EditorDraft> open(
    BuildContext context,
    String id,
    List<TextEditingController> fields, {
    bool? android,
  }) async {
    final d = EditorDraft._(id, fields);
    if (!(android ?? Platform.isAndroid)) return d;
    try {
      final raw = await channel.invokeMethod<String>('read', {'id': id});
      if (!context.mounted) return d;
      if (raw != null) {
        final snapshot = jsonDecode(raw) as Map;
        final values = (snapshot['values'] as List).cast<String>();
        if (jsonEncode(snapshot['initial']) == jsonEncode(d.initial) &&
            values.length == fields.length &&
            fields.indexed.every((e) => e.$2.text == d.initial[e.$1])) {
          for (final (i, c) in fields.indexed) {
            final offset = (snapshot['cursor'][i] as int).clamp(
              0,
              values[i].length,
            );
            c.value = TextEditingValue(
              text: values[i],
              selection: TextSelection.collapsed(offset: offset),
            );
          }
          d.restored = true;
          d._notice(context, '已恢复上次编辑，尚未保存');
        }
      }
    } catch (_) {
      if (!context.mounted) return d;
      d._notice(context, '无法读取本机草稿');
    }
    d.enabled = true;
    _active.add(d);
    for (final c in fields) {
      c.addListener(d._changed);
    }
    return d;
  }

  void _notice(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  void _changed() {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 300), _snapshot);
  }

  void _snapshot() {
    timer?.cancel();
    final values = fields.map((c) => c.text).toList();
    _write(
      fields.indexed.every((e) => e.$2.text == initial[e.$1])
          ? null
          : jsonEncode({
              'initial': initial,
              'values': values,
              'cursor': fields.map((c) => c.selection.extentOffset).toList(),
            }),
    );
  }

  Future<void> _write(String? body) {
    final op = channel
        .invokeMethod<void>('write', {'id': id, 'body': body})
        .then<void>(
          (_) {
            failed = false;
          },
          onError: (Object _) {
            failed = true;
          },
        );
    _writes.add(op);
    return op.whenComplete(() {
      _writes.remove(op);
    });
  }

  void close({bool discard = false}) {
    if (!_active.remove(this)) return;
    for (final c in fields) {
      c.removeListener(_changed);
    }
    if (discard) {
      timer?.cancel();
      unawaited(clear());
    } else if (timer?.isActive == true) {
      _snapshot();
    }
  }

  Future<void> clear() async {
    if (!enabled) return;
    if (_active.contains(this)) {
      timer?.cancel();
      initial = fields.map((c) => c.text).toList();
    }
    await _write(null);
  }
}

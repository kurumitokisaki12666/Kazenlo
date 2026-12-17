import 'package:flutter_test/flutter_test.dart';
import 'package:kazenlo/editor_draft.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('flush, resume, isolate, detect stale edits and discard', (
    t,
  ) async {
    final data = <String, String?>{};
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(EditorDraft.channel, (call) async {
      final key = call.arguments['id'] as String;
      if (call.method == 'read') return data[key];
      data[key] = call.arguments['body'] as String?;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(EditorDraft.channel, null),
    );
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('test'))));
    final context = t.element(find.text('test'));
    Future<EditorDraft> open(String key, [String initial = 'base']) =>
        EditorDraft.open(context, key, [
          TextEditingController(text: initial),
          TextEditingController(),
        ], android: true);
    final a = await open('a');
    a.fields.first.text = '草稿 • first';
    a.fields.first.selection = const TextSelection.collapsed(offset: 2);
    a.fields.last.text = 'last';
    await EditorDraft.flush();
    a.close();
    final b = await open('b');
    expect(b.restored, isFalse);
    b.close();
    final stale = await open('a', 'updated');
    expect(stale.restored, isFalse);
    expect(stale.fields.first.text, 'updated');
    stale.close();
    final next = await open('a');
    expect(next.restored, isTrue);
    expect(next.fields.first.selection.extentOffset, 2);
    expect(next.fields.last.text, 'last');
    next.fields.last.text = 'new';
    next.close(discard: true);
    await EditorDraft.flush();
    expect(data['a'], isNull);
    final edit = await open('a');
    edit.fields.first.text = 'unsaved';
    edit.close();
    await EditorDraft.flush();
    expect(data['a'], isNotNull);
    await edit.clear();
    expect(data['a'], isNull);
    await t.pumpAndSettle();
  });
}

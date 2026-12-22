import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/src/ui/custom_text_edit.dart';

/// Linux reports one accented letter as several changes of the field. These
/// tests play the changes the way the system's input methods send them.
void main() {
  /// Mounts a focused [CustomTextEdit] that adds what it inserts to [inserts].
  Future<void> showEditor(WidgetTester tester, List<String> inserts) async {
    final focusNode = FocusNode();

    addTearDown(focusNode.dispose);

    final editor = CustomTextEdit(
      focusNode: focusNode,
      autofocus: true,
      onInsert: inserts.add,
      onDelete: () {},
      onComposing: (_) {},
      onAction: (_) {},
      onKeyEvent: (_, __) => KeyEventResult.ignored,
      child: const SizedBox(width: 100, height: 100),
    );

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: editor)));
    await tester.pump();

    expect(
      tester.testTextInput.hasAnyClients,
      isTrue,
      reason: 'with no input connection no change would ever arrive',
    );
  }

  /// Delivers one change of the field: [text] put over the range from [start]
  /// to [end] of [oldText]. A range of -1 is a change of no text.
  Future<void> sendChange(
    WidgetTester tester, {
    required String oldText,
    String text = '',
    int start = -1,
    int end = -1,
    int cursor = 0,
    TextRange composing = TextRange.empty,
  }) async {
    final change = <String, dynamic>{
      'oldText': oldText,
      'deltaText': text,
      'deltaStart': start,
      'deltaEnd': end,
      'selectionBase': cursor,
      'selectionExtent': cursor,
      'composingBase': composing.start,
      'composingExtent': composing.end,
    };

    // A client id of -1 stands for whichever client is open.
    final call = MethodCall('TextInputClient.updateEditingStateWithDeltas', [
      -1,
      {
        'deltas': [change],
      },
    ]);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(call),
      (_) {},
    );
    await tester.pump();
  }

  /// Composes [composed] in an empty field.
  Future<void> compose(WidgetTester tester, String composed) async {
    await sendChange(
      tester,
      oldText: '',
      text: composed,
      start: 0,
      end: 0,
      cursor: composed.length,
      composing: TextRange(start: 0, end: composed.length),
    );
  }

  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('an accented letter from ibus is inserted once', (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await compose(tester, '´');

    expect(inserts, isEmpty);

    // The commit, then the composed text cleared, then the end of composing.
    await sendChange(
      tester,
      oldText: '´',
      text: 'é',
      start: 0,
      end: 1,
      cursor: 1,
    );
    await sendChange(tester, oldText: 'é', start: 1, end: 1, cursor: 1);
    await sendChange(tester, oldText: 'é', cursor: 1);

    expect(inserts, ['é']);
  }, variant: linux);

  testWidgets('an accented letter from GTK is inserted once', (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await compose(tester, '´');

    // The composed text cleared, the end of composing, then the commit.
    await sendChange(tester, oldText: '´', start: 0, end: 1);
    await sendChange(tester, oldText: '');
    await sendChange(
      tester,
      oldText: '',
      text: 'é',
      start: 0,
      end: 0,
      cursor: 1,
    );

    expect(inserts, ['é']);
  }, variant: linux);

  testWidgets('letters inserted before the field is cleared go out once each',
      (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await sendChange(
      tester,
      oldText: '',
      text: 'é',
      start: 0,
      end: 0,
      cursor: 1,
    );
    await sendChange(
      tester,
      oldText: 'é',
      text: 'é',
      start: 1,
      end: 1,
      cursor: 2,
    );

    expect(inserts, ['é', 'é']);
  }, variant: linux);

  testWidgets('a word committed exactly as composed is inserted',
      (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await compose(tester, '한');
    await sendChange(
      tester,
      oldText: '한',
      text: '한',
      start: 0,
      end: 1,
      cursor: 1,
    );
    await sendChange(tester, oldText: '한', cursor: 1);

    expect(inserts, ['한']);
  }, variant: linux);

  testWidgets('a commit that extends the composed text is inserted whole',
      (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await compose(tester, 'ni');
    await sendChange(
      tester,
      oldText: 'ni',
      text: 'nihao',
      start: 0,
      end: 2,
      cursor: 5,
    );

    expect(inserts, ['nihao']);
  }, variant: linux);

  testWidgets('a word given up while composing inserts nothing',
      (tester) async {
    final inserts = <String>[];

    await showEditor(tester, inserts);
    await compose(tester, 'ni');
    await sendChange(tester, oldText: 'ni', start: 0, end: 2);
    await sendChange(tester, oldText: '');

    expect(inserts, isEmpty);
  }, variant: linux);

  testWidgets('only Linux asks for the changes', (tester) async {
    await showEditor(tester, []);

    final arguments = tester.testTextInput.setClientArgs;
    final isLinux = debugDefaultTargetPlatformOverride == TargetPlatform.linux;

    expect(arguments?['enableDeltaModel'], isLinux);
  }, variant: TargetPlatformVariant.desktop());
}

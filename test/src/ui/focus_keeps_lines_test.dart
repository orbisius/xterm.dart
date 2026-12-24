import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';
import 'package:xterm/src/ui/render.dart';

/// A focus change only changes how the cursor looks, so the terminal draws the
/// lines it already recorded and repaints the cursor alone; repainting every
/// line for it cost each focus change a full paint. New output records the
/// lines again, so nothing stale is drawn.
void main() {
  testWidgets('focus keeps the recorded lines, output records new ones', (
    tester,
  ) async {
    final terminal = Terminal();
    final focusNode = FocusNode();

    addTearDown(focusNode.dispose);

    terminal.write('first line\r\nsecond line');

    final terminalView = TerminalView(terminal, focusNode: focusNode);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: terminalView)));

    final viewState = tester.state<TerminalViewState>(
      find.byType(TerminalView),
    );
    final renderTerminal = viewState.renderTerminal;

    final pictureBeforeFocus = _paintAndReadLinesPicture(renderTerminal);

    expect(pictureBeforeFocus, isNotNull, reason: 'the lines are one picture');

    focusNode.requestFocus();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);

    final pictureAfterFocus = _paintAndReadLinesPicture(renderTerminal);

    expect(
      identical(pictureAfterFocus, pictureBeforeFocus),
      isTrue,
      reason: 'the focus change recorded the lines again',
    );

    terminal.write('\r\nthird line');
    await tester.pump();

    final pictureAfterOutput = _paintAndReadLinesPicture(renderTerminal);

    expect(
      identical(pictureAfterOutput, pictureBeforeFocus),
      isFalse,
      reason: 'new output drew the old lines',
    );
  });
}

/// Paints [renderTerminal] into a recording canvas and returns the picture it
/// drew, or null when it drew none.
Picture? _paintAndReadLinesPicture(RenderTerminal renderTerminal) {
  final canvas = TestRecordingCanvas();
  final context = TestRecordingPaintingContext(canvas);

  renderTerminal.paint(context, Offset.zero);

  for (final call in canvas.invocations) {
    final invocation = call.invocation;

    if (invocation.memberName == #drawPicture) {
      final picture = invocation.positionalArguments.first as Picture;

      return picture;
    }
  }

  return null;
}

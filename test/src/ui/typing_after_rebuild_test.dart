import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// Pins that a terminal view mounted on a focus node that ALREADY has the focus
/// takes typing at once. A host that keeps its node across a rebuild, such as a
/// split whose other half was just closed, mounts its view this way, and no focus
/// change follows to open the typing connection.
void main() {
  testWidgets('a view rebuilt on a focused node takes typing', (tester) async {
    final typed = <String>[];
    final terminal = Terminal(onOutput: typed.add);
    final focusNode = FocusNode();

    addTearDown(focusNode.dispose);

    await tester.pumpWidget(_buildHost(terminal: terminal, node: focusNode));

    focusNode.requestFocus();
    await tester.pump();

    tester.testTextInput.enterText('a');
    await tester.pump();

    expect(typed, ['a']);

    // Another key throws the old view away and builds a new one on the same node.
    await tester.pumpWidget(
      _buildHost(terminal: terminal, node: focusNode, key: const ValueKey(2)),
    );
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);

    tester.testTextInput.enterText('b');
    await tester.pump();

    expect(typed, ['a', 'b']);
  });

  testWidgets('each view closes its connection before the next one opens', (
    tester,
  ) async {
    final terminal = Terminal();
    final focusNode = FocusNode();

    addTearDown(focusNode.dispose);

    await tester.pumpWidget(_buildHost(terminal: terminal, node: focusNode));

    focusNode.requestFocus();
    await tester.pump();

    tester.testTextInput.log.clear();

    await tester.pumpWidget(
      _buildHost(terminal: terminal, node: focusNode, key: const ValueKey(2)),
    );
    await tester.pump();

    final clientCalls = <String>[];

    for (final call in tester.testTextInput.log) {
      if (call.method.endsWith('Client')) {
        clientCalls.add(call.method);
      }
    }

    expect(clientCalls, ['TextInput.clearClient', 'TextInput.setClient']);
  });

  testWidgets('a view rebuilt without the focus leaves the typing alone', (
    tester,
  ) async {
    final terminal = Terminal();
    final focusNode = FocusNode();

    addTearDown(focusNode.dispose);

    await tester.pumpWidget(_buildHost(terminal: terminal, node: focusNode));

    await tester.pumpWidget(
      _buildHost(terminal: terminal, node: focusNode, key: const ValueKey(2)),
    );
    await tester.pump();

    expect(focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.hasAnyClients, isFalse);
  });
}

Widget _buildHost({
  required Terminal terminal,
  required FocusNode node,
  Key? key,
}) {
  final view = TerminalView(terminal, key: key, focusNode: node);
  final host = MaterialApp(home: Scaffold(body: view));

  return host;
}

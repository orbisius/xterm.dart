import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// PINS that a view scrolled up into the history keeps showing the same text
/// while new output arrives, also once the scrollback is full.
///
/// With the scrollback full, every new line drops the oldest one and moves the
/// rest up by one. A view that only keeps its pixel offset then shows the next
/// line, so the text the user is reading creeps up a row per line of output.
void main() {
  testWidgets(
    'a full scrollback keeps the text under the view',
    _pinFullScrollback,
  );
  testWidgets(
    'a growing scrollback keeps the text under the view',
    _pinGrowingScrollback,
  );
  testWidgets(
    'a view at the bottom still follows new output',
    _pinBottomFollows,
  );
  testWidgets('a view at the top stays at the top', _pinTopStaysTop);
  testWidgets(
    'a view near the top rests at the top once its lines are dropped',
    _pinNearTopRestsAtTop,
  );
}

const double _viewWidth = 400;
const double _viewHeight = 300;

/// How far above the bottom a test scrolls: well inside the history.
const double _scrolledUpPixels = 600;

/// A scrollback that 400 written lines fill and overflow.
const int _smallMaxLines = 300;

/// A scrollback that 400 written lines leave room in.
const int _largeMaxLines = 1000;

const int _initialLineCount = 400;

const int _newLineCount = 5;

/// The view as a host builds it.
Future<void> _pumpView({
  required WidgetTester tester,
  required _ScrollFixture fixture,
}) async {
  final view = TerminalView(
    fixture.terminal,
    scrollController: fixture.scrollController,
  );
  final app = MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: _viewWidth,
        height: _viewHeight,
        child: view,
      ),
    ),
  );

  await tester.pumpWidget(app);
  await tester.pump();
}

/// A terminal with [maxLines] of scrollback, its view on screen, and the
/// initial lines written.
Future<_ScrollFixture> _startTerminal({
  required WidgetTester tester,
  required int maxLines,
}) async {
  final terminal = Terminal(maxLines: maxLines);
  final scrollController = ScrollController();

  addTearDown(scrollController.dispose);

  final fixture = _ScrollFixture(
    terminal: terminal,
    scrollController: scrollController,
  );

  await _pumpView(tester: tester, fixture: fixture);

  _writeLines(terminal: terminal, prefix: 'old', count: _initialLineCount);
  await tester.pump();

  return fixture;
}

void _writeLines({
  required Terminal terminal,
  required String prefix,
  required int count,
}) {
  for (var i = 0; i < count; i++) {
    terminal.write('$prefix $i\r\n');
  }
}

double _readLineHeight(WidgetTester tester) {
  final state = tester.state<TerminalViewState>(find.byType(TerminalView));

  final lineHeight = state.renderTerminal.lineHeight;

  return lineHeight;
}

/// The text of the line at the top of the view.
String _readTopLineText({
  required WidgetTester tester,
  required _ScrollFixture fixture,
}) {
  final lineHeight = _readLineHeight(tester);
  final topIndex = (fixture.scrollController.offset / lineHeight).floor();
  final topLine = fixture.terminal.buffer.lines[topIndex];

  var text = topLine.getText();
  text = text.trim();

  return text;
}

/// Scrolls the view [_scrolledUpPixels] above the bottom.
Future<void> _scrollUp({
  required WidgetTester tester,
  required _ScrollFixture fixture,
}) async {
  final position = fixture.scrollController.position;
  final scrolledUpOffset = position.maxScrollExtent - _scrolledUpPixels;

  fixture.scrollController.jumpTo(scrolledUpOffset);
  await tester.pump();
}

Future<void> _pinFullScrollback(WidgetTester tester) async {
  final fixture = await _startTerminal(
    tester: tester,
    maxLines: _smallMaxLines,
  );

  await _scrollUp(tester: tester, fixture: fixture);

  final lineCount = fixture.terminal.buffer.lines.length;

  expect(lineCount, _smallMaxLines, reason: 'the scrollback never filled');

  final topTextBefore = _readTopLineText(tester: tester, fixture: fixture);

  _writeLines(terminal: fixture.terminal, prefix: 'new', count: _newLineCount);
  await tester.pump();

  final topTextAfter = _readTopLineText(tester: tester, fixture: fixture);

  expect(topTextAfter, topTextBefore);
}

Future<void> _pinGrowingScrollback(WidgetTester tester) async {
  final fixture = await _startTerminal(
    tester: tester,
    maxLines: _largeMaxLines,
  );

  await _scrollUp(tester: tester, fixture: fixture);

  final topTextBefore = _readTopLineText(tester: tester, fixture: fixture);

  _writeLines(terminal: fixture.terminal, prefix: 'new', count: _newLineCount);
  await tester.pump();

  final topTextAfter = _readTopLineText(tester: tester, fixture: fixture);

  expect(topTextAfter, topTextBefore);
}

Future<void> _pinBottomFollows(WidgetTester tester) async {
  final fixture = await _startTerminal(
    tester: tester,
    maxLines: _smallMaxLines,
  );

  _writeLines(terminal: fixture.terminal, prefix: 'new', count: _newLineCount);
  await tester.pump();

  final position = fixture.scrollController.position;

  expect(position.pixels, position.maxScrollExtent);
}

Future<void> _pinTopStaysTop(WidgetTester tester) async {
  final fixture = await _startTerminal(
    tester: tester,
    maxLines: _smallMaxLines,
  );

  fixture.scrollController.jumpTo(0);
  await tester.pump();

  _writeLines(terminal: fixture.terminal, prefix: 'new', count: _newLineCount);
  await tester.pump();

  final offset = fixture.scrollController.offset;

  expect(offset, 0);
}

/// More lines dropped than the view sits below the top: it rests at the top,
/// on the oldest lines left, rather than keeping an offset over newer text.
Future<void> _pinNearTopRestsAtTop(WidgetTester tester) async {
  final fixture = await _startTerminal(
    tester: tester,
    maxLines: _smallMaxLines,
  );
  final lineHeight = _readLineHeight(tester);

  fixture.scrollController.jumpTo(lineHeight * 2);
  await tester.pump();

  _writeLines(terminal: fixture.terminal, prefix: 'new', count: _newLineCount);
  await tester.pump();

  final offset = fixture.scrollController.offset;

  expect(offset, 0, reason: 'the view kept its offset over newer text');
}

/// What a test drives: the terminal and the controller of its view's scroll.
class _ScrollFixture {
  _ScrollFixture({required this.terminal, required this.scrollController});

  final Terminal terminal;

  final ScrollController scrollController;
}

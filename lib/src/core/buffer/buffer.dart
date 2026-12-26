import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:xterm/src/core/buffer/alt_screen_scroll.dart';
import 'package:xterm/src/core/buffer/cell_offset.dart';
import 'package:xterm/src/core/buffer/line.dart';
import 'package:xterm/src/core/buffer/range_line.dart';
import 'package:xterm/src/core/buffer/range.dart';
import 'package:xterm/src/core/charset.dart';
import 'package:xterm/src/core/cursor.dart';
import 'package:xterm/src/core/reflow.dart';
import 'package:xterm/src/core/state.dart';
import 'package:xterm/src/utils/circular_buffer.dart';
import 'package:xterm/src/utils/unicode_v11.dart';

class Buffer {
  final TerminalState terminal;

  final int maxLines;

  final bool isAltBuffer;

  /// Characters that break selection when calling [getWordBoundary]. If null,
  /// defaults to [defaultWordSeparators].
  final Set<int>? wordSeparators;

  Buffer(
    this.terminal, {
    required this.maxLines,
    required this.isAltBuffer,
    this.wordSeparators,
  }) {
    for (int i = 0; i < terminal.viewHeight; i++) {
      lines.push(_newEmptyLine());
    }

    resetVerticalMargins();
  }

  int _cursorX = 0;

  int _cursorY = 0;

  late int _marginTop;

  late int _marginBottom;

  var _savedCursorX = 0;

  var _savedCursorY = 0;

  final _savedCursorStyle = CursorStyle();

  final charset = Charset();

  /// Width of the viewport in columns. Also the index of the last column.
  int get viewWidth => terminal.viewWidth;

  /// Height of the viewport in rows. Also the index of the last line.
  int get viewHeight => terminal.viewHeight;

  /// lines of the buffer. the length of [lines] should always be equal or
  /// greater than [viewHeight].
  late final lines = IndexAwareCircularBuffer<BufferLine>(maxLines);

  /// Total number of lines in the buffer. Always equal or greater than
  /// [viewHeight].
  int get height => lines.length;

  /// Horizontal position of the cursor relative to the top-left cornor of the
  /// screen, starting from 0.
  int get cursorX => _cursorX.clamp(0, terminal.viewWidth - 1);

  /// Vertical position of the cursor relative to the top-left cornor of the
  /// screen, starting from 0.
  int get cursorY => _cursorY;

  /// Index of the first line in the scroll region.
  int get marginTop => _marginTop;

  /// Index of the last line in the scroll region.
  int get marginBottom => _marginBottom;

  /// The number of lines above the viewport.
  int get scrollBack => height - viewHeight;

  /// Vertical position of the cursor relative to the top of the buffer,
  /// starting from 0.
  int get absoluteCursorY => _cursorY + scrollBack;

  /// Absolute index of the first line in the scroll region.
  int get absoluteMarginTop => _marginTop + scrollBack;

  /// Absolute index of the last line in the scroll region.
  int get absoluteMarginBottom => _marginBottom + scrollBack;

  /// Writes data to the _terminal. Terminal sequences or special characters are
  /// not interpreted and directly added to the buffer.
  ///
  /// See also: [Terminal.write]
  void write(String text) {
    for (var char in text.runes) {
      writeChar(char);
    }
  }

  /// Writes a single character to the _terminal. Escape sequences or special
  /// characters are not interpreted and directly added to the buffer.
  ///
  /// See also: [Terminal.writeChar]
  void writeChar(int codePoint) {
    codePoint = charset.translate(codePoint);

    final cellWidth = unicodeV11.wcwidth(codePoint);

    // A wide character needs two cells, so it does not fit in the last column
    // either.
    final isPastMargin = _cursorX >= terminal.viewWidth ||
        (cellWidth == 2 && _cursorX == terminal.viewWidth - 1);

    if (isPastMargin) {
      if (terminal.autoWrapMode) {
        // A wide character moves to the next row whole, as in xterm, and the
        // cell it leaves is cleared, so no stale character sits between the
        // two halves of the line.
        if (_cursorX < terminal.viewWidth) {
          currentLine.eraseRange(
            start: _cursorX,
            end: terminal.viewWidth,
            style: terminal.cursor,
          );
        }

        index();
        setCursorX(0);
        currentLine.isWrapped = true;
      } else {
        // With autowrap off (DECAWM) nothing moves past the margin: the last
        // column is written over, and a wide character that cannot fit is
        // dropped, as xterm does.
        if (cellWidth == 2) {
          return;
        }

        setCursorX(terminal.viewWidth - 1);
      }
    }

    final line = currentLine;
    line.setCell(_cursorX, codePoint, cellWidth, terminal.cursor);

    if (_cursorX < viewWidth) {
      _cursorX++;
    }

    if (cellWidth == 2) {
      writeChar(0);
    }
  }

  /// Writes [chars] from [start] until [end] as plain single-cell characters,
  /// resolving the line, the style and the wrap check ONCE for the whole run
  /// rather than once per character.
  ///
  /// Per character, [writeChar] translates a charset, measures a width, checks
  /// the margin and looks the current line up through the scrollback's index
  /// arithmetic. None of that varies inside a run that stays on one line, and
  /// bulk output is almost entirely such runs.
  ///
  /// Returns how many were written, which is short of the run when it reaches
  /// the right margin, and zero when the run cannot be written this way at all
  /// — a translating charset is active, or the cursor is already at the margin
  /// with a wrap pending. The caller writes the rest through [writeChar].
  int writeChars(Uint32List chars, int start, int end) {
    if (!charset.isAscii) {
      return 0;
    }

    if (_cursorX >= terminal.viewWidth) {
      return 0;
    }

    final roomOnLine = viewWidth - _cursorX;
    var writeCount = end - start;

    if (writeCount > roomOnLine) {
      writeCount = roomOnLine;
    }

    final line = currentLine;
    final style = terminal.cursor;

    for (var offset = 0; offset < writeCount; offset++) {
      line.setCell(_cursorX + offset, chars[start + offset], 1, style);
    }

    _cursorX += writeCount;

    return writeCount;
  }

  /// The line at the current cursor position.
  BufferLine get currentLine {
    return lines[absoluteCursorY];
  }

  void backspace() {
    if (_cursorX == 0 && currentLine.isWrapped) {
      currentLine.isWrapped = false;
      moveCursor(viewWidth - 1, -1);
    } else if (_cursorX == viewWidth) {
      moveCursor(-2, 0);
    } else {
      moveCursor(-1, 0);
    }
  }

  /// Erases the viewport from the cursor position to the end of the buffer,
  /// including the cursor position.
  void eraseDisplayFromCursor() {
    eraseLineFromCursor();

    for (var i = absoluteCursorY + 1; i < height; i++) {
      final line = lines[i];
      line.isWrapped = false;
      line.eraseRange(start: 0, end: viewWidth, style: terminal.cursor);
    }
  }

  /// Erases the viewport from the top-left corner to the cursor, including the
  /// cursor.
  void eraseDisplayToCursor() {
    eraseLineToCursor();

    // Everything above the cursor is erased, so no line runs into the cursor's
    // row any more.
    currentLine.isWrapped = false;

    for (var i = 0; i < _cursorY; i++) {
      final line = lines[i + scrollBack];
      line.isWrapped = false;
      line.eraseRange(start: 0, end: viewWidth, style: terminal.cursor);
    }
  }

  /// Erases the whole viewport.
  void eraseDisplay() {
    for (var i = 0; i < viewHeight; i++) {
      final line = lines[i + scrollBack];
      line.isWrapped = false;
      line.eraseRange(start: 0, end: viewWidth, style: terminal.cursor);
    }
  }

  /// Erases the line from the cursor to the end of the line, including the
  /// cursor position.
  void eraseLineFromCursor() {
    _endWrapIntoNextRow();
    currentLine.eraseRange(
      start: _cursorX,
      end: viewWidth,
      style: terminal.cursor,
    );
  }

  /// Erases the line from the start of the line to the cursor, including the
  /// cursor.
  ///
  /// No wrap flag changes: the row's end is still there, so the row below still
  /// follows on from it, and the row above still runs into it.
  void eraseLineToCursor() {
    currentLine.eraseRange(start: 0, end: _cursorX + 1, style: terminal.cursor);
  }

  /// Erases the line at the current cursor position.
  void eraseLine() {
    _endWrapIntoNextRow();
    currentLine.eraseRange(start: 0, end: viewWidth, style: terminal.cursor);
  }

  /// Ends the line at the cursor's row, so the row below no longer continues
  /// it. For an erase that reaches the right margin.
  ///
  /// [BufferLine.isWrapped] sits on the row that continues, so the wrap this
  /// row's end made is the NEXT row's flag. The cursor row's own flag says the
  /// row above ran into this one, and erasing this row cannot change that:
  /// zsh redraws a wrapped command line by erasing the continuation row from
  /// column 0, and clearing that row's flag would make [getText] put a newline
  /// in the middle of a line the screen shows as one.
  void _endWrapIntoNextRow() {
    final nextLineIndex = absoluteCursorY + 1;

    if (nextLineIndex >= lines.length) {
      return;
    }

    lines[nextLineIndex].isWrapped = false;
  }

  /// Erases [count] cells starting at the cursor position.
  void eraseChars(int count) {
    final start = _cursorX;
    currentLine.eraseRange(
      start: start,
      end: start + count,
      style: terminal.cursor,
    );
  }

  void scrollDown(int lines) {
    if (isAltBuffer) {
      _reportAltScreenScroll(
        regionTop: _marginTop,
        regionBottom: _marginBottom,
        count: -lines,
      );
    }

    for (var i = absoluteMarginBottom; i >= absoluteMarginTop; i--) {
      if (i >= absoluteMarginTop + lines) {
        this.lines[i] = this.lines[i - lines];
      } else {
        this.lines[i] = _newEmptyLine();
      }
    }
  }

  void scrollUp(int lines) {
    if (isAltBuffer) {
      _reportAltScreenScroll(
        regionTop: _marginTop,
        regionBottom: _marginBottom,
        count: lines,
      );
    }

    for (var i = absoluteMarginTop; i <= absoluteMarginBottom; i++) {
      if (i <= absoluteMarginBottom - lines) {
        this.lines[i] = this.lines[i + lines];
      } else {
        this.lines[i] = _newEmptyLine();
      }
    }
  }

  /// Reports a move of the alternate screen's rows before it happens, while
  /// the rows it is about to overwrite or keep still hold their content — see
  /// [AltScreenScroll].
  void _reportAltScreenScroll({
    required int regionTop,
    required int regionBottom,
    required int count,
    bool isRetained = false,
  }) {
    if (count == 0) {
      return;
    }

    final onScrolled = terminal.onAltScreenScrolled;

    if (onScrolled == null) {
      return;
    }

    final regionHeight = regionBottom - regionTop + 1;

    var lostCount = count.abs();

    if (lostCount > regionHeight) {
      lostCount = regionHeight;
    }

    // Rows leave from the edge the region moved AWAY from — the top when it
    // moved up, the bottom when it moved down.
    var firstLostRow = regionTop;

    if (count < 0) {
      firstLostRow = regionBottom - lostCount + 1;
    }

    final lostLines = <BufferLine>[];

    for (var offset = 0; offset < lostCount; offset++) {
      lostLines.add(lines[scrollBack + firstLostRow + offset]);
    }

    final scroll = AltScreenScroll(
      marginTop: regionTop,
      marginBottom: regionBottom,
      count: count,
      lines: lostLines,
      isRetained: isRetained,
    );

    onScrolled(scroll);
  }

  /// https://vt100.net/docs/vt100-ug/chapter3.html#IND IND – Index
  ///
  /// ESC D
  ///
  /// [index] causes the active position to move downward one line without
  /// changing the column position. If the active position is at the bottom
  /// margin, a scroll up is performed.
  void index() {
    if (isInVerticalMargin) {
      if (_cursorY == _marginBottom) {
        // The line leaving the top is KEPT on both screens, so a full-screen
        // program's output stays in the buffer, readable like any other. A
        // region that starts lower keeps nothing: the rows above it never
        // move, so no line leaves the screen.
        if (marginTop == 0) {
          // Reported BEFORE the add: at full capacity the add recycles the
          // oldest line, and a host that tracks screen rows has no other sign
          // that the screen moved, since the buffer's height no longer changes.
          if (isAltBuffer) {
            _reportAltScreenScroll(
              regionTop: _marginTop,
              regionBottom: _marginBottom,
              count: 1,
              isRetained: true,
            );
          }

          _addBlankLine(absoluteMarginBottom + 1);
        } else {
          scrollUp(1);
        }
      } else {
        moveCursorY(1);
      }
      return;
    }

    // the cursor is not in the scrollable region
    if (_cursorY >= viewHeight - 1) {
      // we are at the bottom
      if (isAltBuffer) {
        scrollUp(1);
      } else {
        _addBlankLine(lines.length);
      }
    } else {
      // there're still lines so we simply move cursor down.
      moveCursorY(1);
    }
  }

  void lineFeed() {
    index();
    if (terminal.lineFeedMode) {
      setCursorX(0);
    }
  }

  /// https://terminalguide.namepad.de/seq/a_esc_cm/
  void reverseIndex() {
    if (isInVerticalMargin) {
      if (_cursorY == _marginTop) {
        scrollDown(1);
      } else {
        moveCursorY(-1);
      }
    } else {
      moveCursorY(-1);
    }
  }

  void cursorGoForward() {
    _cursorX = min(_cursorX + 1, viewWidth);
  }

  void setCursorX(int cursorX) {
    _cursorX = cursorX.clamp(0, viewWidth - 1);
  }

  void setCursorY(int cursorY) {
    _cursorY = cursorY.clamp(0, viewHeight - 1);
  }

  void moveCursorX(int offset) {
    setCursorX(_cursorX + offset);
  }

  void moveCursorY(int offset) {
    setCursorY(_cursorY + offset);
  }

  void setCursor(int cursorX, int cursorY) {
    var maxCursorY = viewHeight - 1;

    if (terminal.originMode) {
      cursorY += _marginTop;
      maxCursorY = _marginBottom;
    }

    _cursorX = cursorX.clamp(0, viewWidth - 1);
    _cursorY = cursorY.clamp(0, maxCursorY);
  }

  void moveCursor(int offsetX, int offsetY) {
    final cursorX = _cursorX + offsetX;
    final cursorY = _cursorY + offsetY;
    setCursor(cursorX, cursorY);
  }

  /// Save cursor position, charmap and text attributes.
  void saveCursor() {
    _savedCursorX = _cursorX;
    _savedCursorY = _cursorY;
    _savedCursorStyle.foreground = terminal.cursor.foreground;
    _savedCursorStyle.background = terminal.cursor.background;
    _savedCursorStyle.attrs = terminal.cursor.attrs;
    charset.save();
  }

  /// Restore cursor position, charmap and text attributes.
  void restoreCursor() {
    // The screen may have got smaller since the save.
    _cursorX = _savedCursorX.clamp(0, viewWidth);
    _cursorY = _savedCursorY.clamp(0, viewHeight - 1);
    terminal.cursor.foreground = _savedCursorStyle.foreground;
    terminal.cursor.background = _savedCursorStyle.background;
    terminal.cursor.attrs = _savedCursorStyle.attrs;
    charset.restore();
  }

  /// Sets the vertical scrolling margin to [top] and [bottom].
  /// Both values must be between 0 and [viewHeight] - 1.
  void setVerticalMargins(int top, int bottom) {
    _marginTop = top.clamp(0, viewHeight - 1);
    _marginBottom = bottom.clamp(0, viewHeight - 1);

    _marginTop = min(_marginTop, _marginBottom);
    _marginBottom = max(_marginTop, _marginBottom);
  }

  bool get isInVerticalMargin {
    return _cursorY >= _marginTop && _cursorY <= _marginBottom;
  }

  void resetVerticalMargins() {
    setVerticalMargins(0, viewHeight - 1);
  }

  void deleteChars(int count) {
    final start = _cursorX.clamp(0, viewWidth);
    count = min(count, viewWidth - start);
    currentLine.removeCells(start, count, terminal.cursor);
  }

  /// Remove all lines above the top of the viewport.
  void clearScrollback() {
    if (height <= viewHeight) {
      return;
    }

    lines.trimStart(scrollBack);
  }

  /// Clears the viewport and scrollback buffer. Then fill with empty lines.
  void clear() {
    lines.clear();
    for (int i = 0; i < viewHeight; i++) {
      lines.push(_newEmptyLine());
    }
  }

  void insertBlankChars(int count) {
    currentLine.insertCells(_cursorX, count, terminal.cursor);
  }

  void insertLines(int count) {
    if (!isInVerticalMargin) {
      return;
    }

    setCursorX(0);

    // Number of lines from the cursor to the bottom of the scrollable region
    // including the cursor itself.
    final linesBelow = absoluteMarginBottom - absoluteCursorY + 1;

    // Number of empty lines to insert.
    final linesToInsert = min(count, linesBelow);

    // Number of lines to move up.
    final linesToMove = linesBelow - linesToInsert;

    // Rows from the cursor down move DOWN by the inserted count, so the region
    // that moves starts at the CURSOR, not at the top margin.
    if (isAltBuffer) {
      _reportAltScreenScroll(
        regionTop: _cursorY,
        regionBottom: _marginBottom,
        count: -linesToInsert,
      );
    }

    for (var i = 0; i < linesToMove; i++) {
      final index = absoluteMarginBottom - i;
      lines[index] = lines.swap(index - linesToInsert, _newEmptyLine());
    }

    for (var i = linesToMove; i < linesToInsert; i++) {
      lines[absoluteCursorY + i] = _newEmptyLine();
    }
  }

  /// Remove [count] lines starting at the current cursor position. Lines below
  /// the removed lines are shifted up. This only affects the scrollable region.
  /// Lines outside the scrollable region are not affected.
  void deleteLines(int count) {
    if (!isInVerticalMargin) {
      return;
    }

    setCursorX(0);

    count = min(count, absoluteMarginBottom - absoluteCursorY + 1);

    // Rows from the cursor down move UP by the deleted count, so the region
    // that moves starts at the CURSOR, not at the top margin.
    if (isAltBuffer) {
      _reportAltScreenScroll(
        regionTop: _cursorY,
        regionBottom: _marginBottom,
        count: count,
      );
    }

    final linesToMove = absoluteMarginBottom - absoluteCursorY + 1 - count;

    for (var i = 0; i < linesToMove; i++) {
      final index = absoluteCursorY + i;
      lines[index] = lines[index + count];
    }

    for (var i = 0; i < count; i++) {
      lines[absoluteMarginBottom - i] = _newEmptyLine();
    }
  }

  void resize(int oldWidth, int oldHeight, int newWidth, int newHeight) {
    if (isAltBuffer) {
      _resizeAltScreen(
        oldWidth: oldWidth,
        newWidth: newWidth,
        newHeight: newHeight,
      );

      return;
    }

    // 1. Adjust the height.
    final oldCursorY = _cursorY;

    if (newHeight > oldHeight) {
      // Grow larger
      for (var i = 0; i < newHeight - oldHeight; i++) {
        if (newHeight > lines.length) {
          lines.push(_newEmptyLine(newWidth));
        } else {
          _cursorY++;
        }
      }
    } else {
      // Shrink smaller
      for (var i = 0; i < oldHeight - newHeight; i++) {
        if (_cursorY > newHeight - 1) {
          _cursorY--;
        } else {
          lines.pop();
        }
      }
    }

    // Ensure cursor is within the screen.
    _cursorX = _cursorX.clamp(0, newWidth - 1);
    _cursorY = _cursorY.clamp(0, newHeight - 1);

    // The rows moved by as many as the cursor did. The saved cursor goes with
    // its row, or a full-screen program that ends after the resize hands back a
    // row that now holds other text, or none.
    _savedCursorY += _cursorY - oldCursorY;
    _savedCursorY = _savedCursorY.clamp(0, newHeight - 1);

    // 2. Adjust the width.
    _resizeWidth(
      oldWidth: oldWidth,
      newWidth: newWidth,
      newHeight: newHeight,
    );
  }

  /// Rewraps every line to [newWidth] when reflow is enabled, else resizes each
  /// line in place, and leaves at least [newHeight] lines.
  void _resizeWidth({
    required int oldWidth,
    required int newWidth,
    required int newHeight,
  }) {
    if (newWidth == oldWidth) {
      return;
    }

    if (terminal.reflowEnabled) {
      final reflowResult = reflow(lines, oldWidth, newWidth);

      while (reflowResult.length < newHeight) {
        reflowResult.add(_newEmptyLine(newWidth));
      }

      lines.replaceWith(reflowResult);
    } else {
      for (var row = 0; row < lines.length; row++) {
        lines[row].resize(newWidth);
      }
    }
  }

  /// Resizes the alternate screen: its rows in use are rewrapped, the ones the
  /// new size no longer fits are dropped from its top up to the first row an
  /// anchor keeps ([CellAnchor.keepsLine]), and the lines kept above the screen
  /// stay where they are.
  ///
  /// A full-screen program repaints after a resize, so the dropped rows are an
  /// old copy of its screen, not output. Moved above the screen, as the main
  /// screen moves its rows, they would stack a stale frame there on every
  /// resize. A selection is the exception: deleting its rows would delete it
  /// while the user still holds it, so they stay, above the screen when they no
  /// longer fit.
  void _resizeAltScreen({
    required int oldWidth,
    required int newWidth,
    required int newHeight,
  }) {
    // The screen's first row and the cursor are anchored so they can be found
    // again once the rewrap has moved them. The cursor's anchor takes the raw
    // column, which is one past the last one while a wrap is pending.
    final screenTopAnchor = createAnchor(0, scrollBack);
    final cursorAnchor = createAnchor(_cursorX, absoluteCursorY);

    // Kept lines are output, and cutting them at a narrower width would lose
    // text a copy needs, so the alternate screen rewraps like the main one.
    _resizeWidth(
      oldWidth: oldWidth,
      newWidth: newWidth,
      newHeight: newHeight,
    );

    // A rewrap that outgrows [maxLines] drops lines from the top; the screen
    // then starts at the first line left.
    var firstScreenRow = 0;

    if (screenTopAnchor.attached) {
      firstScreenRow = screenTopAnchor.y;

      // The screen's first row continued a kept line, and the rewrap joined it
      // onto a row that starts with kept output. That row stays kept, so the
      // screen starts below it.
      if (screenTopAnchor.x > 0) {
        firstScreenRow++;
      }
    }

    final cursorRow = cursorAnchor.attached ? cursorAnchor.y : 0;
    final cursorColumn = cursorAnchor.x;

    screenTopAnchor.dispose();
    cursorAnchor.dispose();

    // The rows in use run down to the cursor or to the last row with content,
    // whichever is lower. The blank rows below them are room, so a rewrap fills
    // them before it drops a row a program drew.
    var usedRowsEnd = max(cursorRow + 1, firstScreenRow);

    for (var row = lines.length - 1; row >= usedRowsEnd; row--) {
      if (lines[row].getTrimmedLength(newWidth) > 0) {
        usedRowsEnd = row + 1;
        break;
      }
    }

    final usedRowCount = usedRowsEnd - firstScreenRow;
    final overflowRowCount = usedRowCount - newHeight;
    var droppedRowCount = 0;

    while (droppedRowCount < overflowRowCount) {
      final line = lines[firstScreenRow + droppedRowCount];

      if (line.isKeptByAnchor) {
        break;
      }

      droppedRowCount++;
    }

    if (droppedRowCount > 0) {
      lines.remove(firstScreenRow, droppedRowCount);

      // The row now first on the screen may continue a line whose start was
      // dropped. Joined to the kept line above it, it would copy as part of a
      // line it never belonged to.
      lines[firstScreenRow].isWrapped = false;
    }

    // The rows a drop stopped short of keeping push the screen down: they stay
    // above it, and the screen is the last rows in use.
    final keptRowCount = usedRowCount - droppedRowCount;
    final int keptAboveRowCount = max(0, keptRowCount - newHeight);
    final screenTop = firstScreenRow + keptAboveRowCount;

    // Past the rows in use, every row is blank: the extra ones go, and the
    // missing ones are added at the bottom.
    final screenEnd = screenTop + newHeight;
    final missingRowCount = screenEnd - lines.length;

    if (missingRowCount < 0) {
      lines.remove(screenEnd, -missingRowCount);
    }

    for (var added = 0; added < missingRowCount; added++) {
      lines.push(_newEmptyLine(newWidth));
    }

    final screenCursorRow = cursorRow - droppedRowCount - screenTop;

    _cursorX = cursorColumn.clamp(0, newWidth - 1);
    _cursorY = screenCursorRow.clamp(0, newHeight - 1);
  }

  /// Create a new [CellAnchor] at the specified [x] and [y] coordinates.
  CellAnchor createAnchor(int x, int y) {
    return lines[y].createAnchor(x);
  }

  /// Create a new [CellAnchor] at the specified [x] and [y] coordinates.
  CellAnchor createAnchorFromOffset(CellOffset offset) {
    return lines[offset.y].createAnchor(offset.x);
  }

  CellAnchor createAnchorFromCursor() {
    return createAnchor(cursorX, absoluteCursorY);
  }

  /// Create a new empty [BufferLine] with the current [viewWidth] if [width]
  /// is not specified.
  BufferLine _newEmptyLine([int? width]) {
    final line = BufferLine(width ?? viewWidth);
    return line;
  }

  /// Adds a blank line at [index], reusing the line that addition evicts once
  /// the scrollback is full.
  ///
  /// This is the line-feed path, so it runs once per line of program output.
  /// A full scrollback drops one line for every line it keeps, so allocating a
  /// [BufferLine] here means allocating its [Uint32List] for every line of
  /// output and immediately discarding the one that scrolls off. Reuse is
  /// possible only when the new line goes at the END, which is where a line
  /// feed puts it: the evicted line is then the one already sitting in the
  /// slot being written, so it costs nothing to find.
  void _addBlankLine(int index) {
    if (!lines.isFull || index != lines.length) {
      lines.insert(index, _newEmptyLine());
      return;
    }

    final evicted = lines[0];
    evicted.reset(viewWidth);

    lines.insert(index, evicted);
  }

  static final defaultWordSeparators = <int>{
    0,
    r' '.codeUnitAt(0),
    r'.'.codeUnitAt(0),
    r':'.codeUnitAt(0),
    r'-'.codeUnitAt(0),
    r'\'.codeUnitAt(0),
    r'"'.codeUnitAt(0),
    r'*'.codeUnitAt(0),
    r'+'.codeUnitAt(0),
    r'/'.codeUnitAt(0),
    r'\'.codeUnitAt(0),
  };

  /// The word containing [position], or null when there is none.
  ///
  /// A word FOLLOWS a soft-wrapped line across rows: a row whose
  /// [BufferLine.isWrapped] is set continues the row above it — the terminal
  /// broke the line, not the program — so the scan crosses that edge in both
  /// directions, exactly as [getText] joins it. A row the program ended
  /// itself (no wrap flag) still stops the word: that break is real output.
  BufferRangeLine? getWordBoundary(CellOffset position) {
    var separators = wordSeparators ?? defaultWordSeparators;
    if (position.y >= lines.length) {
      return null;
    }

    var startLineIndex = position.y;
    var start = position.x;

    do {
      if (start == 0) {
        if (startLineIndex > 0 && lines[startLineIndex].isWrapped) {
          startLineIndex--;
          start = viewWidth;
          continue;
        }
        break;
      }
      final char = lines[startLineIndex].getCodePoint(start - 1);
      if (separators.contains(char)) {
        break;
      }
      start--;
    } while (true);

    var endLineIndex = position.y;
    var end = position.x;

    do {
      if (end >= viewWidth) {
        final nextLineIndex = endLineIndex + 1;
        if (nextLineIndex < lines.length && lines[nextLineIndex].isWrapped) {
          endLineIndex = nextLineIndex;
          end = 0;
          continue;
        }
        break;
      }
      final char = lines[endLineIndex].getCodePoint(end);
      if (separators.contains(char)) {
        break;
      }
      end++;
    } while (true);

    if (startLineIndex == endLineIndex && start == end) {
      return null;
    }

    final wordRange = BufferRangeLine(
      CellOffset(start, startLineIndex),
      CellOffset(end, endLineIndex),
    );

    return wordRange;
  }

  /// The whole LOGICAL line containing [position] — the visual row plus every
  /// soft-wrapped row chained to it with [BufferLine.isWrapped], in both
  /// directions. However narrow the view, this is the line the program
  /// actually wrote; a row the program ended itself is its own line.
  BufferRangeLine? getLineBoundary(CellOffset position) {
    if (position.y >= lines.length) {
      return null;
    }

    var startLineIndex = position.y;

    while (startLineIndex > 0 && lines[startLineIndex].isWrapped) {
      startLineIndex--;
    }

    var endLineIndex = position.y;

    while (endLineIndex + 1 < lines.length &&
        lines[endLineIndex + 1].isWrapped) {
      endLineIndex++;
    }

    final lineRange = BufferRangeLine(
      CellOffset(0, startLineIndex),
      CellOffset(viewWidth, endLineIndex),
    );

    return lineRange;
  }

  /// Get the plain text content of the buffer including the scrollback.
  /// Accepts an optional [range] to get a specific part of the buffer.
  String getText([BufferRange? range]) {
    range ??= BufferRangeLine(
      CellOffset(0, 0),
      CellOffset(viewWidth - 1, height - 1),
    );

    range = range.normalized;

    final builder = StringBuffer();

    for (var segment in range.toSegments()) {
      if (segment.line < 0 || segment.line >= height) {
        continue;
      }
      final line = lines[segment.line];
      if (!(segment.line == range.begin.y ||
          segment.line == 0 ||
          line.isWrapped)) {
        builder.write("\n");
      }
      builder.write(line.getText(segment.start, segment.end));
    }

    return builder.toString();
  }

  /// Returns a debug representation of the buffer.
  @override
  String toString() {
    final builder = StringBuffer();
    final lineNumberLength = lines.length.toString().length;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];

      builder.write('${i.toString().padLeft(lineNumberLength)}: |${lines[i]}|');

      if (line.isWrapped) {
        builder.write(' (⏎)');
      }

      builder.write('\n');
    }

    return builder.toString();
  }
}

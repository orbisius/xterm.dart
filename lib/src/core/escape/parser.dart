import 'package:xterm/src/core/color.dart';
import 'package:xterm/src/core/mouse/mode.dart';
import 'package:xterm/src/core/escape/handler.dart';
import 'package:xterm/src/utils/ascii.dart';
import 'package:xterm/src/utils/byte_consumer.dart';
import 'package:xterm/src/utils/char_code.dart';
import 'package:xterm/src/utils/lookup_table.dart';

/// [EscapeParser] translates control characters and escape sequences into
/// function calls that the terminal can handle.
///
/// Design goals:
///  * Zero object allocation during processing.
///  * Same input will always produce same output, however it is split into
///    writes. The only state kept between writes is a sequence still unfinished.
class EscapeParser {
  final EscapeHandler handler;

  EscapeParser(this.handler);

  final _queue = ByteConsumer();

  /// Start of sequence or character being processed. Useful for debugging.
  var tokenBegin = 0;

  /// End of sequence or character being processed. Useful for debugging.
  int get tokenEnd => _queue.totalConsumed;

  void write(String chunk) {
    _queue.unrefConsumedBlocks();
    _queue.add(chunk);
    _process();
  }

  /// The characters a run may contain: printable 7-bit ASCII. Every one is a
  /// single cell, none is an escape or a control code, and none is touched by a
  /// charset — which is what makes a whole run writable in one go.
  static const _plainRunFirstChar = 0x20;

  static const _plainRunLastChar = 0x7e;

  void _process() {
    while (_queue.isNotEmpty) {
      if (_isReadingOsc) {
        _readOsc();
        continue;
      }

      if (_isSkippingCsi) {
        _skipCsi();
        continue;
      }

      tokenBegin = _queue.totalConsumed;

      if (_processPlainRun() > 0) {
        continue;
      }

      final char = _queue.consume();

      if (char == Ascii.ESC) {
        final processed = _processEscape();
        if (!processed) {
          final pendingLength = tokenEnd - tokenBegin;

          // Only a CSI can get this long: an OSC is never read again, and every
          // other sequence is a few characters.
          if (pendingLength > _maxPendingCsiLength) {
            _isSkippingCsi = true;
            return;
          }

          _queue.rollback(pendingLength);
          return;
        }
      } else {
        _processChar(char);
      }
    }
  }

  /// Hands the handler the run of plain characters at the head of the queue.
  ///
  /// Returns how many it took. Zero means there is no run to take, or the
  /// handler declined it, and the caller must fall back to consuming one
  /// character at a time — which is also what keeps this from looping: a
  /// declined run always ends up on the per-character path.
  int _processPlainRun() {
    final block = _queue.pendingBlock;
    final start = _queue.pendingOffset;

    var end = start;

    while (end < block.length) {
      final char = block[end];

      if (char < _plainRunFirstChar || char > _plainRunLastChar) {
        break;
      }

      end++;
    }

    if (end == start) {
      return 0;
    }

    final written = handler.writeChars(block, start, end);

    if (written <= 0) {
      return 0;
    }

    _queue.skip(written);

    return written;
  }

  void _processChar(int char) {
    if (char > _sbcHandlers.maxIndex) {
      handler.writeChar(char);
      return;
    }

    final sbcHandler = _sbcHandlers[char];
    if (sbcHandler == null) {
      handler.unkownEscape(char);
      return;
    }

    sbcHandler();
  }

  /// Processes a sequence of characters that starts with an escape character.
  /// Returns [true] if the sequence was processed, [false] if it was not.
  bool _processEscape() {
    if (_queue.isEmpty) return false;

    final escapeChar = _queue.consume();
    final escapeHandler = _escHandlers[escapeChar];

    if (escapeHandler == null) {
      handler.unkownEscape(escapeChar);
      return true;
    }

    return escapeHandler();
  }

  /// The longest unfinished CSI that waits in the queue, to be read again from
  /// its start with the next write. No genuine one comes near it. Without a
  /// limit, each write makes the next one slower.
  static const _maxPendingCsiLength = 4096;

  /// True from the moment an unfinished CSI passed [_maxPendingCsiLength] until
  /// the character that ends it.
  var _isSkippingCsi = false;

  /// Drops the queue up to and including the character that ends the CSI being
  /// skipped.
  void _skipCsi() {
    while (_queue.isNotEmpty) {
      final char = _queue.consume();

      if (char >= Ascii.atSign && char <= Ascii.tilde) {
        _isSkippingCsi = false;
        return;
      }
    }
  }

  late final _sbcHandlers = FastLookupTable<_SbcHandler>({
    0x07: handler.bell,
    0x08: handler.backspaceReturn,
    0x09: handler.tab,
    0x0a: handler.lineFeed,
    0x0b: handler.lineFeed,
    0x0c: handler.lineFeed,
    0x0d: handler.carriageReturn,
    0x0e: handler.shiftOut,
    0x0f: handler.shiftIn,
  });

  late final _escHandlers = FastLookupTable<_EscHandler>({
    '['.charCode: _escHandleCSI,
    ']'.charCode: _escHandleOSC,
    '7'.charCode: _escHandleSaveCursor,
    '8'.charCode: _escHandleRestoreCursor,
    'D'.charCode: _escHandleIndex,
    'E'.charCode: _escHandleNextLine,
    'H'.charCode: _escHandleTabSet,
    'M'.charCode: _escHandleReverseIndex,
    // 'P'.charCode: _unsupportedHandler, // Sixel
    // 'c'.charCode: _unsupportedHandler,
    // '#'.charCode: _unsupportedHandler,
    '('.charCode: _escHandleDesignateCharset0, //  SCS - G0
    ')'.charCode: _escHandleDesignateCharset1, //  SCS - G1
    // '*'.charCode: _voidHandler(1), // TODO: G2 (vt220)
    // '+'.charCode: _voidHandler(1), // TODO: G3 (vt220)
    '>'.charCode: _escHandleResetAppKeypadMode, // TODO: Normal Keypad
    '='.charCode: _escHandleSetAppKeypadMode, // TODO: Application Keypad
  });

  /// `ESC 7` Save Cursor (DECSC)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_a7/
  bool _escHandleSaveCursor() {
    handler.saveCursor();
    return true;
  }

  /// `ESC 8` Restore Cursor (DECRC)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_a8/
  bool _escHandleRestoreCursor() {
    handler.restoreCursor();
    return true;
  }

  /// `ESC D` Index (IND)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_cd/
  bool _escHandleIndex() {
    handler.index();
    return true;
  }

  /// `ESC E` Next Line (NEL)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_ce/
  bool _escHandleNextLine() {
    handler.nextLine();
    return true;
  }

  /// `ESC H` Horizontal Tab Set (HTS)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_ch/
  bool _escHandleTabSet() {
    handler.setTapStop();
    return true;
  }

  /// `ESC M` Reverse Index (RI)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_cm/
  bool _escHandleReverseIndex() {
    handler.reverseIndex();
    return true;
  }

  bool _escHandleDesignateCharset0() {
    if (_queue.isEmpty) return false;
    int name = _queue.consume();
    handler.designateCharset(0, name);
    return true;
  }

  bool _escHandleDesignateCharset1() {
    if (_queue.isEmpty) return false;
    int name = _queue.consume();
    handler.designateCharset(1, name);
    return true;
  }

  /// `ESC >` Reset Application Keypad Mode (DECKPNM)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_x3c_greater_than/
  bool _escHandleSetAppKeypadMode() {
    handler.setAppKeypadMode(true);
    return true;
  }

  /// `ESC =` Set Application Keypad Mode (DECKPAM)
  ///
  /// https://terminalguide.namepad.de/seq/a_esc_x3d_equals/
  bool _escHandleResetAppKeypadMode() {
    handler.setAppKeypadMode(false);
    return true;
  }

  bool _escHandleCSI() {
    final consumed = _consumeCsi();
    if (!consumed) return false;

    final csiHandler = _csiHandlers[_csi.finalByte];

    if (csiHandler == null) {
      handler.unknownCSI(_csi.finalByte);
    } else {
      csiHandler();
    }

    return true;
  }

  /// The last parsed [_Csi]. This is a mutable singletion by design to reduce
  /// object allocations.
  final _csi = _Csi(finalByte: 0, params: [], subParams: []);

  /// The largest value a CSI parameter can hold. Digits past it stop growing
  /// the parameter, so reading one can never overflow, and every count a
  /// program can send — REP's repeats, a line or character mover's distance —
  /// stays bounded. Far above any real screen size, so no genuine sequence
  /// reaches it.
  static const _maxCsiParamValue = 65535;

  /// Parse a CSI from the head of the queue. Return false if the CSI isn't
  /// complete. After a CSI is successfully parsed, [_csi] is updated.
  bool _consumeCsi() {
    if (_queue.isEmpty) {
      return false;
    }

    _csi.params.clear();
    _csi.subParams.clear();

    // test whether the csi is a `CSI ? Ps ...` or `CSI Ps ...`
    final prefix = _queue.peek();
    if (prefix >= Ascii.colon && prefix <= Ascii.questionMark) {
      _csi.prefix = prefix;
      _queue.consume();
    } else {
      _csi.prefix = null;
    }

    var param = 0;
    var hasParam = false;

    // The sub-parameters of the parameter being read, and whether the digits
    // arriving now belong to one. Both reset at every `;`.
    var subValues = <int>[];
    var readingSubParam = false;

    while (true) {
      // The sequence isn't completed, just ignore it.
      if (_queue.isEmpty) {
        return false;
      }

      final char = _queue.consume();

      if (char == Ascii.semicolon) {
        if (hasParam) {
          _csi.params.add(param);
          _csi.subParams.add(subValues);
          subValues = <int>[];
        }
        param = 0;
        readingSubParam = false;
        continue;
      }

      // ECMA-48 / ITU-T T.416 sub-parameter separator. Without this branch a
      // colon matches none of the cases here and is simply skipped, so the
      // digits after it are appended to the parameter BEFORE it — `4:0`
      // ("underline off") is read as SGR 40 and the underline is never cleared.
      if (char == Ascii.colon) {
        hasParam = true;
        readingSubParam = true;

        // An omitted sub-value is zero, which is what the colour form
        // `38:2::255:0:0` relies on to hold the colour-space slot.
        subValues.add(0);
        continue;
      }

      if (char >= Ascii.num0 && char <= Ascii.num9) {
        hasParam = true;

        final digit = char - Ascii.num0;

        if (readingSubParam) {
          final last = subValues.length - 1;
          subValues[last] = subValues[last] * 10 + digit;
          continue;
        }

        param *= 10;
        param += digit;

        if (param > _maxCsiParamValue) {
          param = _maxCsiParamValue;
        }

        continue;
      }

      if (char > Ascii.NULL && char < Ascii.num0) {
        // intermediates.add(char);
        continue;
      }

      if (char >= Ascii.atSign && char <= Ascii.tilde) {
        if (hasParam) {
          _csi.params.add(param);
          _csi.subParams.add(subValues);
        }

        _csi.finalByte = char;
        return true;
      }
    }
  }

  /// The first sub-parameter of the parameter at [index], or null when that
  /// parameter was written without a colon.
  int? _firstSubParam(int index) {
    if (index >= _csi.subParams.length) {
      return null;
    }

    final subValues = _csi.subParams[index];

    if (subValues.isEmpty) {
      return null;
    }

    return subValues.first;
  }

  late final _csiHandlers = FastLookupTable<_CsiHandler>({
    // 'a'.codeUnitAt(0): _csiHandleCursorHorizontalRelative,
    'b'.codeUnitAt(0): _csiHandleRepeatPreviousCharacter,
    'c'.codeUnitAt(0): _csiHandleSendDeviceAttributes,
    'd'.codeUnitAt(0): _csiHandleLinePositionAbsolute,
    'f'.codeUnitAt(0): _csiHandleCursorPosition,
    'g'.codeUnitAt(0): _csiHandelClearTabStop,
    'h'.codeUnitAt(0): _csiHandleMode,
    'l'.codeUnitAt(0): _csiHandleMode,
    'm'.codeUnitAt(0): _csiHandleSgr,
    'n'.codeUnitAt(0): _csiHandleDeviceStatusReport,
    'r'.codeUnitAt(0): _csiHandleSetMargins,
    't'.codeUnitAt(0): _csiWindowManipulation,
    'A'.codeUnitAt(0): _csiHandleCursorUp,
    'B'.codeUnitAt(0): _csiHandleCursorDown,
    'C'.codeUnitAt(0): _csiHandleCursorForward,
    'D'.codeUnitAt(0): _csiHandleCursorBackward,
    'E'.codeUnitAt(0): _csiHandleCursorNextLine,
    'F'.codeUnitAt(0): _csiHandleCursorPrecedingLine,
    'G'.codeUnitAt(0): _csiHandleCursorHorizontalAbsolute,
    'H'.codeUnitAt(0): _csiHandleCursorPosition,
    'J'.codeUnitAt(0): _csiHandleEraseDisplay,
    'K'.codeUnitAt(0): _csiHandleEraseLine,
    'L'.codeUnitAt(0): _csiHandleInsertLines,
    'M'.codeUnitAt(0): _csiHandleDeleteLines,
    'P'.codeUnitAt(0): _csiHandleDelete,
    'S'.codeUnitAt(0): _csiHandleScrollUp,
    'T'.codeUnitAt(0): _csiHandleScrollDown,
    'X'.codeUnitAt(0): _csiHandleEraseCharacters,
    '@'.codeUnitAt(0): _csiHandleInsertBlankCharacters,
  });

  /// The first CSI parameter read as a count. A missing parameter and 0 both
  /// mean 1: count sequences default to one, and a program sends 0 to ask for
  /// that default, never for none.
  int _readCount() {
    var count = 1;

    if (_csi.params.isNotEmpty && _csi.params[0] != 0) {
      count = _csi.params[0];
    }

    return count;
  }

  /// `ESC [ Ps a` Cursor Horizontal Position Relative (HPR)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sa/
  // void _csiHandleCursorHorizontalRelative() {
  //   if (_csi.params.isEmpty) {
  //     handler.cursorHorizontal(1);
  //   } else {
  //     handler.cursorHorizontal(_csi.params[0]);
  //   }
  // }

  /// `ESC [ Ps b` Repeat Previous Character (REP)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sb/
  void _csiHandleRepeatPreviousCharacter() {
    final amount = _readCount();
    handler.repeatPreviousCharacter(amount);
  }

  /// `ESC [ Ps c` Device Attributes (DA)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sc/
  void _csiHandleSendDeviceAttributes() {
    switch (_csi.prefix) {
      case Ascii.greaterThan:
        return handler.sendSecondaryDeviceAttributes();
      case Ascii.equal:
        return handler.sendTertiaryDeviceAttributes();
      default:
        handler.sendPrimaryDeviceAttributes();
    }
  }

  /// `ESC [ Ps d` Cursor Vertical Position Absolute (VPA)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sd/
  void _csiHandleLinePositionAbsolute() {
    var y = 1;

    if (_csi.params.isNotEmpty) {
      y = _csi.params[0];
    }

    handler.setCursorY(y - 1);
  }

  /// `ESC [ Ps ; Ps f` Alias: Set Cursor Position
  ///
  /// https://terminalguide.namepad.de/seq/csi_sf/
  void _csiHandleCursorPosition() {
    var row = 1;
    var col = 1;

    if (_csi.params.length == 2) {
      row = _csi.params[0];
      col = _csi.params[1];
    }

    handler.setCursor(col - 1, row - 1);
  }

  /// `ESC [ Ps g` Tab Clear (TBC)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sg/
  void _csiHandelClearTabStop() {
    var cmd = 0;

    if (_csi.params.length == 1) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.clearTabStopUnderCursor();
      default:
        return handler.clearAllTabStops();
    }
  }

  /// - `ESC [ [ Pm ] h Set Mode (SM)` https://terminalguide.namepad.de/seq/csi_sm/
  /// - `ESC [ ? [ Pm ] h` Set Mode (?) (SM) https://terminalguide.namepad.de/seq/csi_sh__p/
  /// - `ESC [ [ Pm ] l` Reset Mode (RM) https://terminalguide.namepad.de/seq/csi_rm/
  /// - `ESC [ ? [ Pm ] l` Reset Mode (?) (RM) https://terminalguide.namepad.de/seq/csi_sl__p/
  void _csiHandleMode() {
    final isEnabled = _csi.finalByte == Ascii.h;

    final isDecModes = _csi.prefix == Ascii.questionMark;

    if (isDecModes) {
      for (var mode in _csi.params) {
        _setDecMode(mode, isEnabled);
      }
    } else {
      for (var mode in _csi.params) {
        _setMode(mode, isEnabled);
      }
    }
  }

  /// `ESC [ [ Ps ] m` Select Graphic Rendition (SGR)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sm/
  void _csiHandleSgr() {
    // A PREFIXED `m` is a different command wearing SGR's final byte —
    // `CSI > Pp ; Pv m` is XTMODKEYS (xterm keyboard configuration) and
    // `CSI ? ... m` is private. Reading their parameters as styling latches
    // attributes: an application resetting modifyOtherKeys on exit with
    // `CSI > 4 m` underlines everything drawn after it.
    if (_csi.prefix != null) {
      return;
    }

    final params = _csi.params;

    if (params.isEmpty) {
      return handler.resetCursorStyle();
    }

    // This is a workaround for a bug in the analyzer.
    // ignore: dead_code
    for (var i = 0; i < _csi.params.length; i++) {
      final param = params[i];
      switch (param) {
        case 0:
          handler.resetCursorStyle();
          continue;
        case 1:
          handler.setCursorBold();
          continue;
        case 2:
          handler.setCursorFaint();
          continue;
        case 3:
          handler.setCursorItalic();
          continue;
        case 4:
          // `4` alone underlines. A sub-parameter selects a STYLE — `4:1`
          // single, `4:2` double, `4:3` curly, `4:4` dotted, `4:5` dashed — and
          // `4:0` ends underlining, the same as SGR 24.
          //
          // Only the underline FLAG is modelled here, so every style sets it;
          // what matters is that `4:0` CLEARS it. A program that turns
          // underlining off the modern way would otherwise leave every line
          // drawn afterwards underlined, with no way back short of a full reset.
          if (_firstSubParam(i) == 0) {
            handler.unsetCursorUnderline();
            continue;
          }

          handler.setCursorUnderline();
          continue;
        case 5:
          handler.setCursorBlink();
          continue;
        case 7:
          handler.setCursorInverse();
          continue;
        case 8:
          handler.setCursorInvisible();
          continue;
        case 9:
          handler.setCursorStrikethrough();
          continue;

        case 21:
          handler.unsetCursorBold();
          continue;
        // ECMA-48: "normal colour or normal intensity (neither bold nor
        // faint)" — 22 ends BOTH, and is how a program actually leaves bold.
        // Clearing only faint here strands the terminal in bold forever, since
        // the 21 above means doubly-underlined on modern terminals and few
        // programs emit it. Every subsequent line then renders bold until a
        // full SGR 0 reset happens to arrive.
        case 22:
          handler.unsetCursorBold();
          handler.unsetCursorFaint();
          continue;
        case 23:
          handler.unsetCursorItalic();
          continue;
        case 24:
          handler.unsetCursorUnderline();
          continue;
        case 25:
          handler.unsetCursorBlink();
          continue;
        case 27:
          handler.unsetCursorInverse();
          continue;
        case 28:
          handler.unsetCursorInvisible();
          continue;
        case 29:
          handler.unsetCursorStrikethrough();
          continue;

        case 30:
          handler.setForegroundColor16(NamedColor.black);
          continue;
        case 31:
          handler.setForegroundColor16(NamedColor.red);
          continue;
        case 32:
          handler.setForegroundColor16(NamedColor.green);
          continue;
        case 33:
          handler.setForegroundColor16(NamedColor.yellow);
          continue;
        case 34:
          handler.setForegroundColor16(NamedColor.blue);
          continue;
        case 35:
          handler.setForegroundColor16(NamedColor.magenta);
          continue;
        case 36:
          handler.setForegroundColor16(NamedColor.cyan);
          continue;
        case 37:
          handler.setForegroundColor16(NamedColor.white);
          continue;
        case 38:
          i = _applyExtendedColor(index: i, foreground: true);
          continue;
        case 39:
          handler.resetForeground();
          continue;

        case 40:
          handler.setBackgroundColor16(NamedColor.black);
          continue;
        case 41:
          handler.setBackgroundColor16(NamedColor.red);
          continue;
        case 42:
          handler.setBackgroundColor16(NamedColor.green);
          continue;
        case 43:
          handler.setBackgroundColor16(NamedColor.yellow);
          continue;
        case 44:
          handler.setBackgroundColor16(NamedColor.blue);
          continue;
        case 45:
          handler.setBackgroundColor16(NamedColor.magenta);
          continue;
        case 46:
          handler.setBackgroundColor16(NamedColor.cyan);
          continue;
        case 47:
          handler.setBackgroundColor16(NamedColor.white);
          continue;
        case 48:
          i = _applyExtendedColor(index: i, foreground: false);
          continue;
        case 49:
          handler.resetBackground();
          continue;

        case 90:
          handler.setForegroundColor16(NamedColor.brightBlack);
          continue;
        case 91:
          handler.setForegroundColor16(NamedColor.brightRed);
          continue;
        case 92:
          handler.setForegroundColor16(NamedColor.brightGreen);
          continue;
        case 93:
          handler.setForegroundColor16(NamedColor.brightYellow);
          continue;
        case 94:
          handler.setForegroundColor16(NamedColor.brightBlue);
          continue;
        case 95:
          handler.setForegroundColor16(NamedColor.brightMagenta);
          continue;
        case 96:
          handler.setForegroundColor16(NamedColor.brightCyan);
          continue;
        case 97:
          handler.setForegroundColor16(NamedColor.brightWhite);
          continue;

        case 100:
          handler.setBackgroundColor16(NamedColor.brightBlack);
          continue;
        case 101:
          handler.setBackgroundColor16(NamedColor.brightRed);
          continue;
        case 102:
          handler.setBackgroundColor16(NamedColor.brightGreen);
          continue;
        case 103:
          handler.setBackgroundColor16(NamedColor.brightYellow);
          continue;
        case 104:
          handler.setBackgroundColor16(NamedColor.brightBlue);
          continue;
        case 105:
          handler.setBackgroundColor16(NamedColor.brightMagenta);
          continue;
        case 106:
          handler.setBackgroundColor16(NamedColor.brightCyan);
          continue;
        case 107:
          handler.setBackgroundColor16(NamedColor.brightWhite);
          continue;

        default:
          handler.unsupportedStyle(param);
          continue;
      }
    }
  }

  /// Applies the extended-colour selector (SGR 38 / 48) that starts at [index],
  /// and returns the index of the LAST parameter it consumed so the caller's
  /// loop resumes after it.
  ///
  /// Both spellings are accepted. `38;5;196` spreads the parts across the
  /// parameters that FOLLOW, while `38:5:196` carries them as SUB-parameters of
  /// this one. A truncated sequence applies nothing rather than reading past the
  /// end of the list.
  int _applyExtendedColor({required int index, required bool foreground}) {
    final subValues = _csi.subParams[index];

    if (subValues.isNotEmpty) {
      _applyColorValues(values: subValues, foreground: foreground);
      return index;
    }

    final params = _csi.params;

    if (index + 1 >= params.length) {
      return index;
    }

    final mode = params[index + 1];

    if (mode == 2) {
      if (index + 4 >= params.length) {
        return index;
      }

      final values = [
        mode,
        params[index + 2],
        params[index + 3],
        params[index + 4],
      ];

      _applyColorValues(values: values, foreground: foreground);

      return index + 4;
    }

    if (mode == 5) {
      if (index + 2 >= params.length) {
        return index;
      }

      final values = [mode, params[index + 2]];

      _applyColorValues(values: values, foreground: foreground);

      return index + 2;
    }

    return index;
  }

  /// Applies one colour selector. [values] is `[mode, ...]` however it was
  /// written: `2, r, g, b` for direct colour or `5, index` for the 256-colour
  /// palette.
  ///
  /// The colon form may carry an extra colour-space id after the mode, which is
  /// normally EMPTY (`38:2::255:0:0`) and is ignored — its presence is what the
  /// component offset is taken from.
  void _applyColorValues({
    required List<int> values,
    required bool foreground,
  }) {
    if (values.isEmpty) {
      return;
    }

    final mode = values.first;

    if (mode == 2) {
      var offset = 1;

      if (values.length >= 5) {
        offset = 2;
      }

      if (values.length < offset + 3) {
        return;
      }

      final r = values[offset];
      final g = values[offset + 1];
      final b = values[offset + 2];

      if (foreground) {
        handler.setForegroundColorRgb(r, g, b);
        return;
      }

      handler.setBackgroundColorRgb(r, g, b);
      return;
    }

    if (mode == 5) {
      if (values.length < 2) {
        return;
      }

      final colorIndex = values[1];

      if (foreground) {
        handler.setForegroundColor256(colorIndex);
        return;
      }

      handler.setBackgroundColor256(colorIndex);
    }
  }

  /// `ESC [ Ps n` Device Status Report [Dispatch] (DSR)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sn/
  void _csiHandleDeviceStatusReport() {
    if (_csi.params.isEmpty) return;

    switch (_csi.params[0]) {
      case 5:
        return handler.sendOperatingStatus();
      case 6:
        return handler.sendCursorPosition();
    }
  }

  /// `ESC [ Ps ; Ps r` Set Top and Bottom Margins (DECSTBM)
  ///
  /// https://terminalguide.namepad.de/seq/csi_sr/
  void _csiHandleSetMargins() {
    var top = 1;
    int? bottom;

    if (_csi.params.length > 2) return;

    if (_csi.params.isNotEmpty) {
      top = _csi.params[0];

      if (_csi.params.length == 2) {
        bottom = _csi.params[1] - 1;
      }
    }

    handler.setMargins(top - 1, bottom);
  }

  /// `ESC [ Ps t` Window operations [DISPATCH]
  ///
  /// https://terminalguide.namepad.de/seq/csi_st/
  void _csiWindowManipulation() {
    // The sequence needs at least one parameter.
    if (_csi.params.isEmpty) {
      return;
    }
    // Most the commands in this group are either of the scope of this package,
    // or should be disabled for security risks.
    switch (_csi.params.first) {
      // Window handling is currently not in the scope of the package.
      case 1: // Restore Terminal Window (show window if minimized)
      case 2: // Minimize Terminal Window
      case 3: // Set Terminal Window Position
      case 4: // Set Terminal Window Size in Pixels
      case 5: // Raise Terminal Window
      case 6: // Lower Terminal Window
      case 7: // Refresh/Redraw Terminal Window
        return;
      case 8: // Set Terminal Window Size (in characters)
        // This CSI contains 2 more parameters: width and height.
        if (_csi.params.length != 3) {
          return;
        }
        final rows = _csi.params[1];
        final cols = _csi.params[2];
        handler.requestResize(cols, rows);
        return;
      // Window handling is currently no in the scope of the package.
      case 9: // Maximize Terminal Window
      case 10: // Alias: Maximize Terminal Window
      case 11: // Report Terminal Window State
      case 13: // Report Terminal Window Position
      case 14: // Report Terminal Window Size in Pixels
      case 15: // Report Screen Size in Pixels
      case 16: // Report Cell Size in Pixels
        return;
      case 18: // Report Terminal Size (in characters)
        handler.sendSize();
        return;
      // Screen handling is currently no in the scope of the package.
      case 19: // Report Screen Size (in characters)
      // Disabled as these can a security risk.
      case 20: // Get Icon Title
      case 21: // Get Terminal Title
      // Not implemented.
      case 22: // Push Terminal Title
      case 23: // Pop Terminal Title
        return;
      // Unknown CSI.
      default:
        return;
    }
  }

  /// `ESC [ Ps A` Cursor Up (CUU)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ca/
  void _csiHandleCursorUp() {
    final amount = _readCount();
    handler.moveCursorY(-amount);
  }

  /// `ESC [ Ps B` Cursor Down (CUD)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cb/
  void _csiHandleCursorDown() {
    final amount = _readCount();
    handler.moveCursorY(amount);
  }

  /// `ESC [ Ps C` Cursor Right (CUF)
  ///
  /// Cursor Right (CUF)
  void _csiHandleCursorForward() {
    final amount = _readCount();
    handler.moveCursorX(amount);
  }

  /// `ESC [ Ps D` Cursor Left (CUB)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cd/
  void _csiHandleCursorBackward() {
    final amount = _readCount();
    handler.moveCursorX(-amount);
  }

  /// `ESC [ Ps E` Cursor Next Line (CNL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ce/
  void _csiHandleCursorNextLine() {
    final amount = _readCount();
    handler.cursorNextLine(amount);
  }

  /// `ESC [ Ps F` Cursor Previous Line (CPL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cf/
  void _csiHandleCursorPrecedingLine() {
    final amount = _readCount();
    handler.cursorPrecedingLine(amount);
  }

  void _csiHandleCursorHorizontalAbsolute() {
    var x = 1;

    if (_csi.params.isNotEmpty) {
      x = _csi.params[0];
      if (x == 0) x = 1;
    }

    handler.setCursorX(x - 1);
  }

  /// ESC [ Ps J Erase Display [Dispatch] (ED)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cj/
  void _csiHandleEraseDisplay() {
    var cmd = 0;

    if (_csi.params.length == 1) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.eraseDisplayBelow();
      case 1:
        return handler.eraseDisplayAbove();
      case 2:
        return handler.eraseDisplay();
      case 3:
        return handler.eraseScrollbackOnly();
    }
  }

  /// `ESC [ Ps K` Erase Line [Dispatch] (EL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ck/
  void _csiHandleEraseLine() {
    var cmd = 0;

    if (_csi.params.length == 1) {
      cmd = _csi.params[0];
    }

    switch (cmd) {
      case 0:
        return handler.eraseLineRight();
      case 1:
        return handler.eraseLineLeft();
      case 2:
        return handler.eraseLine();
    }
  }

  /// `ESC [ Ps L` Insert Line (IL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cl/
  void _csiHandleInsertLines() {
    final amount = _readCount();
    handler.insertLines(amount);
  }

  /// ESC [ Ps M Delete Line (DL)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cm/
  void _csiHandleDeleteLines() {
    final amount = _readCount();
    handler.deleteLines(amount);
  }

  /// ESC [ Ps P Delete Character (DCH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cp/
  void _csiHandleDelete() {
    final amount = _readCount();
    handler.deleteChars(amount);
  }

  /// `ESC [ Ps S` Scroll Up (SU)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cs/
  void _csiHandleScrollUp() {
    final amount = _readCount();
    handler.scrollUp(amount);
  }

  /// `ESC [ Ps T `Scroll Down (SD)
  ///
  /// https://terminalguide.namepad.de/seq/csi_ct_1param/
  void _csiHandleScrollDown() {
    final amount = _readCount();
    handler.scrollDown(amount);
  }

  /// `ESC [ Ps X` Erase Character (ECH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_cx/
  void _csiHandleEraseCharacters() {
    final amount = _readCount();
    handler.eraseChars(amount);
  }

  /// `ESC [ Ps @` Insert Blanks (ICH)
  ///
  /// https://terminalguide.namepad.de/seq/csi_x40_at/
  ///
  /// Inserts amount spaces at current cursor position moving existing cell
  /// contents to the right. The contents of the amount right-most columns in
  /// the scroll region are lost. The cursor position is not changed.
  void _csiHandleInsertBlankCharacters() {
    final amount = _readCount();
    handler.insertBlankChars(amount);
  }

  void _setMode(int mode, bool enabled) {
    switch (mode) {
      case 4:
        return handler.setInsertMode(enabled);
      case 20:
        return handler.setLineFeedMode(enabled);
      default:
        return handler.setUnknownMode(mode, enabled);
    }
  }

  void _setDecMode(int mode, bool enabled) {
    switch (mode) {
      case 1:
        return handler.setCursorKeysMode(enabled);
      case 3:
        return handler.setColumnMode(enabled);
      case 5:
        return handler.setReverseDisplayMode(enabled);
      case 6:
        return handler.setOriginMode(enabled);
      case 7:
        return handler.setAutoWrapMode(enabled);
      case 9:
        return enabled
            ? handler.setMouseMode(MouseMode.clickOnly)
            : handler.setMouseMode(MouseMode.none);
      case 12:
      case 13:
        return handler.setCursorBlinkMode(enabled);
      case 25:
        return handler.setCursorVisibleMode(enabled);
      case 47:
        if (enabled) {
          return handler.useAltBuffer();
        } else {
          return handler.useMainBuffer();
        }
      case 66:
        return handler.setAppKeypadMode(enabled);
      case 1000:
      case 10061000:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScroll)
            : handler.setMouseMode(MouseMode.none);
      case 1001:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScroll)
            : handler.setMouseMode(MouseMode.none);
      case 1002:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScrollDrag)
            : handler.setMouseMode(MouseMode.none);
      case 1003:
        return enabled
            ? handler.setMouseMode(MouseMode.upDownScrollMove)
            : handler.setMouseMode(MouseMode.none);
      case 1004:
        return handler.setReportFocusMode(enabled);
      case 1005:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.utf)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1006:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.sgr)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1007:
        return handler.setAltBufferMouseScrollMode(enabled);
      case 1015:
        return enabled
            ? handler.setMouseReportMode(MouseReportMode.urxvt)
            : handler.setMouseReportMode(MouseReportMode.normal);
      case 1047:
        if (enabled) {
          handler.useAltBuffer();
        } else {
          handler.clearAltBuffer();
          handler.useMainBuffer();
        }
        return;
      case 1048:
        if (enabled) {
          return handler.saveCursor();
        } else {
          return handler.restoreCursor();
        }
      case 1049:
        if (enabled) {
          handler.saveCursor();
          handler.clearAltBuffer();
          handler.useAltBuffer();
        } else {
          handler.useMainBuffer();

          // 1049 is 1047 plus 1048, so the reset arm owes the restore its set
          // arm's saveCursor promised. It carries the text attributes and the
          // charset, not just the position: without it, a program that exits
          // with underline or bold still on leaves the shell drawing in it.
          // Restored AFTER the switch, so the position lands in the buffer it
          // was saved from.
          handler.restoreCursor();
        }
        return;
      case 2004:
        return handler.setBracketedPasteMode(enabled);
      default:
        return handler.setUnknownDecMode(mode, enabled);
    }
  }

  /// The longest OSC that is kept. A longer one is read to its end and dropped
  /// whole, so a program that never ends one cannot fill the memory. The largest
  /// in real use carry a clipboard's text.
  static const _maxOscLength = 1024 * 1024;

  /// True from the start of an OSC to its end, across writes: its text is taken
  /// from the queue as it arrives and never read again, since it can be long.
  var _isReadingOsc = false;

  /// True when the last character read was an ESC, which ends the OSC: the next
  /// character says how.
  var _isOscEscaped = false;

  /// How many characters of the current OSC were read.
  var _oscLength = 0;

  /// The finished parameters of the current OSC.
  final _osc = <String>[];

  /// The parameter being read.
  final _oscParam = StringBuffer();

  /// Starts an OSC. [_readOsc] takes it from here.
  bool _escHandleOSC() {
    _osc.clear();
    _oscParam.clear();
    _oscLength = 0;
    _isOscEscaped = false;
    _isReadingOsc = true;

    return true;
  }

  /// Reads the OSC on to its end, or to the end of the queue when it is not
  /// finished yet.
  void _readOsc() {
    while (_queue.isNotEmpty) {
      final char = _queue.consume();

      // OSC terminates with ST
      if (_isOscEscaped) {
        if (char == Ascii.backslash) {
          _osc.add(_oscParam.toString());
        }

        _endOsc();
        return;
      }

      if (char == Ascii.ESC) {
        _isOscEscaped = true;
        continue;
      }

      // OSC terminates with BEL
      if (char == Ascii.BEL) {
        _osc.add(_oscParam.toString());
        _endOsc();
        return;
      }

      if (_oscLength > _maxOscLength) {
        continue;
      }

      _oscLength++;

      if (_oscLength > _maxOscLength) {
        _osc.clear();
        _oscParam.clear();
        continue;
      }

      // Parse next parameter
      if (char == Ascii.semicolon) {
        _osc.add(_oscParam.toString());
        _oscParam.clear();
        continue;
      }

      _oscParam.writeCharCode(char);
    }
  }

  void _endOsc() {
    // Before the handler runs, which may write to this parser.
    _isReadingOsc = false;

    if (_oscLength <= _maxOscLength) {
      _handleOsc();
    }
  }

  void _handleOsc() {
    if (_osc.isEmpty) {
      return;
    }

    // Common OSCs
    if (_osc.length >= 2) {
      final ps = _osc[0];
      final pt = _osc[1];

      switch (ps) {
        case '0':
          handler.setTitle(pt);
          handler.setIconName(pt);
          return;
        case '1':
          handler.setIconName(pt);
          return;
        case '2':
          handler.setTitle(pt);
          return;
      }
    }

    // Private extensions
    handler.unknownOSC(_osc[0], _osc.sublist(1));
  }
}

class _Csi {
  _Csi({
    required this.params,
    required this.subParams,
    required this.finalByte,
    // required this.intermediates,
  });

  int? prefix;

  List<int> params;

  /// The sub-parameters of each entry in [params], parallel to it: `4:0` gives
  /// `params == [4]` and `subParams == [[0]]`.
  ///
  /// Empty for a parameter written without a colon, which is every parameter in
  /// the sequences most programs send.
  List<List<int>> subParams;

  int finalByte;
  // final List<int> intermediates;

  @override
  String toString() {
    return params.join(';') + String.fromCharCode(finalByte);
  }
}

/// Function that handles a sequence of characters that starts with an escape.
/// Returns [true] if the sequence was processed, [false] if it was not.
typedef _EscHandler = bool Function();

typedef _SbcHandler = void Function();

typedef _CsiHandler = void Function();

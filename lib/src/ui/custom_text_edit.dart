import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CustomTextEdit extends StatefulWidget {
  CustomTextEdit({
    super.key,
    required this.child,
    required this.onInsert,
    required this.onDelete,
    required this.onComposing,
    required this.onAction,
    required this.onKeyEvent,
    required this.focusNode,
    this.autofocus = false,
    this.readOnly = false,
    // this.initEditingState = TextEditingValue.empty,
    this.inputType = TextInputType.text,
    this.inputAction = TextInputAction.newline,
    this.keyboardAppearance = Brightness.light,
    this.deleteDetection = false,
  });

  final Widget child;

  final void Function(String) onInsert;

  final void Function() onDelete;

  final void Function(String?) onComposing;

  final void Function(TextInputAction) onAction;

  final KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent;

  final FocusNode focusNode;

  final bool autofocus;

  final bool readOnly;

  final TextInputType inputType;

  final TextInputAction inputAction;

  final Brightness keyboardAppearance;

  final bool deleteDetection;

  @override
  CustomTextEditState createState() => CustomTextEditState();
}

class CustomTextEditState extends State<CustomTextEdit> with TextInputClient, DeltaTextInputClient {
  TextInputConnection? _connection;

  @override
  void initState() {
    widget.focusNode.addListener(_onFocusChange);
    super.initState();

    // A node that already has the focus reports no change, so nothing else would
    // open the connection. After the frame, so a view this one replaces on the
    // same node has closed its own connection first.
    WidgetsBinding.instance.addPostFrameCallback(_openIfAlreadyFocused);
  }

  void _openIfAlreadyFocused(Duration timeStamp) {
    if (!mounted || !widget.focusNode.hasFocus || hasInputConnection) {
      return;
    }

    _openInputConnection();
  }

  @override
  void didUpdateWidget(CustomTextEdit oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.focusNode != oldWidget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      widget.focusNode.addListener(_onFocusChange);
    }

    if (!_shouldCreateInputConnection) {
      _closeInputConnectionIfNeeded();
    } else {
      if (oldWidget.readOnly && widget.focusNode.hasFocus) {
        _openInputConnection();
      }
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    _closeInputConnectionIfNeeded();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: _onKeyEvent,
      child: widget.child,
    );
  }

  bool get hasInputConnection => _connection != null && _connection!.attached;

  void requestKeyboard() {
    if (widget.focusNode.hasFocus) {
      _openInputConnection();
    } else {
      widget.focusNode.requestFocus();
    }
  }

  void closeKeyboard() {
    if (hasInputConnection) {
      _connection?.close();
    }
  }

  void setEditingState(TextEditingValue value) {
    _currentEditingState = value;
    _connection?.setEditingState(value);
  }

  void setEditableRect(Rect rect, Rect caretRect) {
    if (!hasInputConnection) {
      return;
    }

    _connection?.setEditableSizeAndTransform(
      rect.size,
      Matrix4.translationValues(0, 0, 0),
    );

    _connection?.setCaretRect(caretRect);
  }

  void _onFocusChange() {
    _openOrCloseInputConnectionIfNeeded();
  }

  KeyEventResult _onKeyEvent(FocusNode focusNode, KeyEvent event) {
    if (_currentEditingState.composing.isCollapsed) {
      return widget.onKeyEvent(focusNode, event);
    }

    return KeyEventResult.skipRemainingHandlers;
  }

  void _openOrCloseInputConnectionIfNeeded() {
    if (widget.focusNode.hasFocus && widget.focusNode.consumeKeyboardToken()) {
      _openInputConnection();
    } else if (!widget.focusNode.hasFocus) {
      _closeInputConnectionIfNeeded();
    }
  }

  bool get _shouldCreateInputConnection => kIsWeb || !widget.readOnly;

  /// On Linux one accented letter is reported several times with the field the
  /// same each time, which looks just like the letter typed again. What changed
  /// in the field tells the two apart, so there the changes are asked for.
  bool get _shouldTakeChanges {
    final shouldTake = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

    return shouldTake;
  }

  void _openInputConnection() {
    if (!_shouldCreateInputConnection) {
      return;
    }

    if (hasInputConnection) {
      _connection!.show();
    } else {
      final config = TextInputConfiguration(
        inputType: widget.inputType,
        inputAction: widget.inputAction,
        keyboardAppearance: widget.keyboardAppearance,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        enableDeltaModel: _shouldTakeChanges,
      );

      _connection = TextInput.attach(this, config);

      _connection!.show();

      // setEditableRect(Rect.zero, Rect.zero);

      _connection!.setEditingState(_initEditingState);
    }
  }

  void _closeInputConnectionIfNeeded() {
    if (_connection != null && _connection!.attached) {
      _connection!.close();
      _connection = null;
    }
  }

  TextEditingValue get _initEditingState => widget.deleteDetection
      ? const TextEditingValue(
          text: '  ',
          selection: TextSelection.collapsed(offset: 2),
        )
      : const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 0),
        );

  late var _currentEditingState = _initEditingState.copyWith();

  /// The platform text that has already been handed to [CustomTextEdit.onInsert].
  ///
  /// [updateEditingValue] asks the platform to clear the field after every
  /// insert, but that request travels back to the embedder and is applied
  /// asynchronously. A key committed before it lands is therefore reported on
  /// top of text that was already sent, so the delta is measured from here
  /// rather than from [_initEditingState] — otherwise that earlier text goes out
  /// a second time.
  late var _consumedText = _initEditingState.text;

  @override
  TextEditingValue? get currentTextEditingValue {
    return _currentEditingState;
  }

  @override
  AutofillScope? get currentAutofillScope {
    return null;
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    _currentEditingState = value;

    // Get input after composing is done
    if (!_currentEditingState.composing.isCollapsed) {
      final text = _currentEditingState.text;
      final composingText = _currentEditingState.composing.textInside(text);
      widget.onComposing(composingText);
      return;
    }

    widget.onComposing(null);

    if (_currentEditingState.text.length < _initEditingState.text.length) {
      widget.onDelete();
    } else {
      final text = _currentEditingState.text;

      // A value that EXTENDS the consumed text means the reset below has not
      // been applied yet, so only the tail past it is new. The last term keeps
      // the delete case out: there the consumed text is SHORTER than the base,
      // which makes the next value a fresh field rather than an extension.
      final isUnresetExtension =
          text.length > _consumedText.length &&
          text.startsWith(_consumedText) &&
          _consumedText.startsWith(_initEditingState.text);

      final consumedLength = isUnresetExtension
          ? _consumedText.length
          : _initEditingState.text.length;

      final textDelta = text.substring(consumedLength);

      widget.onInsert(textDelta);
    }

    _consumedText = _currentEditingState.text;

    // Reset editing state if composing is done
    if (_currentEditingState.composing.isCollapsed &&
        _currentEditingState.text != _initEditingState.text) {
      _connection!.setEditingState(_initEditingState);
    }
  }

  @override
  void updateEditingValueWithDeltas(List<TextEditingDelta> textEditingDeltas) {
    for (final delta in textEditingDeltas) {
      _takeChange(delta);
    }
  }

  void _takeChange(TextEditingDelta delta) {
    final previousValue = _currentEditingState;
    final value = delta.apply(previousValue);

    _currentEditingState = value;

    if (!value.composing.isCollapsed) {
      final composingText = value.composing.textInside(value.text);

      widget.onComposing(composingText);

      return;
    }

    widget.onComposing(null);

    final committedText = _findCommittedText(
      delta: delta,
      previousValue: previousValue,
    );

    if (committedText.isEmpty) {
      return;
    }

    widget.onInsert(committedText);
    _connection?.setEditingState(_initEditingState);
  }

  /// The text a finished change adds for good, empty when it adds none.
  String _findCommittedText({
    required TextEditingDelta delta,
    required TextEditingValue previousValue,
  }) {
    final composing = previousValue.composing;
    final wasComposing =
        !composing.isCollapsed && previousValue.text == delta.oldText;

    // The composed text becomes the committed one, and the two can be the same,
    // as with a Korean syllable. Such a change counts as no change of the text,
    // so the result is read from the field, where the composed text was.
    if (wasComposing) {
      final text = _currentEditingState.text;
      final tailLength = delta.oldText.length - composing.end;
      final committedEnd = text.length - tailLength;

      if (committedEnd <= composing.start) {
        return '';
      }

      final committedText = text.substring(composing.start, committedEnd);

      return committedText;
    }

    if (delta is TextEditingDeltaInsertion) {
      return delta.textInserted;
    }

    if (delta is TextEditingDeltaReplacement) {
      return delta.replacementText;
    }

    return '';
  }

  @override
  void performAction(TextInputAction action) {
    // print('performAction $action');
    widget.onAction(action);
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {
    // print('updateFloatingCursor $point');
  }

  @override
  void showAutocorrectionPromptRect(int start, int end) {
    // print('showAutocorrectionPromptRect');
  }

  @override
  void connectionClosed() {
    // print('connectionClosed');
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {
    // print('performPrivateCommand $action');
  }

  @override
  void insertTextPlaceholder(Size size) {
    // print('insertTextPlaceholder');
  }

  @override
  void removeTextPlaceholder() {
    // print('removeTextPlaceholder');
  }

  @override
  void showToolbar() {
    // print('showToolbar');
  }
}

import 'dart:async';
import 'dart:collection';

/// Keeps a key from overtaking the letters typed before it.
///
/// A letter can come back from the system's input method some time after it was
/// pressed, while a key such as Enter is ready to be sent at once. Sent then,
/// Enter would run a command with its last letters missing. A key pressed while
/// letters are still on their way is held here and sent right after them.
class KeyOrderQueue {
  KeyOrderQueue({
    required this.onRelease,
    this.waitLimit = const Duration(seconds: 1),
  });

  /// Sends the output of a key whose turn has come.
  final void Function(String output) onRelease;

  /// How long a held key waits for the next letter. An input method may keep a
  /// letter to itself, and the key must not be stuck behind it. Under heavy
  /// output the slowest letter measured took an eighth of a second.
  final Duration waitLimit;

  final _heldKeys = Queue<({int letterCount, String output})>();

  /// Letters pressed so far, and how many of them have come back.
  var _pressedLetterCount = 0;
  var _arrivedLetterCount = 0;

  Timer? _waitTimer;

  bool get isWaitingForLetters => _pressedLetterCount > _arrivedLetterCount;

  void addPressedLetter() {
    _pressedLetterCount++;
  }

  /// Holds [output] until every letter pressed so far has come back.
  void hold(String output) {
    _heldKeys.add((letterCount: _pressedLetterCount, output: output));
    _waitTimer ??= Timer(waitLimit, releaseAll);
  }

  void onLetterArrived() {
    if (!isWaitingForLetters) {
      return;
    }

    _arrivedLetterCount++;
    _releaseReadyKeys();
  }

  /// The input method is building a word out of the letters pressed so far, and
  /// may never send some of them, so a later key does not wait for them. A key
  /// held already does: the word may be an accent and the letter under it, both
  /// typed before that key.
  void onComposingStarted() {
    if (_heldKeys.isNotEmpty) {
      return;
    }

    _arrivedLetterCount = _pressedLetterCount;
  }

  /// Stops waiting: sends every held key and forgets the letters still away.
  void releaseAll() {
    _arrivedLetterCount = _pressedLetterCount;
    _releaseReadyKeys();
  }

  void _releaseReadyKeys() {
    _waitTimer?.cancel();
    _waitTimer = null;

    while (_heldKeys.isNotEmpty &&
        _heldKeys.first.letterCount <= _arrivedLetterCount) {
      final heldKey = _heldKeys.removeFirst();

      onRelease(heldKey.output);
    }

    if (_heldKeys.isNotEmpty) {
      _waitTimer = Timer(waitLimit, releaseAll);
    }
  }
}

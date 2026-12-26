import 'dart:collection';
import 'dart:typed_data';

/// Every block is declared [Uint32List], never `List<int>`: a compiled build reads
/// a declared typed list in place, but a `List<int>` through a call per
/// character, which heavy output feels.
class ByteConsumer {
  final _queue = ListQueue<Uint32List>();

  final _consumed = ListQueue<Uint32List>();

  static final _emptyBlock = Uint32List(0);

  var _currentOffset = 0;

  var _length = 0;

  var _totalConsumed = 0;

  void add(String data) {
    if (data.isEmpty) return;
    final runes = _decodeRunes(data);
    _queue.addLast(runes);
    _length += runes.length;
  }

  /// The code points of [data], the same list as `data.runes.toList()`.
  ///
  /// Written out because all output passes through here, and `runes` can't tell
  /// its length up front, so `toList` grows a list, copies it, and copies it
  /// again, four to five times slower in a compiled build.
  static Uint32List _decodeRunes(String data) {
    final length = data.length;
    // One slot per code unit is always enough: a pair takes two and gives one.
    final runes = Uint32List(length);
    var count = 0;

    for (var i = 0; i < length; i++) {
      final unit = data.codeUnitAt(i);
      final next = i + 1;

      // The first half of a pair (0xD800-0xDBFF) and its second (0xDC00-0xDFFF)
      // make one character, such as an emoji. A half on its own is kept as is.
      if ((unit & 0xFC00) == 0xD800 && next < length) {
        final nextUnit = data.codeUnitAt(next);

        if ((nextUnit & 0xFC00) == 0xDC00) {
          runes[count] =
              0x10000 + ((unit & 0x3FF) << 10) + (nextUnit & 0x3FF);
          count++;
          i = next;
          continue;
        }
      }

      runes[count] = unit;
      count++;
    }

    if (count == length) {
      return runes;
    }

    // A copy, not a view: a second list class on this path is enough to take
    // the reads off the fast path again. Only output with a pair gets here.
    final usedRunes = runes.sublist(0, count);

    return usedRunes;
  }

  int peek() {
    final data = _queue.first;
    if (_currentOffset < data.length) {
      return data[_currentOffset];
    } else {
      final result = consume();
      rollback();
      return result;
    }
  }

  int consume() {
    final data = _queue.first;

    if (_currentOffset >= data.length) {
      _consumed.add(_queue.removeFirst());
      _currentOffset -= data.length;
      return consume();
    }

    _length--;
    _totalConsumed++;
    return data[_currentOffset++];
  }

  /// The block being consumed, so a caller can scan a run of bytes in one pass
  /// instead of paying [consume] per byte. Empty when nothing is pending.
  ///
  /// Retires finished blocks first: a block is only dropped when the next byte
  /// is asked for, so until then the offset can sit past its end.
  Uint32List get pendingBlock {
    _retireFinishedBlocks();

    if (_queue.isEmpty) {
      return _emptyBlock;
    }

    return _queue.first;
  }

  /// Where in [pendingBlock] the next byte sits.
  int get pendingOffset => _currentOffset;

  /// Consumes [count] bytes the caller has already read from [pendingBlock].
  ///
  /// Bounded to that block on purpose — crossing into the next one is what
  /// [consume] is for, and rollback bookkeeping depends on blocks being retired
  /// in order.
  void skip(int count) {
    assert(count >= 0);
    assert(_queue.isNotEmpty);
    assert(_currentOffset + count <= _queue.first.length);

    _currentOffset += count;
    _length -= count;
    _totalConsumed += count;
  }

  void _retireFinishedBlocks() {
    while (_queue.isNotEmpty && _currentOffset >= _queue.first.length) {
      final finished = _queue.removeFirst();
      _consumed.add(finished);
      _currentOffset -= finished.length;
    }
  }

  /// Rolls back the last [n] call.
  void rollback([int n = 1]) {
    _currentOffset -= n;
    _totalConsumed -= n;
    _length += n;
    while (_currentOffset < 0) {
      final rollback = _consumed.removeLast();
      _queue.addFirst(rollback);
      _currentOffset += rollback.length;
    }
  }

  /// Rolls back to the state when this consumer had [length] bytes.
  void rollbackTo(int length) {
    rollback(length - _length);
  }

  int get length => _length;

  int get totalConsumed => _totalConsumed;

  bool get isEmpty => _length == 0;

  bool get isNotEmpty => _length != 0;

  /// Unreferences data blocks that have been consumed. After calling this
  /// method, the consumer will not be able to roll back to consumed blocks.
  void unrefConsumedBlocks() {
    _consumed.clear();
  }

  /// Resets the consumer to its initial state.
  void reset() {
    _queue.clear();
    _consumed.clear();
    _currentOffset = 0;
    _totalConsumed = 0;
    _length = 0;
  }
}

// void main() {
//   final consumer = ByteConsumer();
//   consumer.add(Uint8List.fromList([1, 2, 3]));
//   consumer.add(Uint8List.fromList([4, 5, 6]));

//   while (consumer.isNotEmpty) {
//     print(consumer.consume());
//   }

//   consumer.rollback(5);

//   while (consumer.isNotEmpty) {
//     print(consumer.consume());
//   }

//   consumer.rollbackTo(3);

//   while (consumer.isNotEmpty) {
//     print(consumer.consume());
//   }
// }

import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/src/utils/circular_buffer.dart';

class IndexedValue<T> with IndexedItem {
  T value;

  IndexedValue(this.value);

  @override
  int get hashCode => value.hashCode;

  @override
  bool operator ==(Object other) {
    if (other is IndexedValue) {
      return other.value == value;
    }
    if (other is T) {
      return other == value;
    }
    return false;
  }

  @override
  String toString() {
    final description =
        'IndexedValue($value), index: ${attached ? index : null}}';

    return description;
  }
}

extension ToIndexedValue<T> on T {
  IndexedValue<T> get indexed => IndexedValue(this);
}

void main() {
  group("IndexAwareCircularBuffer", () {
    test("normal creation test", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(1000);

      expect(cl, isNotNull);
      expect(cl.maxLength, 1000);
    });

    test("change max value", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(2000);
      expect(cl.maxLength, 2000);
      cl.maxLength = 3000;
      expect(cl.maxLength, 3000);
    });

    test("circle works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      expect(cl.maxLength, 10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[9], 9.indexed);

      cl.push(IndexedValue(10));

      expect(cl.length, 10);
      expect(cl[0], 1.indexed);
      expect(cl[9], 10.indexed);
    });

    test("change max value after circle", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(15, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);

      cl.maxLength = 20;

      expect(cl.length, 10);
      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);

      cl.pushAll(
        List<int>.generate(5, (index) => 15 + index).map(IndexedValue.new),
      );

      expect(cl[0], 5.indexed);
      expect(cl[9], 14.indexed);
      expect(cl[14], 19.indexed);
    });

    // test("setting the length erases trail", () {
    //   final cl = CircularList<Box<int>>(10);
    //   cl.pushAll(List<int>.generate(10, (index) => index).map(Box.new));

    //   expect(cl.length, 10);
    //   expect(cl[0], 0.box);
    //   expect(cl[9], 9.box);

    //   cl.length = 5;

    //   expect(cl.length, 5);
    //   expect(cl[0], 0.box);
    //   expect(() => cl[5], throwsRangeError);
    // });

    test("foreach works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      final collectedItems = List<int>.empty(growable: true);

      cl.forEach((item) {
        collectedItems.add(item.value);
      });

      expect(collectedItems.length, 10);
      expect(collectedItems[0], 0);
      expect(collectedItems[9], 9);
    });

    test("index operator set works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl[5] = IndexedValue(50);

      expect(cl[5], 50.indexed);
    });

    test("clear works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl[5], 5.indexed);

      cl.clear();

      expect(cl.length, 0);
      expect(() => cl[5], throwsRangeError);
    });

    test("pop works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[9], 9.indexed);

      final val = cl.pop();

      expect(val, 9.indexed);
      expect(cl.length, 9);
      expect(() => cl[9], throwsRangeError);
      expect(cl[8], 8.indexed);
    });

    test("pop on empty throws", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      expect(() => cl.pop(), throwsA(anything));
    });

    test("remove one works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5);

      expect(cl.length, 9);
      expect(cl[5], 6.indexed);
    });

    test("remove multiple works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5, 3);

      expect(cl.length, 7);
      expect(cl[5], 8.indexed);
    });

    test("remove circle works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(15, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 5.indexed);

      cl.remove(0, 9);

      expect(cl.length, 1);
      expect(cl[0], 14.indexed);
    });

    test("remove too much works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[5], 5.indexed);

      cl.remove(5, 10);

      expect(cl.length, 5);
      expect(cl[0], 0.indexed);
    });

    test("insert works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(5, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 5);
      expect(cl[0], 0.indexed);
      cl.insert(0, IndexedValue(100));

      expect(cl.length, 6);
      expect(cl[0], 100.indexed);
      expect(cl[1], 0.indexed);
    });

    test("insert circular works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insert(1, IndexedValue(100));

      expect(cl.length, 10);
      expect(cl[0], 100.indexed); //circle leads to 100 moving one index down
      expect(cl[1], 1.indexed);
    });

    test("insert circular immediately remove works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insert(0, IndexedValue(100));

      expect(cl.length, 10);
      expect(cl[0], 0.indexed); //the inserted 100 fell over immediately
      expect(cl[1], 1.indexed);
    });

    test("insert all works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.insertAll(
        2,
        List<int>.generate(2, (index) => 20 + index)
            .map(IndexedValue.new)
            .toList(),
      );

      expect(cl.length, 10);
      expect(cl[0], 20.indexed);
      expect(cl[1], 21.indexed);
      expect(cl[3], 3.indexed);
      expect(cl[9], 9.indexed);
    });

    test("trim start works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.trimStart(5);

      expect(cl.length, 5);
      expect(cl[0], 5.indexed);
      expect(cl[1], 6.indexed);
      expect(cl[4], 9.indexed);
    });

    test("trim start with more than length works", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );
      expect(cl.length, 10);
      expect(cl[0], 0.indexed);
      expect(cl[1], 1.indexed);
      expect(cl[9], 9.indexed);

      cl.trimStart(15);

      expect(cl.length, 0);
    });

    test("trim start keeps every remaining item's index truthful", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      for (var i = 0; i < cl.length; i++) {
        expect(cl[i].index, i);
      }

      cl.trimStart(5);

      // `index` is derived from the owner's start, so dropping from the FRONT
      // has to move that start too — otherwise every survivor reports the
      // position it held before the trim.
      for (var i = 0; i < cl.length; i++) {
        expect(cl[i].index, i);
      }
    });

    test("index stays truthful when a trim is followed by pushes", () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(10);
      cl.pushAll(
        List<int>.generate(10, (index) => index).map(IndexedValue.new),
      );

      cl.trimStart(5);
      cl.push(IndexedValue(100));

      // A stale start also collides: the pushed item derives its position from
      // the same value, so it can report one an existing item already claims.
      final seen = <int>{};

      for (var i = 0; i < cl.length; i++) {
        expect(cl[i].index, i);
        expect(seen.add(cl[i].index), true, reason: "duplicate index $i");
      }
    });

    test('can track index of items', () {
      final cl = IndexAwareCircularBuffer<IndexedValue<int>>(3);
      final item0 = IndexedValue(0);
      final item1 = IndexedValue(1);
      final item2 = IndexedValue(2);

      cl.pushAll([item0, item1, item2]);

      expect(item0.index, 0);
      expect(item1.index, 1);
      expect(item2.index, 2);

      final item3 = IndexedValue(3);
      cl.push(item3);

      expect(item0.attached, false);
      expect(item1.index, 0);
      expect(item2.index, 1);
      expect(item3.index, 2);

      final item11 = IndexedValue(4);
      cl.insert(1, item11);

      expect(item0.attached, false);
      expect(item1.attached, false);
      expect(item11.index, 0);
      expect(item2.index, 1);
      expect(item3.index, 2);

      cl.remove(0, 2);

      print(cl.debugDump());

      expect(item11.attached, false);
      expect(item2.attached, false);
      expect(item3.index, 0);
    });

    test('moving an item up a slot keeps it attached', () {
      // Buffer.scrollUp shifts every line up with `lines[i] = lines[i + n]`,
      // which leaves a stale duplicate reference in the vacated slot. Adopting
      // into that slot must not detach the item that was just re-homed, or the
      // whole visible screen ends up detached — which silently kills text
      // selection, because a selection anchor on a detached line resolves to
      // nothing.
      final list = IndexAwareCircularBuffer<IndexedValue<int>>(4);

      final item0 = IndexedValue(0);
      final item1 = IndexedValue(1);
      final item2 = IndexedValue(2);

      list.push(item0);
      list.push(item1);
      list.push(item2);

      // Shift everything up one slot, the way a scroll does.
      list[0] = list[1];
      list[1] = list[2];

      expect(item1.attached, true, reason: 're-homed at index 0');
      expect(item1.index, 0);

      expect(item2.attached, true, reason: 're-homed at index 1');
      expect(item2.index, 1);

      // The item that was genuinely overwritten is the one that detaches.
      expect(item0.attached, false);
    });

    test(
      'droppedCount counts the items a full buffer drops',
      _pinDroppedCount,
    );
  });

  group('replaceWith after the buffer has wrapped', () {
    test('every index reads back the item that was put there', () {
      // A buffer that has evicted has a start index other than 0, and
      // replaceWith resets it to 0 — so anything it stored relative to the OLD
      // start ends up somewhere the reads never look. Reflow is what calls this,
      // which is why it surfaces as a crash on a font-size change.
      final list = IndexAwareCircularBuffer<IndexedValue<int>>(5);

      for (var value = 0; value < 8; value++) {
        list.push(value.indexed);
      }

      list.replaceWith([100.indexed, 101.indexed, 102.indexed]);

      expect(list.length, 3);
      expect(list[0].value, 100);
      expect(list[1].value, 101);
      expect(list[2].value, 102);
    });

    test('a full replacement is in the right ORDER, not merely present', () {
      // The same fault with nothing missing: when the replacement fills every
      // slot there is no null to crash on, so the damage is silent — the
      // scrollback comes back shuffled.
      final list = IndexAwareCircularBuffer<IndexedValue<int>>(4);

      for (var value = 0; value < 7; value++) {
        list.push(value.indexed);
      }

      list.replaceWith([10.indexed, 11.indexed, 12.indexed, 13.indexed]);

      expect(list[0].value, 10);
      expect(list[1].value, 11);
      expect(list[2].value, 12);
      expect(list[3].value, 13);
    });
  });
}

/// A view keeps its text still by moving up exactly as many rows as the
/// buffer dropped, so the count must rise by one per item dropped, and only
/// then.
void _pinDroppedCount() {
  final cl = IndexAwareCircularBuffer<IndexedValue<int>>(3);
  final initialItems = [IndexedValue(0), IndexedValue(1), IndexedValue(2)];

  cl.pushAll(initialItems);

  expect(cl.droppedCount, 0, reason: 'filling the buffer dropped nothing');

  cl.push(IndexedValue(3));
  cl.push(IndexedValue(4));

  expect(cl.droppedCount, 2);

  cl.insert(1, IndexedValue(5));

  expect(cl.droppedCount, 3, reason: 'an insert into a full buffer drops one');
}

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/room_id.dart';

/// Returns 0, 1, 2, ... from nextInt, wrapping at max.
class CountingRandom implements Random {
  int _next = 0;

  @override
  int nextInt(int max) => _next++ % max;

  @override
  bool nextBool() => throw UnimplementedError();

  @override
  double nextDouble() => throw UnimplementedError();
}

void main() {
  final fixture =
      jsonDecode(File('protocol/room-ids.json').readAsStringSync())
          as Map<String, dynamic>;

  group('isValidRoomId (protocol/room-ids.json)', () {
    for (final id in (fixture['valid'] as List).cast<String>()) {
      test('valid: ${jsonEncode(id)}', () => expect(isValidRoomId(id), isTrue));
    }
    for (final id in (fixture['invalid'] as List).cast<String>()) {
      test(
        'invalid: ${jsonEncode(id)}',
        () => expect(isValidRoomId(id), isFalse),
      );
    }
  });

  group('newRoomId', () {
    test('is well-formed for many seeds', () {
      for (var seed = 0; seed < 200; seed++) {
        expect(isValidRoomId(newRoomId(Random(seed))), isTrue);
      }
    });

    test('maps 0..63 onto all 64 characters, each once', () {
      final random = CountingRandom();
      final ids = List.generate(3, (_) => newRoomId(random));
      for (final id in ids) {
        expect(isValidRoomId(id), isTrue);
      }
      expect(ids.join().substring(0, 64).split('').toSet().length, 64);
    });
  });
}

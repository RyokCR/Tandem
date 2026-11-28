import 'dart:math';

// Same rule as isValidRoomId in server/src/logic.ts; both are checked against
// protocol/room-ids.json.
final _roomId = RegExp(r'^[A-Za-z0-9_-]{22}$');
const _alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

/// True iff [s] is a well-formed room ID (22 characters of A-Z a-z 0-9 - _).
bool isValidRoomId(String s) => _roomId.hasMatch(s);

/// A room ID picked uniformly at random from all well-formed room IDs.
String newRoomId(Random random) => String.fromCharCodes(
  List.generate(22, (_) => _alphabet.codeUnitAt(random.nextInt(64))),
);

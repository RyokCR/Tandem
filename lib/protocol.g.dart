// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
///specs/002-freehand-strokes/plan.md, specs/003-eraser/plan.md,
///specs/004-reconnecting/plan.md and specs/005-partial-erasing/plan.md, Protocol). Join
///address: /ws/<roomId>?v=<version> (keyless) or
////ws/<roomId>?tab=<key>&conn=<n>&seen=<n>&v=<version>, each key exactly once: v is the
///tab's version, 1 to 64 characters of A-Z a-z 0-9 - _, required in every join; tab is 22
///characters of A-Z a-z 0-9 - _ (the room ID rule, protocol/room-ids.json); conn and seen
///are decimal integers 0-9007199254740991 with no sign, no leading zero (except 0 itself)
///and no other characters. Any other query is refused with HTTP 400; a join stating another
///version than the server's gets outdated, then the socket is closed.
class Message {
    final int? color;
    
    ///Points the server kept of the tab's cut stroke (ready).
    final int? count;
    
    ///The room life's random name (keyed welcome).
    final int? life;
    
    ///Erased parts (erase), one entry per identity in strokes, at the same index. "" removes
    ///the whole stroke. "<s>:<d>" removes parts: s is a decimal 0-999 with no leading zero, d
    ///is 1 to 167 characters of A-Z a-z 0-9 - _ (base64url, A = 0 ... _ = 63); character k's 6
    ///bits, most significant first, stand for stretches s + 6k to s + 6k + 5, and a set bit
    ///means that stretch is erased. Stretch i is the stroke's line between cut marks i and i +
    ///1, the marks dividing its line length into 1000 equal parts (0 at its first point, 1000
    ///at its last). Any other entry makes the message malformed. A well-formed entry with no
    ///bit set or a bit beyond stretch 999, or for a stroke whose line length is 0, is ignored.
    ///Entries sent are canonical: s is the first erased stretch and the last character holds
    ///the last one. Test cases: protocol/cases.json.
    final List<String>? parts;
    final List<double>? points;
    
    ///The stroke's identity: given by the server in acceptance order, never reused while the
    ///room exists.
    final int? stroke;
    
    ///Stroke identities (erase). The same identity may appear more than once.
    final List<int>? strokes;
    final MessageType type;
    
    ///The server's version (welcome, outdated).
    final String? version;
    final double? width;
    final double? x;
    final double? y;

    Message({
        this.color,
        this.count,
        this.life,
        this.parts,
        this.points,
        this.stroke,
        this.strokes,
        required this.type,
        this.version,
        this.width,
        this.x,
        this.y,
    });

    factory Message.fromJson(Map<String, dynamic> json) => Message(
        color: json["color"],
        count: json["count"],
        life: json["life"],
        parts: json["parts"] == null ? [] : List<String>.from(json["parts"]!.map((x) => x)),
        points: json["points"] == null ? [] : List<double>.from(json["points"]!.map((x) => x?.toDouble())),
        stroke: json["stroke"],
        strokes: json["strokes"] == null ? [] : List<int>.from(json["strokes"]!.map((x) => x)),
        type: messageTypeValues.map[json["type"]]!,
        version: json["version"],
        width: json["width"]?.toDouble(),
        x: json["x"]?.toDouble(),
        y: json["y"]?.toDouble(),
    );

    Map<String, dynamic> toJson() => {
        "color": color,
        "count": count,
        "life": life,
        "parts": parts == null ? [] : List<dynamic>.from(parts!.map((x) => x)),
        "points": points == null ? [] : List<dynamic>.from(points!.map((x) => x)),
        "stroke": stroke,
        "strokes": strokes == null ? [] : List<dynamic>.from(strokes!.map((x) => x)),
        "type": messageTypeValues.reverse[type],
        "version": version,
        "width": width,
        "x": x,
        "y": y,
    };
}

enum MessageType {
    ACCEPTED,
    CURSOR,
    END,
    ERASE,
    FULL,
    HIDE,
    OUTDATED,
    PING,
    POINTS,
    PONG,
    READY,
    REFUSED,
    START,
    WELCOME
}

final messageTypeValues = EnumValues({
    "accepted": MessageType.ACCEPTED,
    "cursor": MessageType.CURSOR,
    "end": MessageType.END,
    "erase": MessageType.ERASE,
    "full": MessageType.FULL,
    "hide": MessageType.HIDE,
    "outdated": MessageType.OUTDATED,
    "ping": MessageType.PING,
    "points": MessageType.POINTS,
    "pong": MessageType.PONG,
    "ready": MessageType.READY,
    "refused": MessageType.REFUSED,
    "start": MessageType.START,
    "welcome": MessageType.WELCOME
});

class EnumValues<T> {
    Map<String, T> map;
    late Map<T, String> reverseMap;

    EnumValues(this.map);

    Map<T, String> get reverse {
            reverseMap = map.map((k, v) => MapEntry(v, k));
            return reverseMap;
    }
}

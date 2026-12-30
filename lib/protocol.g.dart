// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
///specs/002-freehand-strokes/plan.md, specs/003-eraser/plan.md,
///specs/004-reconnecting/plan.md, specs/005-partial-erasing/plan.md and
///specs/006-saved-boards/plan.md, Protocol). Join address: /ws/<roomId>?v=<version>
///(keyless) or /ws/<roomId>?tab=<key>&conn=<n>&seen=<n>[&wake=<n>]&v=<version>, each key
///exactly once, wake optional: v is the tab's version, 1 to 64 characters of A-Z a-z 0-9 -
///_, required in every join; tab is 22 characters of A-Z a-z 0-9 - _ (the room ID rule,
///protocol/room-ids.json); conn, seen and wake are decimal integers 0-9007199254740991 with
///no sign, no leading zero (except 0 itself) and no other characters; wake is the one of
///the tab's last full connection, 0 or left out if it had none. Any other query is refused
///with HTTP 400; a join stating another version than the server's gets outdated, then the
///socket is closed.
class Message {
    final int? color;
    
    ///Points the server kept of the tab's cut stroke (ready).
    final int? count;
    
    ///The number of the tab's start that saved[0] answers (ready).
    final int? first;
    
    ///The room life's random name (keyed welcome).
    final int? life;
    
    ///True in a measurement room, left out in any other (welcome).
    final bool? measure;
    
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
    
    ///saved[i] is the identity under which the tab's start number first + i was saved, -1 if it
    ///was not (ready). first and saved are both left out when the room has no record of the
    ///tab, or stayed alive since its last full connection.
    final List<int>? saved;
    
    ///The stroke's identity: given by the server in acceptance order, never reused while the
    ///room exists.
    final int? stroke;
    
    ///Stroke identities (erase). The same identity may appear more than once.
    final List<int>? strokes;
    final MessageType type;
    
    ///Whether saving the board fails now (welcome, saving).
    final bool? unsaved;
    
    ///The server's version (welcome, outdated).
    final String? version;
    
    ///A random number, new each time the room starts or its board is read back (keyed welcome).
    final int? wake;
    final double? width;
    final double? x;
    final double? y;

    Message({
        this.color,
        this.count,
        this.first,
        this.life,
        this.measure,
        this.parts,
        this.points,
        this.saved,
        this.stroke,
        this.strokes,
        required this.type,
        this.unsaved,
        this.version,
        this.wake,
        this.width,
        this.x,
        this.y,
    });

    factory Message.fromJson(Map<String, dynamic> json) => Message(
        color: json["color"],
        count: json["count"],
        first: json["first"],
        life: json["life"],
        measure: json["measure"],
        parts: json["parts"] == null ? [] : List<String>.from(json["parts"]!.map((x) => x)),
        points: json["points"] == null ? [] : List<double>.from(json["points"]!.map((x) => x?.toDouble())),
        saved: json["saved"] == null ? [] : List<int>.from(json["saved"]!.map((x) => x)),
        stroke: json["stroke"],
        strokes: json["strokes"] == null ? [] : List<int>.from(json["strokes"]!.map((x) => x)),
        type: messageTypeValues.map[json["type"]]!,
        unsaved: json["unsaved"],
        version: json["version"],
        wake: json["wake"],
        width: json["width"]?.toDouble(),
        x: json["x"]?.toDouble(),
        y: json["y"]?.toDouble(),
    );

    Map<String, dynamic> toJson() => {
        "color": color,
        "count": count,
        "first": first,
        "life": life,
        "measure": measure,
        "parts": parts == null ? [] : List<dynamic>.from(parts!.map((x) => x)),
        "points": points == null ? [] : List<dynamic>.from(points!.map((x) => x)),
        "saved": saved == null ? [] : List<dynamic>.from(saved!.map((x) => x)),
        "stroke": stroke,
        "strokes": strokes == null ? [] : List<dynamic>.from(strokes!.map((x) => x)),
        "type": messageTypeValues.reverse[type],
        "unsaved": unsaved,
        "version": version,
        "wake": wake,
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
    SAVING,
    START,
    UNREADABLE,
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
    "saving": MessageType.SAVING,
    "start": MessageType.START,
    "unreadable": MessageType.UNREADABLE,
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

// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
///specs/002-freehand-strokes/plan.md, specs/003-eraser/plan.md and
///specs/004-reconnecting/plan.md, Protocol). Join address: /ws/<roomId> (keyless) or
////ws/<roomId>?tab=<key>&conn=<n>&seen=<n>, each key exactly once: tab is 22 characters of
///A-Z a-z 0-9 - _ (the room ID rule, protocol/room-ids.json); conn and seen are decimal
///integers 0-9007199254740991 with no sign, no leading zero (except 0 itself) and no other
///characters. Any other query is refused with HTTP 400.
class Message {
    final int? color;
    
    ///Points the server kept of the tab's cut stroke (ready).
    final int? count;
    
    ///The room life's random name (keyed welcome).
    final int? life;
    final List<double>? points;
    
    ///The stroke's identity: given by the server in acceptance order, never reused while the
    ///room exists.
    final int? stroke;
    
    ///Stroke identities (erase).
    final List<int>? strokes;
    final MessageType type;
    final double? width;
    final double? x;
    final double? y;

    Message({
        this.color,
        this.count,
        this.life,
        this.points,
        this.stroke,
        this.strokes,
        required this.type,
        this.width,
        this.x,
        this.y,
    });

    factory Message.fromJson(Map<String, dynamic> json) => Message(
        color: json["color"],
        count: json["count"],
        life: json["life"],
        points: json["points"] == null ? [] : List<double>.from(json["points"]!.map((x) => x?.toDouble())),
        stroke: json["stroke"],
        strokes: json["strokes"] == null ? [] : List<int>.from(json["strokes"]!.map((x) => x)),
        type: messageTypeValues.map[json["type"]]!,
        width: json["width"]?.toDouble(),
        x: json["x"]?.toDouble(),
        y: json["y"]?.toDouble(),
    );

    Map<String, dynamic> toJson() => {
        "color": color,
        "count": count,
        "life": life,
        "points": points == null ? [] : List<dynamic>.from(points!.map((x) => x)),
        "stroke": stroke,
        "strokes": strokes == null ? [] : List<dynamic>.from(strokes!.map((x) => x)),
        "type": messageTypeValues.reverse[type],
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

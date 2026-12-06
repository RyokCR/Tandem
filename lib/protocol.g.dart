// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
///specs/002-freehand-strokes/plan.md and specs/003-eraser/plan.md, Protocol).
class Message {
    final int? color;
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

// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md and
///specs/002-freehand-strokes/plan.md, Protocol).
class Message {
    final int? color;
    final List<double>? points;
    final int? stroke;
    final MessageType type;
    final double? width;
    final double? x;
    final double? y;

    Message({
        this.color,
        this.points,
        this.stroke,
        required this.type,
        this.width,
        this.x,
        this.y,
    });

    factory Message.fromJson(Map<String, dynamic> json) => Message(
        color: json["color"],
        points: json["points"] == null ? [] : List<double>.from(json["points"]!.map((x) => x?.toDouble())),
        stroke: json["stroke"],
        type: messageTypeValues.map[json["type"]]!,
        width: json["width"]?.toDouble(),
        x: json["x"]?.toDouble(),
        y: json["y"]?.toDouble(),
    );

    Map<String, dynamic> toJson() => {
        "color": color,
        "points": points == null ? [] : List<dynamic>.from(points!.map((x) => x)),
        "stroke": stroke,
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

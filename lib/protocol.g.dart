// To parse this JSON data, do
//
//     final message = messageFromJson(jsonString);

import 'dart:convert';

Message messageFromJson(String str) => Message.fromJson(json.decode(str));

String messageToJson(Message data) => json.encode(data.toJson());


///Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
///Protocol).
class Message {
    final int? color;
    final MessageType type;
    final double? x;
    final double? y;

    Message({
        this.color,
        required this.type,
        this.x,
        this.y,
    });

    factory Message.fromJson(Map<String, dynamic> json) => Message(
        color: json["color"],
        type: messageTypeValues.map[json["type"]]!,
        x: json["x"]?.toDouble(),
        y: json["y"]?.toDouble(),
    );

    Map<String, dynamic> toJson() => {
        "color": color,
        "type": messageTypeValues.reverse[type],
        "x": x,
        "y": y,
    };
}

enum MessageType {
    CURSOR,
    FULL,
    HIDE,
    PING,
    PONG,
    WELCOME
}

final messageTypeValues = EnumValues({
    "cursor": MessageType.CURSOR,
    "full": MessageType.FULL,
    "hide": MessageType.HIDE,
    "ping": MessageType.PING,
    "pong": MessageType.PONG,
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

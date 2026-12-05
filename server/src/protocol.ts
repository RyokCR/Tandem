/**
 * Every message between client and server (specs/001-shared-room-live-cursors/plan.md and
 * specs/002-freehand-strokes/plan.md, Protocol).
 */
export interface Message {
    color?:  number;
    points?: number[];
    stroke?: number;
    type:    MessageType;
    width?:  number;
    x?:      number;
    y?:      number;
}

export type MessageType = "welcome" | "full" | "cursor" | "hide" | "ping" | "pong" | "start" | "points" | "end" | "accepted" | "refused";

/**
 * Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
 * specs/002-freehand-strokes/plan.md and specs/003-eraser/plan.md, Protocol).
 */
export interface Message {
    color?:  number;
    points?: number[];
    /**
     * The stroke's identity: given by the server in acceptance order, never reused while the
     * room exists.
     */
    stroke?: number;
    /**
     * Stroke identities (erase).
     */
    strokes?: number[];
    type:     MessageType;
    width?:   number;
    x?:       number;
    y?:       number;
}

export type MessageType = "welcome" | "full" | "cursor" | "hide" | "ping" | "pong" | "start" | "points" | "end" | "accepted" | "refused" | "erase";

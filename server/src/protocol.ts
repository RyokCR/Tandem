/**
 * Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
 * Protocol).
 */
export interface Message {
    color?: number;
    type:   MessageType;
    x?:     number;
    y?:     number;
}

export type MessageType = "welcome" | "full" | "cursor" | "hide" | "ping" | "pong";

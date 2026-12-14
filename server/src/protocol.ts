/**
 * Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
 * specs/002-freehand-strokes/plan.md, specs/003-eraser/plan.md and
 * specs/004-reconnecting/plan.md, Protocol). Join address: /ws/<roomId> (keyless) or
 * /ws/<roomId>?tab=<key>&conn=<n>&seen=<n>, each key exactly once: tab is 22 characters of
 * A-Z a-z 0-9 - _ (the room ID rule, protocol/room-ids.json); conn and seen are decimal
 * integers 0-9007199254740991 with no sign, no leading zero (except 0 itself) and no other
 * characters. Any other query is refused with HTTP 400.
 */
export interface Message {
    color?: number;
    /**
     * Points the server kept of the tab's cut stroke (ready).
     */
    count?: number;
    /**
     * The room life's random name (keyed welcome).
     */
    life?:   number;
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

export type MessageType = "welcome" | "full" | "cursor" | "hide" | "ping" | "pong" | "start" | "points" | "end" | "accepted" | "refused" | "erase" | "ready";

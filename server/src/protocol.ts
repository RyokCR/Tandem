/**
 * Every message between client and server (specs/001-shared-room-live-cursors/plan.md,
 * specs/002-freehand-strokes/plan.md, specs/003-eraser/plan.md,
 * specs/004-reconnecting/plan.md and specs/005-partial-erasing/plan.md, Protocol). Join
 * address: /ws/<roomId>?v=<version> (keyless) or
 * /ws/<roomId>?tab=<key>&conn=<n>&seen=<n>&v=<version>, each key exactly once: v is the
 * tab's version, 1 to 64 characters of A-Z a-z 0-9 - _, required in every join; tab is 22
 * characters of A-Z a-z 0-9 - _ (the room ID rule, protocol/room-ids.json); conn and seen
 * are decimal integers 0-9007199254740991 with no sign, no leading zero (except 0 itself)
 * and no other characters. Any other query is refused with HTTP 400; a join stating another
 * version than the server's gets outdated, then the socket is closed.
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
    life?: number;
    /**
     * Erased parts (erase), one entry per identity in strokes, at the same index. "" removes
     * the whole stroke. "<s>:<d>" removes parts: s is a decimal 0-999 with no leading zero, d
     * is 1 to 167 characters of A-Z a-z 0-9 - _ (base64url, A = 0 ... _ = 63); character k's 6
     * bits, most significant first, stand for stretches s + 6k to s + 6k + 5, and a set bit
     * means that stretch is erased. Stretch i is the stroke's line between cut marks i and i +
     * 1, the marks dividing its line length into 1000 equal parts (0 at its first point, 1000
     * at its last). Any other entry makes the message malformed. A well-formed entry with no
     * bit set or a bit beyond stretch 999, or for a stroke whose line length is 0, is ignored.
     * Entries sent are canonical: s is the first erased stretch and the last character holds
     * the last one. Test cases: protocol/cases.json.
     */
    parts?:  string[];
    points?: number[];
    /**
     * The stroke's identity: given by the server in acceptance order, never reused while the
     * room exists.
     */
    stroke?: number;
    /**
     * Stroke identities (erase). The same identity may appear more than once.
     */
    strokes?: number[];
    type:     MessageType;
    /**
     * The server's version (welcome, outdated).
     */
    version?: string;
    width?:   number;
    x?:       number;
    y?:       number;
}

export type MessageType = "welcome" | "full" | "cursor" | "hide" | "ping" | "pong" | "start" | "points" | "end" | "accepted" | "refused" | "erase" | "ready" | "outdated";

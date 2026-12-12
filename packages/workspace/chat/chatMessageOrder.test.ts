import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { sortChatMessagesForDisplay } from "./chatMessageOrder.js";

describe("sortChatMessagesForDisplay", () => {
  it("places a late-persisted early-stamped assistant reply before later turns", () => {
    const messages = [
      { id: "u1", role: "user", createdAt: "2026-08-04T16:31:00.000Z", text: "need the asset" },
      { id: "sys", role: "system", createdAt: "2026-08-04T17:11:00.000Z", text: "Context limit reached — conversation summarized." },
      { id: "u2", role: "user", createdAt: "2026-08-04T17:11:01.000Z", text: "EXCELLENT WORK" },
      { id: "a2", role: "assistant", createdAt: "2026-08-04T17:19:00.000Z", text: "centered typing" },
      // Persisted after a2 but stamped with agent start time from the first turn.
      { id: "a1", role: "assistant", createdAt: "2026-08-04T16:31:05.000Z", text: "completed asset" },
    ];
    assert.deepEqual(
      sortChatMessagesForDisplay(messages).map((m) => m.id),
      ["u1", "a1", "sys", "u2", "a2"],
    );
  });

  it("keeps system rotate notices before same-timestamp user turns", () => {
    const ts = "2026-08-04T17:11:00.000Z";
    const messages = [
      { id: "u", role: "user", createdAt: ts, text: "hi" },
      { id: "sys", role: "system", createdAt: ts, text: "Context limit reached — conversation summarized." },
    ];
    assert.deepEqual(
      sortChatMessagesForDisplay(messages).map((m) => m.id),
      ["sys", "u"],
    );
  });
});

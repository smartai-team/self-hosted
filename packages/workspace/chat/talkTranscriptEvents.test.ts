import assert from "node:assert/strict";
import test from "node:test";
import { parseTalkTranscriptEvent, stableTalkEntryId } from "./talkTranscriptEvents";

test("stableTalkEntryId strips spaces so chat append will accept the id", () => {
  const id = stableTalkEntryId("user", "hello there", "hello there");
  assert.match(id, /^[A-Za-z0-9._:-]+$/);
  assert.equal(id.startsWith("user:"), true);
  assert.equal(id.includes(" "), false);
});

test("parses Gateway talk.event payloads that nest transcript text", () => {
  const parsed = parseTalkTranscriptEvent({
    type: "transcript.done",
    sessionId: "talk-1",
    payload: { role: "user", text: "Schedule the launch", itemId: "item_9" },
  });
  assert.deepEqual(parsed, {
    kind: "final",
    role: "user",
    text: "Schedule the launch",
    entryId: "user:item_9",
  });
});

test("parses flat Talk events and OpenAI-style assistant finals", () => {
  const flat = parseTalkTranscriptEvent({
    type: "transcript.done",
    role: "assistant",
    transcript: "Done.",
    itemId: "asst_1",
  });
  assert.equal(flat?.role, "assistant");
  assert.equal(flat?.text, "Done.");

  const openai = parseTalkTranscriptEvent({
    type: "response.audio_transcript.done",
    transcript: "Here is the summary.",
    item_id: "resp_22",
  });
  assert.equal(openai?.kind, "final");
  assert.equal(openai?.role, "assistant");
  assert.equal(openai?.entryId, "assistant:resp_22");
});

test("ignores non-transcript Talk telemetry", () => {
  assert.equal(parseTalkTranscriptEvent({ type: "output.audio.started" }), null);
  assert.equal(parseTalkTranscriptEvent({ type: "transcript.done", payload: { role: "user" } }), null);
});

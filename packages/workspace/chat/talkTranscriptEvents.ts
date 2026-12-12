export type TalkTranscriptRole = "user" | "assistant";

export function isVoiceTranscriptMessage(message: {
  id?: string | null;
  role?: string | null;
  voiceTranscript?: boolean;
}): boolean {
  // Earlier releases used role-prefixed Talk entry IDs without explicit metadata.
  return message.voiceTranscript === true ||
    ((message.role === "user" || message.role === "assistant") && message.id?.startsWith(`${message.role}:`) === true);
}

export type TalkTranscriptUpdate = {
  kind: "partial" | "final";
  role: TalkTranscriptRole;
  text: string;
  entryId: string;
  captionId?: string;
  append?: boolean;
};

const FINAL_TYPES = new Set([
  "transcript.done",
  "output.text.done",
  "output.transcript.done",
  "turn.done",
  "conversation.item.input_audio_transcription.completed",
  "response.output_text.done",
  "response.audio_transcript.done",
  "response.output_audio_transcript.done",
]);

const PARTIAL_TYPES = new Set([
  "transcript.delta",
  "input_transcript.added",
  "output_transcript.added",
  "output.text.delta",
  "output.transcript.delta",
  "conversation.item.input_audio_transcription.delta",
  "conversation.output_transcript.delta",
  "session.input_transcript.delta",
  "session.output_transcript.delta",
  "response.output_text.delta",
  "response.audio_transcript.delta",
  "response.output_audio_transcript.delta",
]);

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

export function unwrapTalkEvent(raw: unknown): Record<string, unknown> | null {
  const event = asRecord(raw);
  const nested = asRecord(event?.talkEvent);
  if (!nested) return event;
  return { ...nested, voiceSessionId: nested.voiceSessionId ?? event?.voiceSessionId };
}

function eventText(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

function nestedRecords(event: Record<string, unknown>): Record<string, unknown>[] {
  const wrappers = [event, asRecord(event.payload), asRecord(event.data)]
    .filter((record): record is Record<string, unknown> => record !== null);
  return wrappers.flatMap((record) => [record, asRecord(record.item), asRecord(record.turn)])
    .filter((record): record is Record<string, unknown> => record !== null);
}

function firstText(records: Record<string, unknown>[]): string {
  for (const record of records) {
    const text = [record.transcript, record.text].find((value): value is string =>
      typeof value === "string" && value.length > 0,
    );
    if (text) return text;
  }
  return "";
}

function firstString(records: Record<string, unknown>[], keys: string[]): string {
  for (const record of records) {
    for (const key of keys) {
      const value = eventText(record[key]);
      if (value) return value;
    }
  }
  return "";
}

function inferRole(type: string, records: Record<string, unknown>[]): TalkTranscriptRole {
  const stated = firstString(records, ["role"]).toLowerCase();
  if (stated === "assistant" || stated === "model") return "assistant";
  if (stated === "user") return "user";
  if (type.startsWith("input.") || type.includes("input_audio_transcription")) return "user";
  if (
    type.startsWith("output.") ||
    type.startsWith("response.") ||
    type.includes("output_transcript") ||
    type.includes("output_audio") ||
    type.includes("audio_transcript") ||
    type === "output_transcript.added"
  ) {
    return "assistant";
  }
  return "user";
}

function simpleHash(value: string): string {
  let hash = 2166136261;
  for (let index = 0; index < value.length; index += 1) {
    hash ^= value.charCodeAt(index);
    hash = Math.imul(hash, 16777619);
  }
  return (hash >>> 0).toString(16);
}

/** Chat append only accepts `[A-Za-z0-9._:-]`. Spoken text cannot be used raw as an entry id. */
export function stableTalkEntryId(role: TalkTranscriptRole, rawId: string, text: string): string {
  const sanitized = String(rawId || "")
    .trim()
    .replace(/[^A-Za-z0-9._:-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 160);
  if (sanitized) return `${role}:${sanitized}`.slice(0, 200);
  const fallback = simpleHash(`${role}:${String(text || "").trim()}`) || "anon";
  return `${role}:t-${fallback}`.slice(0, 200);
}

export function parseTalkTranscriptEvent(raw: unknown): TalkTranscriptUpdate | null {
  const event = unwrapTalkEvent(raw);
  if (!event) return null;
  const records = nestedRecords(event);
  const type = firstString(records, ["type"]).toLowerCase();
  if (!type) return null;

  const kind = FINAL_TYPES.has(type) ? "final" : PARTIAL_TYPES.has(type) ? "partial" : null;
  if (!kind) return null;

  const delta = records.find((record) => typeof record.delta === "string")?.delta;
  const snapshot = firstText(records);
  const turnId = firstString(records, ["turnId", "turn_id"]);
  const sessionId = firstString(records, ["sessionId", "voiceSessionId"]);
  const append = kind === "partial" && (
    typeof delta === "string" || Boolean(turnId) || type.endsWith("_transcript.added")
  );
  const rawText = snapshot || (typeof delta === "string" ? delta : "");
  const text = append ? rawText : rawText.trim();
  if (!text) return null;

  const role = inferRole(type, records);
  const itemId = firstString(records, ["itemId", "item_id", "entryId", "entry_id", "response_id", "responseId"]);
  const turnKey = turnId ? `${sessionId}:${turnId}` : "";
  const eventId = !type.endsWith("_transcript.added") ? firstString([...records.slice(1), event], ["id"]) : "";
  const captionId = !itemId && turnKey ? stableTalkEntryId(role, turnKey, "") : undefined;
  const rawId = itemId || (kind === "partial" ? turnKey : eventId || turnKey);
  return {
    kind,
    role,
    text,
    entryId: !rawId && kind === "partial" ? `${role}:pending` : stableTalkEntryId(role, rawId, text),
    ...(captionId ? { captionId } : {}),
    ...(append ? { append } : {}),
  };
}

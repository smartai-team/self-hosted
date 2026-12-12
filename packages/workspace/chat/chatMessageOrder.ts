import { isVoiceTranscriptMessage } from "./talkTranscriptEvents.js";

/** Stable chronological order for chat thread messages (UI + persistence). */

type OrderableMessage = { id?: unknown; role?: unknown; createdAt?: unknown; voiceCallEvent?: unknown; voiceTranscript?: unknown };
const spokenSequence = /^(?:user|assistant):([a-f0-9]{64}):speech:(\d+)$/;

function roleSortWeight(message: OrderableMessage | null | undefined): number {
  if (!message) return 2;
  const r = String(message.role || "").toLowerCase();
  // System runtime notices (context summarized) are persisted just before the user
  // turn that triggered them; when timestamps collide, keep them ahead of that user.
  if (r === "system") return message.voiceCallEvent === "ended" ? 2 : -1;
  if (isVoiceTranscriptMessage({ id: String(message.id || ""), role: r, voiceTranscript: message.voiceTranscript === true })) return 0.5;
  if (r === "user") return 0;
  if (r === "assistant") return 1;
  return 2;
}

export function sortChatMessagesForDisplay<T extends OrderableMessage>(
  messages: T[],
): T[] {
  return (messages || [])
    .map((m, i) => ({ m, i }))
    .sort((a, b) => {
      const ta = Date.parse(String(a.m?.createdAt || ""));
      const tb = Date.parse(String(b.m?.createdAt || ""));
      const va = Number.isFinite(ta) ? ta : Number.POSITIVE_INFINITY;
      const vb = Number.isFinite(tb) ? tb : Number.POSITIVE_INFINITY;
      if (va !== vb) return va - vb;
      const ra = roleSortWeight(a.m);
      const rb = roleSortWeight(b.m);
      if (ra !== rb) return ra - rb;
      if (ra === 0.5) {
        const left = spokenSequence.exec(String(a.m.id || ""));
        const right = spokenSequence.exec(String(b.m.id || ""));
        if (left && right) return left[1].localeCompare(right[1]) || Number(left[2]) - Number(right[2]);
        if (Boolean(left) !== Boolean(right)) return left ? -1 : 1;
      }
      return a.i - b.i;
    })
    .map((x) => x.m);
}

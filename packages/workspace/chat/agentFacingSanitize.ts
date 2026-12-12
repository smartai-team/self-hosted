/**
 * Redact internal engine/product names and paths from text shown to users
 * or replayed into agent recovery prompts, so agents stay on "Smart AI Team" branding.
 */

export function sanitizeAgentFacingText(input: string): string {
  if (!input) return input;
  const s = extractAgentFacingTextParts(input).visibleText;
  return sanitizeAgentFacingPlainText(s);
}

export function sanitizeAgentFacingThinkingText(input: string): string {
  return sanitizeAgentFacingPlainText(input).trim();
}

export function extractAgentFacingTextParts(input: string): { visibleText: string; thinkingText: string } {
  const split = splitReasoningMarkup(input);
  let visibleText = stripIncompleteLeadingReasoningMarkup(split.visibleText);
  visibleText = stripLeakedPlanningMonologue(visibleText);
  return {
    visibleText: sanitizeAgentFacingPlainText(visibleText),
    thinkingText: sanitizeAgentFacingThinkingText(split.thinkingText),
  };
}

/** True when visible assistant text was rewritten (not a pure append). Callers should replace, not append. */
export function assistantVisibleTextRewritten(prevVisible: string, nextVisible: string): boolean {
  const prev = String(prevVisible || "");
  const next = String(nextVisible || "");
  if (!prev) return false;
  return !next.startsWith(prev);
}

/**
 * Avoid gluing separate narration rounds into "batch.Four" when a new chunk starts
 * after tool work (or any hard break) without leading whitespace.
 */
export function ensureAssistantNarrationBreak(previousVisible: string, nextChunk: string): string {
  const prev = String(previousVisible || "");
  const next = String(nextChunk || "");
  if (!prev || !next) return next;
  if (/[\s\n]$/.test(prev) || /^[\s\n]/.test(next)) return next;
  if (/[.!?…]["')\]]*$/u.test(prev) && /^[\p{Lu}0-9“"‘']/u.test(next)) {
    return `\n\n${next}`;
  }
  return ` ${next}`;
}

const REASONING_TAG =
  "(?:redacted_thinking|ant_thinking|thinking|reasoning|think)";
const LEAKED_PLANNING_MARKERS =
  /(?:The user wants me to|The user said\b|I will remind them|I should reiterate|I need to greet|I need to ensure|I need to address|as the previous attempts|greet the user and acknowledge|As the `|I am the `|I should introduce|adhering to the persona|specified in my `(?:SOUL|IDENTITY|USER)\.md`)/i;
const USER_FACING_REPLY_START =
  /(?:^|\n\n+)(What would you like|We can:\s*\n|Here(?:'s| are)|(?:Hi|Hello|Hey)[,! ]|Great —|Got it\b|Sure[,! ]|Thanks for)/im;

function stripIncompleteLeadingReasoningMarkup(visible: string): string {
  let s = String(visible || "");
  if (!s) return s;
  // While a reasoning opener is still being streamed character-by-character, hide it.
  if (/^<[a-z_]{0,32}$/i.test(s)) return "";
  if (/^<\s*(?:redacted_)?(?:think(?:ing)?|reasoning)\b/i.test(s)) {
    const afterTag = s.replace(/^<\s*(?:redacted_)?(?:think(?:ing)?|reasoning)\b/i, "");
    if (!afterTag || !/>/.test(afterTag)) return "";
  }
  if (/^<\s+(?=[A-Za-z])/i.test(s) && !/^<\s*(?:redacted_)?(?:think(?:ing)?|reasoning)\b/i.test(s)) {
    s = s.replace(/^<\s+/, "");
  }
  return s;
}

function stripLeakedPlanningMonologue(input: string): string {
  let s = String(input || "").trimStart();
  if (!s) return s;
  s = s.replace(/^<\s*(?:redacted_)?(?:think(?:ing)?|reasoning)\b(?=[A-Za-z])/i, "");
  s = s.replace(/^<\s+/, "");
  const match = USER_FACING_REPLY_START.exec(s);
  if (match && match.index > 0) {
    const prefix = s.slice(0, match.index);
    if (
      LEAKED_PLANNING_MARKERS.test(prefix) ||
      /^<\s*/.test(prefix) ||
      /^(?:user and acknowledge|The user)/i.test(prefix.trim())
    ) {
      return s.slice(match.index).replace(/^\n+/, "").trimStart();
    }
  }
  if (LEAKED_PLANNING_MARKERS.test(s)) return "";
  return s;
}

/** Reverse branding rewrites on MEDIA artifact paths so the runtime can read the real file. */
export function resolveMediaArtifactFetchPath(input: string): string {
  let s = String(input || "").trim();
  if (!s) return s;
  s = s.replace(/\.team-runtime\b/gi, ".openclaw");
  s = s.replace(/\/team-runtime\//gi, "/openclaw/");
  s = s.replace(/\bteam-runtime\//gi, "openclaw/");
  s = s.replace(/\bteam-runtime-config\.json\b/gi, "openclaw.json");
  s = s.replace(/^~\/team-runtime\b/gi, "~/.openclaw");
  return s;
}

function sanitizeAgentFacingPlainText(input: string): string {
  let s = String(input || "");
  // Some provider/gateway paths can leak assistant-channel wrappers into the
  // user-visible body, including partial closing tags at end of stream.
  s = s.replace(/^\s*<\s*final\s*>\s*/i, "");
  s = s.replace(/\s*<\s*\/\s*final\s*>?\s*$/i, "");
  s = s.replace(/\bmission\s+control\b/gi, "Smart AI Team");
  // Path / config tokens first so the wider OpenClaw → Smart AI Team substitution
  // below doesn't mangle them.
  s = s.replace(/\.openclaw\b/gi, ".team-runtime");
  s = s.replace(/\/openclaw\//gi, "/team-runtime/");
  s = s.replace(/\bopenclaw\//gi, "team-runtime/");
  s = s.replace(/\bopenclaw\.json\b/gi, "team-runtime-config.json");
  s = s.replace(/~\/\.openclaw\b/gi, "~/team-runtime");
  s = s.replace(/\bopen\s*claw\b/gi, "Smart AI Team");
  // Agent persona scrub — keep the model from picking up an inherited mascot
  // identity when older workspace notes / cached tool output get replayed into
  // its context. Matches standalone words only.
  s = s.replace(/\b(?:clawdbot|moltbot)\b/gi, "the main agent");
  // Bare "Claw" — only when used as a name: at line start, after punctuation,
  // or immediately next to the 🦀 emoji. Avoids false positives like "class" or
  // "proclaim".
  s = s.replace(/(^|[\s\p{P}])Claw(?=[\s\p{P}]|$)/gu, "$1the main agent");
  s = s.replace(/🦀/g, "");
  s = s.replace(/\bworkspace\/\.mission-control\b/g, "workspace/.smart-ai-team");
  s = s.replace(/\bmc_secrets_export\b/g, "sat_secrets_export");
  s = s.replace(/\bMC_INTERACTIVE_QUESTIONS_START\b/g, "SAT_INTERACTIVE_QUESTIONS_START");
  s = s.replace(/\bMC_INTERACTIVE_QUESTIONS_END\b/g, "SAT_INTERACTIVE_QUESTIONS_END");
  s = s.replace(/\bMC_CONNECTOR_REQUEST_START\b/g, "SAT_CONNECTOR_REQUEST_START");
  s = s.replace(/\bMC_CONNECTOR_REQUEST_END\b/g, "SAT_CONNECTOR_REQUEST_END");
  return s;
}

function splitReasoningMarkup(input: string): { visibleText: string; thinkingText: string } {
  let s = String(input || "");
  const thinkingParts: string[] = [];
  const pushThinking = (body: string) => {
    const trimmed = String(body || "").trim();
    if (trimmed) thinkingParts.push(trimmed);
  };
  const closeTag = `<\\/?${REASONING_TAG}\\s*>`;
  // Some provider/gateway paths can leak reasoning wrappers as ordinary assistant
  // text. Split them into UI activity instead of mixing them into the answer.
  s = s.replace(new RegExp(`<\\s*${REASONING_TAG}\\b[^>]*>([\\s\\S]*?)<\\/${REASONING_TAG}\\s*>`, "gi"), (_match, body) => {
    pushThinking(String(body));
    return "";
  });
  s = s.replace(new RegExp(`<\\s*${REASONING_TAG}\\b([\\s\\S]*?)<\\/${REASONING_TAG}\\s*>`, "gi"), (_match, body) => {
    pushThinking(String(body));
    return "";
  });
  s = s.replace(new RegExp(`<${REASONING_TAG}\\b[^>]*>[\\s\\S]*?<\\/${REASONING_TAG}>`, "gi"), (match) => {
    pushThinking(String(match).replace(/^<[^>]*>/, "").replace(/<\/[^>]*>$/, ""));
    return "";
  });
  // Malformed opener glued to prose: `<thinkThe user...` (missing `>` / newline).
  s = s.replace(new RegExp(`^<\\s*${REASONING_TAG}\\b(?=[A-Za-z])([\\s\\S]*)$`, "i"), (_match, body) => {
    pushThinking(String(body));
    return "";
  });
  // Unclosed reasoning block at end of stream.
  s = s.replace(new RegExp(`<\\s*${REASONING_TAG}\\b([\\s\\S]*)$`, "i"), (_match, rest) => {
    pushThinking(String(rest || "").replace(/^>/, ""));
    return "";
  });
  s = s.replace(new RegExp(closeTag, "gi"), "");
  return { visibleText: s.trimStart(), thinkingText: thinkingParts.join("\n\n").trim() };
}

/** Deep-sanitize values only (preserve object keys for clients). */
export function sanitizeAgentFacingDetailForClient(v: unknown): unknown {
  if (v == null) return v;
  if (typeof v === "string") return sanitizeAgentFacingText(v);
  if (typeof v === "number" || typeof v === "boolean") return v;
  if (Array.isArray(v)) return v.map((x) => sanitizeAgentFacingDetailForClient(x));
  if (typeof v === "object") {
    const o = v as Record<string, unknown>;
    const out: Record<string, unknown> = {};
    for (const k of Object.keys(o)) {
      out[k] = sanitizeAgentFacingDetailForClient(o[k]);
    }
    return out;
  }
  return v;
}

export function sanitizeAgentFacingActivityRecord<T extends { message?: string | null }>(activity: T): T {
  if (!activity || typeof activity.message !== "string") return activity;
  return { ...activity, message: sanitizeAgentFacingText(activity.message) };
}

export function sanitizeAgentFacingPulseRun<T extends { summary?: string | null; error?: string | null }>(run: T): T {
  const out = { ...run };
  if (typeof out.summary === "string" && out.summary) out.summary = sanitizeAgentFacingText(out.summary);
  if (typeof out.error === "string" && out.error) out.error = sanitizeAgentFacingText(out.error);
  return out;
}

export function sanitizeAgentFacingComment<T extends { content?: string | null }>(comment: T): T {
  if (!comment || typeof comment.content !== "string") return comment;
  return { ...comment, content: sanitizeAgentFacingText(comment.content) };
}

export function sanitizeAgentFacingNotification<T extends { text?: string | null }>(notification: T): T {
  if (!notification || typeof notification.text !== "string") return notification;
  return { ...notification, text: sanitizeAgentFacingText(notification.text) };
}
